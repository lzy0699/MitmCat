import Combine
import UIKit

@MainActor
final class HistoryViewController: UIViewController {
    private enum Segment: Int {
        case sessions = 0
        case favorites = 1
    }

    private let store: CaptureStore
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let segmentedControl = UISegmentedControl(items: ["Sessions (0)", "Favorites (0)"])
    private var moreBarItem: UIBarButtonItem?
    private lazy var toast = ToastPresenter(hostView: view)
    private var cancellables: Set<AnyCancellable> = []
    private var languageObserver: NSObjectProtocol?

    private var selectedSegment: Segment {
        Segment(rawValue: segmentedControl.selectedSegmentIndex) ?? .sessions
    }

    init(store: CaptureStore) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = .systemGroupedBackground

        let moreItem = UIBarButtonItem(
            image: UIImage(systemName: "ellipsis.circle"),
            menu: makeMoreMenu()
        )
        moreBarItem = moreItem
        navigationItem.rightBarButtonItem = moreItem

        segmentedControl.selectedSegmentIndex = 0
        segmentedControl.addTarget(self, action: #selector(segmentChanged), for: .valueChanged)

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 68
        tableView.register(SegmentedControlCell.self, forCellReuseIdentifier: SegmentedControlCell.reuseIdentifier)
        tableView.register(SessionTableViewCell.self, forCellReuseIdentifier: SessionTableViewCell.reuseIdentifier)
        tableView.register(FavoriteGroupTableViewCell.self, forCellReuseIdentifier: FavoriteGroupTableViewCell.reuseIdentifier)
        tableView.register(EmptyStateCell.self, forCellReuseIdentifier: EmptyStateCell.reuseIdentifier)

        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        store.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshUI()
            }
            .store(in: &cancellables)

        languageObserver = NotificationCenter.default.addObserver(
            forName: .appLanguageDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshUI()
            }
        }

        refreshUI()
    }

    deinit {
        if let languageObserver {
            NotificationCenter.default.removeObserver(languageObserver)
        }
    }

    private func refreshUI() {
        title = L10n.t(.history)
        segmentedControl.setTitle(L10n.f(.sessionsCount, store.sessions.count), forSegmentAt: 0)
        segmentedControl.setTitle(L10n.f(.favoritesCount, store.favorites.count), forSegmentAt: 1)
        moreBarItem?.menu = makeMoreMenu()
        tableView.reloadData()
    }

    @objc private func segmentChanged() {
        moreBarItem?.menu = makeMoreMenu()
        tableView.reloadData()
    }

    private func makeMoreMenu() -> UIMenu {
        let logsAction = UIAction(title: L10n.t(.proxyLogs)) { [weak self] _ in
            guard let self else { return }
            let logsVC = ProxyLogViewController(store: self.store)
            let nav = UINavigationController(rootViewController: logsVC)
            self.present(nav, animated: true)
        }

        var children: [UIMenuElement] = [
            UIMenu(options: .displayInline, children: [logsAction])
        ]

        if selectedSegment == .favorites {
            let newGroupAction = UIAction(
                title: L10n.t(.createGroup),
                image: UIImage(systemName: "folder.badge.plus")
            ) { [weak self] _ in
                self?.presentCreateGroup()
            }
            children.append(newGroupAction)
        }

        let clearAction: UIAction
        if selectedSegment == .sessions {
            clearAction = UIAction(
                title: L10n.t(.clearAllSessions),
                attributes: store.sessions.isEmpty ? [.destructive, .disabled] : [.destructive]
            ) { [weak self] _ in
                self?.confirmClearSessions()
            }
        } else {
            clearAction = UIAction(
                title: L10n.t(.clearAllFavorites),
                attributes: store.favorites.isEmpty ? [.destructive, .disabled] : [.destructive]
            ) { [weak self] _ in
                self?.confirmClearFavorites()
            }
        }
        children.append(clearAction)
        return UIMenu(children: children)
    }

    private func presentCreateGroup() {
        let alert = UIAlertController(
            title: L10n.t(.createGroup),
            message: nil,
            preferredStyle: .alert
        )
        alert.addTextField { textField in
            textField.placeholder = L10n.t(.groupNamePlaceholder)
            textField.autocapitalizationType = .none
            textField.returnKeyType = .done
        }
        alert.addAction(UIAlertAction(title: L10n.t(.cancel), style: .cancel))
        alert.addAction(UIAlertAction(title: L10n.t(.create), style: .default) { [weak self] _ in
            guard let self else { return }
            let name = alert.textFields?.first?.text?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !name.isEmpty else { return }
            let existing = self.store.favoriteGroups.contains {
                $0.displayName.caseInsensitiveCompare(name) == .orderedSame
            }
            if existing {
                let exists = UIAlertController(
                    title: L10n.t(.groupExistsMessage),
                    message: nil,
                    preferredStyle: .alert
                )
                exists.addAction(UIAlertAction(title: L10n.t(.done), style: .default))
                self.present(exists, animated: true)
            } else {
                self.store.createFavoriteGroup(named: name)
            }
        })
        present(alert, animated: true)
    }

    private func confirmClearSessions() {
        let alert = UIAlertController(title: L10n.t(.clearSessionsTitle), message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: L10n.f(.clearSessionsAction, store.sessions.count), style: .destructive) { [weak self] _ in
            Task { @MainActor in
                await self?.store.clearAllSessions()
            }
        })
        alert.addAction(UIAlertAction(title: L10n.t(.cancel), style: .cancel))
        alert.popoverPresentationController?.barButtonItem = moreBarItem
        present(alert, animated: true)
    }

    private func confirmClearFavorites() {
        let alert = UIAlertController(title: L10n.t(.clearFavoritesTitle), message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: L10n.f(.clearFavoritesAction, store.favorites.count), style: .destructive) { [weak self] _ in
            self?.store.clearAllFavorites()
        })
        alert.addAction(UIAlertAction(title: L10n.t(.cancel), style: .cancel))
        alert.popoverPresentationController?.barButtonItem = moreBarItem
        present(alert, animated: true)
    }

    private func confirmDeleteGroup(_ group: FavoriteGroup, sourceView: UIView?) {
        let count = store.favorites(inGroup: group.id).count
        let alert = UIAlertController(
            title: L10n.f(.deleteGroupTitle, group.displayName),
            message: L10n.f(.deleteGroupMessage, count),
            preferredStyle: .actionSheet
        )
        alert.addAction(UIAlertAction(title: L10n.t(.deleteGroupAction), style: .destructive) { [weak self] _ in
            self?.store.deleteFavoriteGroup(id: group.id)
        })
        alert.addAction(UIAlertAction(title: L10n.t(.cancel), style: .cancel))
        if let popover = alert.popoverPresentationController {
            popover.sourceView = sourceView ?? view
            popover.sourceRect = sourceView?.bounds
                ?? CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        }
        present(alert, animated: true)
    }
}

extension HistoryViewController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in tableView: UITableView) -> Int {
        2
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if section == 0 { return 1 }
        switch selectedSegment {
        case .sessions:
            return max(1, store.sessions.count)
        case .favorites:
            return max(1, store.favoriteGroups.count)
        }
    }

    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard section == 1 else { return nil }
        switch selectedSegment {
        case .sessions:
            return store.sessions.isEmpty ? nil : L10n.t(.swipeSessionHint)
        case .favorites:
            return store.favoriteGroups.isEmpty ? nil : L10n.t(.swipeGroupHint)
        }
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        section == 0 ? 10 : 6
    }

    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        section == 0 ? 4 : UITableView.automaticDimension
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.section == 0 {
            let cell = tableView.dequeueReusableCell(withIdentifier: SegmentedControlCell.reuseIdentifier, for: indexPath) as! SegmentedControlCell
            cell.embed(segmentedControl)
            return cell
        }

        switch selectedSegment {
        case .sessions:
            if store.sessions.isEmpty {
                let cell = tableView.dequeueReusableCell(withIdentifier: EmptyStateCell.reuseIdentifier, for: indexPath) as! EmptyStateCell
                cell.configure(
                    title: L10n.t(.noSessionsYet),
                    message: L10n.t(.noSessionsMessage),
                    showReset: false
                )
                return cell
            }
            let cell = tableView.dequeueReusableCell(withIdentifier: SessionTableViewCell.reuseIdentifier, for: indexPath) as! SessionTableViewCell
            let session = store.sessions[indexPath.row]
            cell.configure(session: session, isActive: session.id == store.activeSessionID)
            return cell

        case .favorites:
            if store.favoriteGroups.isEmpty {
                let cell = tableView.dequeueReusableCell(withIdentifier: EmptyStateCell.reuseIdentifier, for: indexPath) as! EmptyStateCell
                cell.configure(
                    title: store.favorites.isEmpty ? L10n.t(.noFavoritesYet) : L10n.t(.noGroupsYet),
                    message: store.favorites.isEmpty ? L10n.t(.noFavoritesMessage) : L10n.t(.noGroupsMessage),
                    showReset: false
                )
                return cell
            }
            let cell = tableView.dequeueReusableCell(withIdentifier: FavoriteGroupTableViewCell.reuseIdentifier, for: indexPath) as! FavoriteGroupTableViewCell
            let group = store.favoriteGroups[indexPath.row]
            let items = store.favorites(inGroup: group.id)
            let bytes = items.reduce(Int64(0)) { $0 + $1.capture.reqSize + $1.capture.respSize }
            cell.configure(name: group.displayName, count: items.count, totalBytes: bytes)
            return cell
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.section == 1 else { return }
        switch selectedSegment {
        case .sessions:
            guard store.sessions.indices.contains(indexPath.row) else { return }
            let session = store.sessions[indexPath.row]
            let detail = SessionDetailViewController(sessionID: session.id, store: store)
            navigationController?.pushViewController(detail, animated: true)

        case .favorites:
            guard store.favoriteGroups.indices.contains(indexPath.row) else { return }
            let group = store.favoriteGroups[indexPath.row]
            let detail = FavoriteGroupDetailViewController(groupID: group.id, store: store)
            navigationController?.pushViewController(detail, animated: true)
        }
    }

    func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        guard indexPath.section == 1 else { return false }
        switch selectedSegment {
        case .sessions: return store.sessions.indices.contains(indexPath.row)
        case .favorites: return store.favoriteGroups.indices.contains(indexPath.row)
        }
    }

    func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard indexPath.section == 1 else { return nil }
        let cell = tableView.cellForRow(at: indexPath)

        switch selectedSegment {
        case .sessions:
            guard store.sessions.indices.contains(indexPath.row) else { return nil }
            let session = store.sessions[indexPath.row]

            let delete = UIContextualAction(style: .destructive, title: L10n.t(.delete)) { [weak self] _, _, completion in
                Task { @MainActor in
                    await self?.store.deleteSession(session)
                }
                completion(true)
            }
            delete.image = UIImage(systemName: "trash")

            let export = UIContextualAction(style: .normal, title: L10n.t(.export)) { [weak self] _, _, completion in
                guard let self else {
                    completion(false)
                    return
                }
                CaptureExporter.presentFormatPicker(
                    captures: session.captures,
                    suggestedName: session.displayName,
                    from: self,
                    sourceView: cell
                )
                completion(true)
            }
            export.image = UIImage(systemName: "arrow.up.doc")
            export.backgroundColor = .systemBlue

            let rename = UIContextualAction(style: .normal, title: L10n.t(.rename)) { [weak self] _, _, completion in
                guard let self else {
                    completion(false)
                    return
                }
                FavoriteFlow.presentRename(
                    title: L10n.t(.renameSession),
                    currentName: session.displayName,
                    from: self
                ) { [weak self] name in
                    self?.store.renameSession(id: session.id, name: name)
                    return true
                }
                completion(true)
            }
            rename.image = UIImage(systemName: "pencil")
            rename.backgroundColor = .systemOrange

            let config = UISwipeActionsConfiguration(actions: [delete, export, rename])
            config.performsFirstActionWithFullSwipe = false
            return config

        case .favorites:
            guard store.favoriteGroups.indices.contains(indexPath.row) else { return nil }
            let group = store.favoriteGroups[indexPath.row]

            let delete = UIContextualAction(style: .destructive, title: L10n.t(.delete)) { [weak self] _, _, completion in
                self?.confirmDeleteGroup(group, sourceView: cell)
                completion(true)
            }
            delete.image = UIImage(systemName: "trash")

            let export = UIContextualAction(style: .normal, title: L10n.t(.export)) { [weak self] _, _, completion in
                guard let self else {
                    completion(false)
                    return
                }
                CaptureExporter.presentFormatPicker(
                    captures: self.store.favorites(inGroup: group.id).map(\.capture),
                    suggestedName: group.displayName,
                    from: self,
                    sourceView: cell
                )
                completion(true)
            }
            export.image = UIImage(systemName: "arrow.up.doc")
            export.backgroundColor = .systemBlue

            let rename = UIContextualAction(style: .normal, title: L10n.t(.rename)) { [weak self] _, _, completion in
                guard let self else {
                    completion(false)
                    return
                }
                FavoriteFlow.presentRename(
                    title: L10n.t(.renameGroup),
                    currentName: group.displayName,
                    from: self
                ) { [weak self] name in
                    self?.store.renameFavoriteGroup(id: group.id, name: name) ?? false
                }
                completion(true)
            }
            rename.image = UIImage(systemName: "pencil")
            rename.backgroundColor = .systemOrange

            let config = UISwipeActionsConfiguration(actions: [delete, export, rename])
            config.performsFirstActionWithFullSwipe = false
            return config
        }
    }
}

// MARK: - Session Detail Controller

@MainActor
final class SessionDetailViewController: UIViewController {
    private let sessionID: UUID
    private let store: CaptureStore

    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let searchController = UISearchController(searchResultsController: nil)
    private lazy var toast = ToastPresenter(hostView: view)

    private var searchText = ""
    private var selectedFilter: CaptureFilter = .all
    private var cancellables: Set<AnyCancellable> = []
    private var languageObserver: NSObjectProtocol?

    private var session: CaptureSession? {
        store.sessions.first { $0.id == sessionID }
    }

    private var filteredCaptures: [Capture] {
        guard let session else { return [] }
        return session.captures.filter { capture in
            selectedFilter.matches(capture) && capture.matches(query: searchText)
        }
    }

    init(sessionID: UUID, store: CaptureStore) {
        self.sessionID = sessionID
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = .systemGroupedBackground

        let deleteItem = UIBarButtonItem(
            image: UIImage(systemName: "trash"),
            style: .plain,
            target: self,
            action: #selector(confirmDeleteSession)
        )
        deleteItem.tintColor = .systemRed
        deleteItem.accessibilityLabel = L10n.t(.deleteSession)
        let exportItem = UIBarButtonItem(
            image: UIImage(systemName: "arrow.up.doc"),
            style: .plain,
            target: self,
            action: #selector(exportSession)
        )
        exportItem.accessibilityLabel = L10n.t(.export)
        navigationItem.rightBarButtonItems = [deleteItem, exportItem]

        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        navigationItem.searchController = searchController
        definesPresentationContext = true

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 76
        tableView.register(FilterChipsCell.self, forCellReuseIdentifier: FilterChipsCell.reuseIdentifier)
        tableView.register(CaptureTableViewCell.self, forCellReuseIdentifier: CaptureTableViewCell.reuseIdentifier)
        tableView.register(EmptyStateCell.self, forCellReuseIdentifier: EmptyStateCell.reuseIdentifier)

        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        store.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshUI()
            }
            .store(in: &cancellables)

        languageObserver = NotificationCenter.default.addObserver(
            forName: .appLanguageDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshUI()
            }
        }

        refreshUI()
    }

    deinit {
        if let languageObserver {
            NotificationCenter.default.removeObserver(languageObserver)
        }
    }

    private func refreshUI() {
        title = session?.name ?? session?.formattedCompactDateTime ?? L10n.t(.sessions)
        searchController.searchBar.placeholder = L10n.t(.filterSessionPlaceholder)
        tableView.reloadData()
    }

    @objc private func exportSession(_ sender: UIBarButtonItem) {
        guard let session else { return }
        CaptureExporter.presentFormatPicker(
            captures: session.captures,
            suggestedName: session.displayName,
            from: self,
            barButtonItem: sender
        )
    }

    @objc private func confirmDeleteSession(_ sender: UIBarButtonItem) {
        guard let session else { return }
        let alert = UIAlertController(title: L10n.t(.deleteSessionTitle), message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: L10n.t(.deleteSessionAction), style: .destructive) { [weak self] _ in
            Task { @MainActor in
                await self?.store.deleteSession(session)
                self?.navigationController?.popViewController(animated: true)
            }
        })
        alert.addAction(UIAlertAction(title: L10n.t(.cancel), style: .cancel))
        alert.popoverPresentationController?.barButtonItem = sender
        present(alert, animated: true)
    }
}

extension SessionDetailViewController: UISearchResultsUpdating {
    func updateSearchResults(for searchController: UISearchController) {
        searchText = searchController.searchBar.text ?? ""
        tableView.reloadData()
    }
}

extension SessionDetailViewController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in tableView: UITableView) -> Int {
        2
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if section == 0 {
            return (session?.captures.isEmpty ?? true) ? 0 : 1
        }
        return max(1, filteredCaptures.count)
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        if section == 0 {
            return (session?.captures.isEmpty ?? true) ? 0.01 : 8
        }
        return UITableView.automaticDimension
    }

    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        section == 0 ? 4 : 16
    }

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard section == 1, let session else { return nil }
        let container = UIView()
        let left = UILabel()
        left.text = L10n.t(.traffic)
        left.font = .preferredFont(forTextStyle: .footnote)
        left.textColor = .secondaryLabel
        left.translatesAutoresizingMaskIntoConstraints = false

        let right = UILabel()
        right.text = "\(filteredCaptures.count) · \(Capture.formatBytes(session.totalBytes))"
        right.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        right.textColor = .secondaryLabel
        right.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(left)
        container.addSubview(right)
        NSLayoutConstraint.activate([
            left.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            left.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -6),
            left.topAnchor.constraint(equalTo: container.topAnchor, constant: 8),
            right.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            right.centerYAnchor.constraint(equalTo: left.centerYAnchor),
        ])
        return container
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.section == 0 {
            let cell = tableView.dequeueReusableCell(withIdentifier: FilterChipsCell.reuseIdentifier, for: indexPath) as! FilterChipsCell
            let all = session?.captures ?? []
            var counts: [CaptureFilter: Int] = [:]
            for filter in CaptureFilter.allCases {
                counts[filter] = filter == .all ? all.count : all.reduce(0) { $0 + (filter.matches($1) ? 1 : 0) }
            }
            cell.configure(selected: selectedFilter, counts: counts)
            cell.onSelect = { [weak self] filter in
                self?.selectedFilter = filter
                self?.tableView.reloadData()
            }
            return cell
        }

        if filteredCaptures.isEmpty {
            let cell = tableView.dequeueReusableCell(withIdentifier: EmptyStateCell.reuseIdentifier, for: indexPath) as! EmptyStateCell
            let isEmptySession = session?.captures.isEmpty ?? true
            cell.configure(
                title: isEmptySession ? L10n.t(.noRequests) : L10n.t(.noMatchingRequests),
                message: isEmptySession ? L10n.t(.noRequestsMessage) : L10n.t(.noMatchingSessionMessage),
                showReset: !isEmptySession
            )
            cell.onResetFilters = { [weak self] in
                self?.searchText = ""
                self?.searchController.searchBar.text = ""
                self?.selectedFilter = .all
                self?.tableView.reloadData()
            }
            return cell
        }

        let cell = tableView.dequeueReusableCell(withIdentifier: CaptureTableViewCell.reuseIdentifier, for: indexPath) as! CaptureTableViewCell
        let capture = filteredCaptures[indexPath.row]
        cell.configure(with: capture, isFavorite: store.isFavorite(capture))
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.section == 1, filteredCaptures.indices.contains(indexPath.row) else { return }
        let detail = CaptureDetailViewController(capture: filteredCaptures[indexPath.row], store: store)
        navigationController?.pushViewController(detail, animated: true)
    }

    func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        indexPath.section == 1 && filteredCaptures.indices.contains(indexPath.row)
    }

    func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard indexPath.section == 1, filteredCaptures.indices.contains(indexPath.row) else { return nil }
        let capture = filteredCaptures[indexPath.row]
        let isFav = store.isFavorite(capture)
        let cell = tableView.cellForRow(at: indexPath)
        let action = UIContextualAction(
            style: .normal,
            title: isFav ? L10n.t(.unfavorite) : L10n.t(.favorite)
        ) { [weak self] _, _, completion in
            guard let self else {
                completion(false)
                return
            }
            FavoriteFlow.toggleFavorite(
                capture,
                store: self.store,
                from: self,
                toast: self.toast,
                sourceView: cell
            )
            completion(true)
        }
        action.image = UIImage(systemName: isFav ? "star.slash" : "star.fill")
        action.backgroundColor = .systemOrange
        return UISwipeActionsConfiguration(actions: [action])
    }

    func tableView(
        _ tableView: UITableView,
        contextMenuConfigurationForRowAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard indexPath.section == 1, filteredCaptures.indices.contains(indexPath.row) else { return nil }
        let capture = filteredCaptures[indexPath.row]
        let cell = tableView.cellForRow(at: indexPath)
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            let isFav = self.store.isFavorite(capture)
            let favAction = UIAction(
                title: isFav ? L10n.t(.removeFromFavorites) : L10n.t(.addToFavorites),
                image: UIImage(systemName: isFav ? "star.slash" : "star")
            ) { _ in
                FavoriteFlow.toggleFavorite(
                    capture,
                    store: self.store,
                    from: self,
                    toast: self.toast,
                    sourceView: cell
                )
            }
            let copyURL = UIAction(title: L10n.t(.copyURL)) { _ in
                self.toast.copy(capture.fullURL, label: L10n.t(.copiedURL))
            }
            let copyCURL = UIAction(title: L10n.t(.copyCURL)) { _ in
                self.toast.copy(capture.cURLCommand, label: L10n.t(.copiedCURL))
            }
            let exportAction = UIAction(
                title: L10n.t(.exportHAR),
                image: UIImage(systemName: "arrow.up.doc")
            ) { _ in
                HARExporter.export(
                    captures: [capture],
                    suggestedName: HARExporter.singleCaptureName(capture),
                    from: self,
                    sourceView: cell
                )
            }
            return UIMenu(children: [
                UIMenu(options: .displayInline, children: [favAction]),
                copyURL,
                copyCURL,
                exportAction,
            ])
        }
    }
}

// MARK: - Favorite Group Detail Controller

@MainActor
final class FavoriteGroupDetailViewController: UIViewController {
    private let groupID: UUID
    private let store: CaptureStore

    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private lazy var toast = ToastPresenter(hostView: view)
    private var cancellables: Set<AnyCancellable> = []
    private var languageObserver: NSObjectProtocol?

    private var group: FavoriteGroup? {
        store.group(withID: groupID)
    }

    private var items: [FavoriteCapture] {
        store.favorites(inGroup: groupID)
    }

    init(groupID: UUID, store: CaptureStore) {
        self.groupID = groupID
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = .systemGroupedBackground

        let exportItem = UIBarButtonItem(
            image: UIImage(systemName: "arrow.up.doc"),
            style: .plain,
            target: self,
            action: #selector(exportGroupHAR)
        )
        navigationItem.rightBarButtonItem = exportItem

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 76
        tableView.register(CaptureTableViewCell.self, forCellReuseIdentifier: CaptureTableViewCell.reuseIdentifier)
        tableView.register(EmptyStateCell.self, forCellReuseIdentifier: EmptyStateCell.reuseIdentifier)

        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        store.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshUI()
            }
            .store(in: &cancellables)

        languageObserver = NotificationCenter.default.addObserver(
            forName: .appLanguageDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshUI()
            }
        }

        refreshUI()
    }

    deinit {
        if let languageObserver {
            NotificationCenter.default.removeObserver(languageObserver)
        }
    }

    private func refreshUI() {
        title = group?.displayName ?? L10n.t(.favorites)
        navigationItem.rightBarButtonItem?.accessibilityLabel = L10n.t(.export)
        navigationItem.rightBarButtonItem?.isEnabled = !items.isEmpty
        tableView.reloadData()
    }

    @objc private func exportGroupHAR(_ sender: UIBarButtonItem) {
        CaptureExporter.presentFormatPicker(
            captures: items.map(\.capture),
            suggestedName: group?.displayName ?? "MitmCat-Favorites",
            from: self,
            barButtonItem: sender
        )
    }
}

extension FavoriteGroupDetailViewController: UITableViewDataSource, UITableViewDelegate {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        max(1, items.count)
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        10
    }

    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        16
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if items.isEmpty {
            let cell = tableView.dequeueReusableCell(withIdentifier: EmptyStateCell.reuseIdentifier, for: indexPath) as! EmptyStateCell
            cell.configure(
                title: L10n.t(.noFavoritesYet),
                message: L10n.t(.noFavoritesMessage),
                showReset: false
            )
            return cell
        }
        let cell = tableView.dequeueReusableCell(withIdentifier: CaptureTableViewCell.reuseIdentifier, for: indexPath) as! CaptureTableViewCell
        let item = items[indexPath.row]
        cell.configure(with: item.capture, isFavorite: true, showDate: true)
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard items.indices.contains(indexPath.row) else { return }
        let detail = CaptureDetailViewController(capture: items[indexPath.row].capture, store: store)
        navigationController?.pushViewController(detail, animated: true)
    }

    func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        items.indices.contains(indexPath.row)
    }

    func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard items.indices.contains(indexPath.row) else { return nil }
        let item = items[indexPath.row]
        let action = UIContextualAction(style: .destructive, title: L10n.t(.unfavorite)) { [weak self] _, _, completion in
            self?.store.removeFavorite(item)
            completion(true)
        }
        action.image = UIImage(systemName: "star.slash")
        let config = UISwipeActionsConfiguration(actions: [action])
        config.performsFirstActionWithFullSwipe = false
        return config
    }

    func tableView(
        _ tableView: UITableView,
        contextMenuConfigurationForRowAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard items.indices.contains(indexPath.row) else { return nil }
        let item = items[indexPath.row]
        let cell = tableView.cellForRow(at: indexPath)
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            let remove = UIAction(
                title: L10n.t(.removeFromFavorites),
                image: UIImage(systemName: "star.slash"),
                attributes: .destructive
            ) { _ in
                self.store.removeFavorite(item)
            }
            let copyURL = UIAction(title: L10n.t(.copyURL)) { _ in
                self.toast.copy(item.capture.fullURL, label: L10n.t(.copiedURL))
            }
            let copyCURL = UIAction(title: L10n.t(.copyCURL)) { _ in
                self.toast.copy(item.capture.cURLCommand, label: L10n.t(.copiedCURL))
            }
            let exportAction = UIAction(
                title: L10n.t(.exportHAR),
                image: UIImage(systemName: "arrow.up.doc")
            ) { _ in
                HARExporter.export(
                    captures: [item.capture],
                    suggestedName: HARExporter.singleCaptureName(item.capture),
                    from: self,
                    sourceView: cell
                )
            }
            return UIMenu(children: [
                UIMenu(options: .displayInline, children: [remove]),
                copyURL,
                copyCURL,
                exportAction,
            ])
        }
    }
}

// MARK: - Helper Cells

private final class SegmentedControlCell: UITableViewCell {
    static let reuseIdentifier = "SegmentedControlCell"

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        backgroundColor = .clear
        contentView.backgroundColor = .clear
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func embed(_ control: UISegmentedControl) {
        if control.superview !== contentView {
            control.removeFromSuperview()
            control.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(control)
            NSLayoutConstraint.activate([
                control.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 2),
                control.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -2),
                control.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
                control.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            ])
        }
    }
}

private final class SessionTableViewCell: UITableViewCell {
    static let reuseIdentifier = "SessionTableViewCell"

    private let dateLabel = UILabel()
    private let activeBadge = BadgeLabel()
    private let durationLabel = UILabel()
    private let metaLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        accessoryType = .disclosureIndicator

        dateLabel.font = .monospacedSystemFont(ofSize: 14.5, weight: .semibold)
        dateLabel.textColor = .label
        dateLabel.lineBreakMode = .byTruncatingTail

        activeBadge.configureActivePill()

        durationLabel.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        durationLabel.textColor = .secondaryLabel
        durationLabel.setContentHuggingPriority(.required, for: .horizontal)

        let topRow = UIStackView(arrangedSubviews: [dateLabel, UIView(), activeBadge, durationLabel])
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = 8

        metaLabel.numberOfLines = 1

        let root = UIStackView(arrangedSubviews: [topRow, metaLabel])
        root.axis = .vertical
        root.spacing = 5
        root.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(session: CaptureSession, isActive: Bool) {
        // Custom names show as the title with the start time in the meta line;
        // unnamed sessions keep the date/time title as before.
        if let name = session.name, !name.isEmpty {
            dateLabel.text = name
            dateLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        } else {
            dateLabel.text = session.formattedStartDateTime
            dateLabel.font = .monospacedSystemFont(ofSize: 14.5, weight: .semibold)
        }
        activeBadge.configureActivePill()
        activeBadge.isHidden = !isActive
        if isActive {
            durationLabel.isHidden = true
        } else if let duration = session.formattedDuration {
            durationLabel.text = duration
            durationLabel.isHidden = false
        } else {
            durationLabel.isHidden = true
        }

        let monoFont = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let dot = NSAttributedString(
            string: " · ",
            attributes: [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.quaternaryLabel]
        )
        let meta = NSMutableAttributedString()
        if let name = session.name, !name.isEmpty {
            meta.append(NSAttributedString(
                string: session.formattedStartDateTime,
                attributes: [.font: monoFont, .foregroundColor: UIColor.secondaryLabel]
            ))
            meta.append(dot)
        }
        let requestsText = session.requestCount == 1
            ? L10n.f(.requestCountSingular, session.requestCount)
            : L10n.f(.requestsCount, session.requestCount)
        meta.append(NSAttributedString(
            string: requestsText,
            attributes: [.font: monoFont, .foregroundColor: UIColor.secondaryLabel]
        ))
        meta.append(dot)
        meta.append(NSAttributedString(
            string: Capture.formatBytes(session.totalBytes),
            attributes: [.font: monoFont, .foregroundColor: UIColor.secondaryLabel]
        ))
        if session.errorCount > 0 {
            meta.append(dot)
            meta.append(NSAttributedString(
                string: L10n.f(.errorsCount, session.errorCount),
                attributes: [.font: monoFont, .foregroundColor: UIColor.systemRed]
            ))
        }
        metaLabel.attributedText = meta
    }
}

private final class FavoriteGroupTableViewCell: UITableViewCell {
    static let reuseIdentifier = "FavoriteGroupTableViewCell"

    private let iconView = UIImageView()
    private let nameLabel = UILabel()
    private let metaLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        accessoryType = .disclosureIndicator

        let iconConfig = UIImage.SymbolConfiguration(pointSize: 17, weight: .regular)
        iconView.image = UIImage(systemName: "folder.fill", withConfiguration: iconConfig)
        iconView.tintColor = .systemOrange
        iconView.contentMode = .scaleAspectFit
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        iconView.widthAnchor.constraint(equalToConstant: 26).isActive = true

        nameLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        nameLabel.textColor = .label
        nameLabel.lineBreakMode = .byTruncatingTail

        metaLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        metaLabel.textColor = .secondaryLabel

        let textStack = UIStackView(arrangedSubviews: [nameLabel, metaLabel])
        textStack.axis = .vertical
        textStack.spacing = 3

        let root = UIStackView(arrangedSubviews: [iconView, textStack])
        root.axis = .horizontal
        root.alignment = .center
        root.spacing = 10
        root.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(name: String, count: Int, totalBytes: Int64) {
        nameLabel.text = name
        metaLabel.text = "\(L10n.f(.groupItemsCount, count)) · \(Capture.formatBytes(totalBytes))"
    }
}
