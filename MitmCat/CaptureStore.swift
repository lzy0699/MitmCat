import Combine
import Foundation
import NetworkExtension
import UIKit

enum CaptureFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case errors = "Errors"
    case json = "JSON"
    case https = "HTTPS"
    case get = "GET"
    case post = "POST"

    var id: String { rawValue }

    var displayTitle: String {
        switch self {
        case .all: return L10n.t(.filterAll)
        case .errors: return L10n.t(.filterErrors)
        case .json, .https, .get, .post: return rawValue
        }
    }

    func matches(_ capture: Capture) -> Bool {
        switch self {
        case .all:
            return true
        case .errors:
            return capture.hasError
        case .json:
            return capture.isJSONResponse || capture.isJSONRequest
        case .https:
            return capture.isHTTPS
        case .get:
            return capture.method.uppercased() == "GET"
        case .post:
            return capture.method.uppercased() == "POST"
        }
    }
}

@MainActor
final class CaptureStore: ObservableObject {
    let tunnel = TunnelManager()

    @Published private(set) var captures: [Capture] = []
    @Published private(set) var sessions: [CaptureSession] = []
    @Published private(set) var favorites: [FavoriteCapture] = []
    @Published private(set) var favoriteGroups: [FavoriteGroup] = []
    @Published private(set) var activeSessionID: UUID?

    @Published var searchText: String = ""
    @Published var selectedFilter: CaptureFilter = .all
    /// True while capture recording is paused in the proxy: traffic still
    /// flows, but no new records are added.
    @Published private(set) var isPaused: Bool = false
    @Published private(set) var isStartingVPN: Bool = false
    @Published private(set) var proxyLog: String = ""
    @Published private(set) var isLoadingLog: Bool = false

    private var refreshTimer: Timer?
    private var cancellables: Set<AnyCancellable> = []
    private var shouldStartFreshSession: Bool = false
    private var isRefreshingCaptures: Bool = false
    private var favoriteIDs: Set<String> = []
    /// Highest capture ID already imported. Kept separately from the list
    /// so clearing/deleting records on the main page does not re-import
    /// them from the proxy on the next refresh.
    private var lastSeenCaptureID: Int64 = 0

    init() {
        sessions = HistoryPersistence.loadSessions()
        favorites = HistoryPersistence.loadFavorites()
        favoriteGroups = HistoryPersistence.loadFavoriteGroups()
        migrateFavoritesIntoGroupsIfNeeded()
        favoriteIDs = Set(favorites.map(\.id))

        tunnel.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        tunnel.$status
            .removeDuplicates()
            .sink { [weak self] status in
                guard let self else { return }
                Task { @MainActor in
                    await self.handleStatusChange(status)
                }
            }
            .store(in: &cancellables)

        startTimer()
    }

    deinit {
        refreshTimer?.invalidate()
    }

    var isEffectivelyConnected: Bool {
        tunnel.status == .connected
    }

    var filteredCaptures: [Capture] {
        captures.filter { capture in
            selectedFilter.matches(capture) && capture.matches(query: searchText)
        }
    }

    var errorCount: Int {
        captures.reduce(0) { $0 + ($1.hasError ? 1 : 0) }
    }

    var totalBytes: Int64 {
        captures.reduce(0) { $0 + $1.reqSize + $1.respSize }
    }

    var isFiltered: Bool {
        selectedFilter != .all || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func count(for filter: CaptureFilter) -> Int {
        if filter == .all { return captures.count }
        return captures.reduce(0) { $0 + (filter.matches($1) ? 1 : 0) }
    }

    func resetFilters() {
        selectedFilter = .all
        searchText = ""
    }

    // MARK: - VPN Control

    func setVPNEnabled(_ enabled: Bool) {
        let currentlyActive = isEffectivelyConnected || tunnel.isConnectedOrConnecting
        guard enabled != currentlyActive else { return }
        Haptics.impact(.medium)
        if !enabled {
            shouldStartFreshSession = false
            tunnel.disconnect()
            return
        }
        shouldStartFreshSession = true
        isStartingVPN = true
        Task { @MainActor in
            await tunnel.connect()
            isStartingVPN = false
        }
    }

    private func handleStatusChange(_ status: NEVPNStatus) async {
        switch status {
        case .connected:
            if shouldStartFreshSession {
                shouldStartFreshSession = false
                _ = await tunnel.sendMessage("__clear_captures__")
                _ = await tunnel.sendMessage("__resume_captures__")
                isPaused = false
                lastSeenCaptureID = 0
                captures = []
                beginSession(startedAt: Date(), initialCaptures: [])
            }
            await refreshCaptures()
        case .disconnected, .invalid:
            isPaused = false
            finalizeActiveSession()
        default:
            break
        }
    }

    // MARK: - Captures & Sessions

    func refreshCaptures() async {
        guard tunnel.status == .connected, !isRefreshingCaptures else { return }
        isRefreshingCaptures = true
        defer { isRefreshingCaptures = false }

        let lastID = max(captures.first?.id ?? 0, lastSeenCaptureID)
        guard let data = await tunnel.sendMessage("__captures_since__:\(lastID)") else { return }
        guard let decoded = try? JSONDecoder().decode([Capture].self, from: data), !decoded.isEmpty else {
            return
        }
        lastSeenCaptureID = max(lastSeenCaptureID, decoded.map(\.id).max() ?? 0)
        let existingIDs = Set(captures.map(\.id))
        let fresh = decoded.filter { !existingIDs.contains($0.id) }
        guard !fresh.isEmpty else { return }

        var merged = fresh + captures
        if merged.count > 500 {
            merged.removeSubrange(500...)
        }
        captures = merged
        syncCapturesToActiveSession(merged)
    }

    private func beginSession(startedAt: Date, initialCaptures: [Capture]) {
        finalizeActiveSession()
        let session = CaptureSession(
            id: UUID(),
            startedAt: startedAt,
            endedAt: nil,
            captures: initialCaptures
        )
        activeSessionID = session.id
        sessions.insert(session, at: 0)
        HistoryPersistence.saveSessions(sessions)
    }

    private func syncCapturesToActiveSession(_ decoded: [Capture]) {
        if let activeID = activeSessionID,
           let idx = sessions.firstIndex(where: { $0.id == activeID }) {
            sessions[idx].captures = decoded
            HistoryPersistence.saveSessions(sessions)
        } else if !decoded.isEmpty {
            let inferredStart = decoded.last?.parsedDate ?? Date()
            beginSession(startedAt: inferredStart, initialCaptures: decoded)
        }
    }

    private func finalizeActiveSession() {
        guard let activeID = activeSessionID else { return }
        activeSessionID = nil
        if let idx = sessions.firstIndex(where: { $0.id == activeID }) {
            if sessions[idx].captures.isEmpty {
                sessions.remove(at: idx)
            } else {
                sessions[idx].endedAt = Date()
            }
            HistoryPersistence.saveSessions(sessions)
        }
    }

    func deleteSession(_ session: CaptureSession) async {
        Haptics.impact(.light)
        let isDeletingActive = (session.id == activeSessionID)
        sessions.removeAll { $0.id == session.id }
        if isDeletingActive {
            activeSessionID = nil
            captures = []
            if tunnel.status == .connected {
                _ = await tunnel.sendMessage("__clear_captures__")
            }
        }
        HistoryPersistence.saveSessions(sessions)
    }

    func deleteSessions(at offsets: IndexSet) {
        let targets = offsets.compactMap { index -> CaptureSession? in
            guard sessions.indices.contains(index) else { return nil }
            return sessions[index]
        }
        Task {
            for target in targets {
                await deleteSession(target)
            }
        }
    }

    func clearAllSessions() async {
        Haptics.impact(.light)
        sessions = []
        activeSessionID = nil
        captures = []
        if tunnel.status == .connected {
            _ = await tunnel.sendMessage("__clear_captures__")
        }
        HistoryPersistence.saveSessions(sessions)
    }

    func renameSession(id: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = sessions.firstIndex(where: { $0.id == id })
        else { return }
        sessions[idx].name = trimmed
        HistoryPersistence.saveSessions(sessions)
    }

    // MARK: - Pause / Clear / Batch Delete

    /// Pauses or resumes recording in the Go proxy. The current session
    /// stays open across a pause; records simply stop arriving until
    /// resumed, then continue into the same session.
    func setPaused(_ paused: Bool) {
        guard tunnel.status == .connected, paused != isPaused else { return }
        Haptics.impact(.light)
        isPaused = paused
        Task { @MainActor in
            let reply = await tunnel.sendMessage(paused ? "__pause_captures__" : "__resume_captures__")
            if reply == nil {
                isPaused = !paused
            }
        }
    }

    /// Clears the records shown on the main page (and the active session's
    /// copy of them). Saved history sessions and favorites are untouched.
    func clearCurrentCaptures() async {
        Haptics.impact(.light)
        captures = []
        persistCurrentCapturesToActiveSession()
        if tunnel.status == .connected {
            _ = await tunnel.sendMessage("__clear_captures__")
        }
    }

    /// Deletes the given records (by fingerprint) from the main page list.
    func deleteCaptures(fingerprints: Set<String>) {
        guard !fingerprints.isEmpty else { return }
        Haptics.impact(.light)
        captures.removeAll { fingerprints.contains($0.fingerprint) }
        persistCurrentCapturesToActiveSession()
    }

    private func persistCurrentCapturesToActiveSession() {
        guard let activeID = activeSessionID,
              let idx = sessions.firstIndex(where: { $0.id == activeID })
        else { return }
        sessions[idx].captures = captures
        HistoryPersistence.saveSessions(sessions)
    }

    // MARK: - Favorites

    /// One-time migration: favorites saved before groups existed (no
    /// groupID) move into an auto-created default group. Also rescues any
    /// favorite pointing at a group that no longer exists.
    private func migrateFavoritesIntoGroupsIfNeeded() {
        let migratedKey = "favoriteGroupsMigrated"
        let alreadyMigrated = UserDefaults.standard.bool(forKey: migratedKey)
        let knownGroupIDs = Set(favoriteGroups.map(\.id))
        let hasOrphans = favorites.contains { favorite in
            guard let groupID = favorite.groupID else { return true }
            return !knownGroupIDs.contains(groupID)
        }

        if favoriteGroups.isEmpty && !alreadyMigrated {
            favoriteGroups = [FavoriteGroup(name: "Default", isDefault: true)]
            HistoryPersistence.saveFavoriteGroups(favoriteGroups)
        }
        if hasOrphans {
            if favoriteGroups.isEmpty {
                favoriteGroups = [FavoriteGroup(name: "Default", isDefault: true)]
                HistoryPersistence.saveFavoriteGroups(favoriteGroups)
            }
            let targetID = favoriteGroups[0].id
            let validIDs = Set(favoriteGroups.map(\.id))
            for idx in favorites.indices {
                if let groupID = favorites[idx].groupID, validIDs.contains(groupID) {
                    continue
                }
                favorites[idx].groupID = targetID
            }
            HistoryPersistence.saveFavorites(favorites)
        }
        UserDefaults.standard.set(true, forKey: migratedKey)
    }

    func favorites(inGroup groupID: UUID) -> [FavoriteCapture] {
        favorites.filter { $0.groupID == groupID }
    }

    func group(withID groupID: UUID) -> FavoriteGroup? {
        favoriteGroups.first { $0.id == groupID }
    }

    /// Creates a group, or returns the existing group when the name is
    /// already taken (case-insensitive), so creating from the favorite
    /// picker merges into the same-named group instead of duplicating it.
    @discardableResult
    func createFavoriteGroup(named name: String) -> FavoriteGroup {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existing = favoriteGroups.first(where: {
            $0.displayName.caseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            return existing
        }
        let group = FavoriteGroup(name: trimmed)
        favoriteGroups.append(group)
        HistoryPersistence.saveFavoriteGroups(favoriteGroups)
        return group
    }

    /// Returns false without changing anything when another group already
    /// uses the name.
    @discardableResult
    func renameFavoriteGroup(id: UUID, name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = favoriteGroups.firstIndex(where: { $0.id == id })
        else { return false }
        let duplicate = favoriteGroups.contains {
            $0.id != id && $0.displayName.caseInsensitiveCompare(trimmed) == .orderedSame
        }
        guard !duplicate else { return false }
        favoriteGroups[idx].name = trimmed
        favoriteGroups[idx].isDefault = false
        HistoryPersistence.saveFavoriteGroups(favoriteGroups)
        return true
    }

    /// Deletes the group together with every favorite inside it.
    func deleteFavoriteGroup(id: UUID) {
        Haptics.impact(.light)
        let removedIDs = favorites.filter { $0.groupID == id }.map(\.id)
        for removedID in removedIDs {
            favoriteIDs.remove(removedID)
        }
        favorites.removeAll { $0.groupID == id }
        favoriteGroups.removeAll { $0.id == id }
        HistoryPersistence.saveFavorites(favorites)
        HistoryPersistence.saveFavoriteGroups(favoriteGroups)
    }

    func isFavorite(_ capture: Capture) -> Bool {
        favoriteIDs.contains(capture.fingerprint)
    }

    func addFavorite(_ capture: Capture, to groupID: UUID) {
        let key = capture.fingerprint
        Haptics.selection()
        guard !favoriteIDs.contains(key) else { return }
        favoriteIDs.insert(key)
        let entry = FavoriteCapture(capture: capture, savedAt: Date(), groupID: groupID)
        favorites.insert(entry, at: 0)
        HistoryPersistence.saveFavorites(favorites)
    }

    func removeFavorite(_ capture: Capture) {
        Haptics.selection()
        favoriteIDs.remove(capture.fingerprint)
        favorites.removeAll { $0.id == capture.fingerprint }
        HistoryPersistence.saveFavorites(favorites)
    }

    func removeFavorite(_ favorite: FavoriteCapture) {
        Haptics.impact(.light)
        favoriteIDs.remove(favorite.id)
        favorites.removeAll { $0.id == favorite.id }
        HistoryPersistence.saveFavorites(favorites)
    }

    func clearAllFavorites() {
        Haptics.impact(.light)
        favoriteIDs.removeAll()
        favorites = []
        HistoryPersistence.saveFavorites(favorites)
    }

    // MARK: - Proxy Logs

    var combinedLogText: String {
        var sections: [String] = []
        let appBundleID = Bundle.main.bundleIdentifier ?? "unknown"
        let header = [
            "App: \(appBundleID)",
            "Extension: \(TunnelManager.providerBundleIdentifier)",
            "Status: \(tunnel.statusText)",
            "Channel: \(tunnel.activeTransportDescription)",
        ].joined(separator: "\n")
        sections.append("=== \(L10n.t(.diagnostics)) ===\n\(header)")

        if !tunnel.diagnosticLogs.isEmpty {
            sections.append("=== \(L10n.t(.tunnelEvents)) ===\n\(tunnel.diagnosticLogs.joined(separator: "\n"))")
        }

        let trimmedProxy = proxyLog.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedProxy.isEmpty {
            sections.append("=== \(L10n.t(.proxyLogs)) ===\n\(trimmedProxy)")
        } else if tunnel.status == .connected {
            sections.append("=== \(L10n.t(.proxyLogs)) ===\n\(L10n.t(.noProxyLogEntries))")
        }
        return sections.joined(separator: "\n\n")
    }

    func fetchProxyLog() async {
        guard tunnel.status == .connected else { return }
        isLoadingLog = true
        defer { isLoadingLog = false }
        if let data = await tunnel.sendMessage("__log__") {
            proxyLog = String(decoding: data, as: UTF8.self)
        }
    }

    func clearProxyLog() async {
        Haptics.impact(.light)
        tunnel.clearDiagnostics()
        if tunnel.status == .connected {
            _ = await tunnel.sendMessage("__clear_log__")
        }
        proxyLog = ""
    }

    private func startTimer() {
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refreshCaptures()
            }
        }
    }
}

enum Haptics {
    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.impactOccurred()
    }

    static func selection() {
        let generator = UISelectionFeedbackGenerator()
        generator.selectionChanged()
    }

    static func success() {
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)
    }
}
