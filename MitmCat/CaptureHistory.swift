import Foundation

struct CaptureSession: Codable, Identifiable, Hashable {
    let id: UUID
    let startedAt: Date
    var endedAt: Date?
    var captures: [Capture]
    /// Custom name set by renaming; nil falls back to the start date/time.
    /// Optional so sessions saved by older versions decode unchanged.
    var name: String? = nil

    var displayName: String {
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return name
        }
        return formattedStartDateTime
    }

    var requestCount: Int {
        captures.count
    }

    var errorCount: Int {
        captures.reduce(0) { $0 + ($1.hasError ? 1 : 0) }
    }

    var totalBytes: Int64 {
        captures.reduce(0) { $0 + $1.reqSize + $1.respSize }
    }

    var formattedStartDateTime: String {
        Self.fullDateTimeFormatter.string(from: startedAt)
    }

    var formattedCompactDateTime: String {
        Self.compactDateTimeFormatter.string(from: startedAt)
    }

    var formattedDuration: String? {
        guard let endedAt else { return nil }
        let seconds = max(0, Int(endedAt.timeIntervalSince(startedAt)))
        if seconds < 60 {
            return "\(seconds)s"
        }
        let minutes = seconds / 60
        let remainSec = seconds % 60
        if minutes < 60 {
            return remainSec > 0 ? "\(minutes)m \(remainSec)s" : "\(minutes)m"
        }
        let hours = minutes / 60
        let remainMin = minutes % 60
        return remainMin > 0 ? "\(hours)h \(remainMin)m" : "\(hours)h"
    }

    private static let fullDateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    private static let compactDateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm:ss"
        return formatter
    }()
}

struct FavoriteCapture: Codable, Identifiable, Hashable {
    let id: String
    let savedAt: Date
    let capture: Capture
    /// Group this favorite belongs to. Optional so favorites saved before
    /// groups existed decode unchanged; they are migrated into the default
    /// group on first launch of the grouped version.
    var groupID: UUID?

    init(capture: Capture, savedAt: Date = Date(), groupID: UUID? = nil) {
        self.id = capture.fingerprint
        self.savedAt = savedAt
        self.capture = capture
        self.groupID = groupID
    }

    var formattedSavedAt: String {
        Self.savedAtFormatter.string(from: savedAt)
    }

    private static let savedAtFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()
}

struct FavoriteGroup: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    let createdAt: Date
    /// The auto-created migration target. Its name is shown localized
    /// ("Default" / "默认分组") until the user renames it.
    var isDefault: Bool

    init(id: UUID = UUID(), name: String, createdAt: Date = Date(), isDefault: Bool = false) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.isDefault = isDefault
    }

    var displayName: String {
        isDefault ? L10n.t(.defaultGroup) : name
    }
}

enum HistoryPersistence {
    private static let maxSessions = 100

    private static var storageDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("MitmCat", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private static var sessionsURL: URL {
        storageDirectory.appendingPathComponent("sessions.json")
    }

    private static var favoritesURL: URL {
        storageDirectory.appendingPathComponent("favorites.json")
    }

    private static var favoriteGroupsURL: URL {
        storageDirectory.appendingPathComponent("favorite-groups.json")
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    static func loadSessions() -> [CaptureSession] {
        guard let data = try? Data(contentsOf: sessionsURL),
              let sessions = try? decoder.decode([CaptureSession].self, from: data)
        else {
            return []
        }
        return sessions
    }

    static func saveSessions(_ sessions: [CaptureSession]) {
        let trimmed = Array(sessions.prefix(maxSessions))
        guard let data = try? encoder.encode(trimmed) else { return }
        try? data.write(to: sessionsURL, options: [.atomic])
    }

    static func loadFavorites() -> [FavoriteCapture] {
        guard let data = try? Data(contentsOf: favoritesURL),
              let favorites = try? decoder.decode([FavoriteCapture].self, from: data)
        else {
            return []
        }
        return favorites
    }

    static func saveFavorites(_ favorites: [FavoriteCapture]) {
        guard let data = try? encoder.encode(favorites) else { return }
        try? data.write(to: favoritesURL, options: [.atomic])
    }

    static func loadFavoriteGroups() -> [FavoriteGroup] {
        guard let data = try? Data(contentsOf: favoriteGroupsURL),
              let groups = try? decoder.decode([FavoriteGroup].self, from: data)
        else {
            return []
        }
        return groups
    }

    static func saveFavoriteGroups(_ groups: [FavoriteGroup]) {
        guard let data = try? encoder.encode(groups) else { return }
        try? data.write(to: favoriteGroupsURL, options: [.atomic])
    }
}
