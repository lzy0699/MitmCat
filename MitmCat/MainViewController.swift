import Combine
import NetworkExtension
import UIKit

@MainActor
final class MainViewController: UIViewController {
    private let store = CaptureStore()

    // Fixed header (title, Capture card, filter chips, TRAFFIC row) lives
    // outside the table so only the capture list scrolls underneath it.
    private let headerStack = UIStackView()
    private let titleLabel = UILabel()
    private let captureCard = UIView()
    private let captureTitleLabel = UILabel()
    private let captureSubtitleLabel = UILabel()
    private let captureSpinner = UIActivityIndicatorView(style: .medium)
    private let captureSwitch = UISwitch()
    private let errorCard = UIView()
    private let errorLabel = UILabel()
    private let errorDismissButton = UIButton(type: .system)
    private let hintLabel = UILabel()
    private let chipsView = FilterChipsView()
    private let trafficRow = UIStackView()
    private let trafficLabel = UILabel()
    private let trafficCountLabel = UILabel()
    private let pauseButton = UIButton(type: .system)
    private let clearButton = UIButton(type: .system)
    private let deleteFilteredButton = UIButton(type: .system)

    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let searchController = UISearchController(searchResultsController: nil)
    private let refreshControl = UIRefreshControl()
    private lazy var toast = ToastPresenter(hostView: view)

    private var settingsItem: UIBarButtonItem?
    private var logsItem: UIBarButtonItem?
    private var historyItem: UIBarButtonItem?
    private var headerLeading: NSLayoutConstraint?
    private var headerTrailing: NSLayoutConstraint?

    private var cancellables: Set<AnyCancellable> = []
    private var foregroundObserver: NSObjectProtocol?
    private var languageObserver: NSObjectProtocol?
    private var reloadScheduled = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground

        // The big title is part of the fixed header, so the navigation bar
        // itself stays compact and never collapses while the list scrolls.
        navigationController?.navigationBar.prefersLargeTitles = false
        navigationItem.largeTitleDisplayMode = .never
        title = nil

        let settings = UIBarButtonItem(
            image: UIImage(systemName: "gearshape"),
            style: .plain,
            target: self,
            action: #selector(openSettings)
        )
        settingsItem = settings
        let logs = UIBarButtonItem(
            image: UIImage(systemName: "doc.text"),
            style: .plain,
            target: self,
            action: #selector(openLogs)
        )
        logsItem = logs
        // Gear sits to the left of the logs button.
        navigationItem.leftBarButtonItems = [settings, logs]

        let history = UIBarButtonItem(
            image: UIImage(systemName: "clock.arrow.circlepath"),
            style: .plain,
            target: self,
            action: #selector(openHistory)
        )
        historyItem = history
        navigationItem.rightBarButtonItem = history

        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true
        navigationItem.backButtonTitle = "MitmCat"

        setupHeader()

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 76
        tableView.sectionHeaderTopPadding = 0
        tableView.register(CaptureTableViewCell.self, forCellReuseIdentifier: CaptureTableViewCell.reuseIdentifier)
        tableView.register(EmptyStateCell.self, forCellReuseIdentifier: EmptyStateCell.reuseIdentifier)

        refreshControl.addTarget(self, action: #selector(handlePullToRefresh), for: .valueChanged)
        tableView.refreshControl = refreshControl

        view.addSubview(tableView)
        let leading = headerStack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20)
        let trailing = headerStack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20)
        headerLeading = leading
        headerTrailing = trailing
        NSLayoutConstraint.activate([
            headerStack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6),
            leading,
            trailing,

            tableView.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 2),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        updateHeaderMargins()

        chipsView.onSelect = { [weak self] filter in
            self?.store.selectedFilter = filter
        }

        store.objectWillChange
            .sink { [weak self] _ in
                self?.scheduleReload()
            }
            .store(in: &cancellables)

        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                await self?.store.refreshCaptures()
            }
        }
        languageObserver = NotificationCenter.default.addObserver(
            forName: .appLanguageDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.applyLanguage()
            }
        }

        applyLanguage()
        updateHeader()
    }

    deinit {
        if let foregroundObserver {
            NotificationCenter.default.removeObserver(foregroundObserver)
        }
        if let languageObserver {
            NotificationCenter.default.removeObserver(languageObserver)
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateHeaderMargins()
    }

    /// Match the inset-grouped table margins (16pt compact, 20pt regular).
    private func updateHeaderMargins() {
        let margin: CGFloat = traitCollection.horizontalSizeClass == .regular ? 20 : 16
        headerLeading?.constant = margin
        headerTrailing?.constant = -margin
    }

    // MARK: - Fixed header

    private func setupHeader() {
        headerStack.axis = .vertical
        headerStack.spacing = 12
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerStack)

        titleLabel.text = "MitmCat"
        titleLabel.font = .systemFont(ofSize: 34, weight: .bold)
        titleLabel.textColor = .label
        headerStack.addArrangedSubview(titleLabel)

        // Capture toggle card
        captureCard.backgroundColor = .secondarySystemGroupedBackground
        captureCard.layer.cornerRadius = 12
        captureCard.layer.cornerCurve = .continuous

        captureTitleLabel.font = .preferredFont(forTextStyle: .body)
        captureTitleLabel.textColor = .label
        captureSpinner.hidesWhenStopped = true
        captureSpinner.transform = CGAffineTransform(scaleX: 0.72, y: 0.72)
        captureSubtitleLabel.font = .preferredFont(forTextStyle: .footnote)
        captureSubtitleLabel.textColor = .secondaryLabel

        let subtitleStack = UIStackView(arrangedSubviews: [captureSpinner, captureSubtitleLabel])
        subtitleStack.axis = .horizontal
        subtitleStack.alignment = .center
        subtitleStack.spacing = 6

        let textStack = UIStackView(arrangedSubviews: [captureTitleLabel, subtitleStack])
        textStack.axis = .vertical
        textStack.spacing = 2

        captureSwitch.onTintColor = .systemGreen
        captureSwitch.addTarget(self, action: #selector(captureSwitchChanged), for: .valueChanged)
        captureSwitch.setContentHuggingPriority(.required, for: .horizontal)

        let captureRow = UIStackView(arrangedSubviews: [textStack, captureSwitch])
        captureRow.axis = .horizontal
        captureRow.alignment = .center
        captureRow.spacing = 12
        captureRow.isLayoutMarginsRelativeArrangement = true
        captureRow.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        captureRow.translatesAutoresizingMaskIntoConstraints = false
        captureCard.addSubview(captureRow)
        NSLayoutConstraint.activate([
            captureRow.topAnchor.constraint(equalTo: captureCard.topAnchor),
            captureRow.bottomAnchor.constraint(equalTo: captureCard.bottomAnchor),
            captureRow.leadingAnchor.constraint(equalTo: captureCard.leadingAnchor),
            captureRow.trailingAnchor.constraint(equalTo: captureCard.trailingAnchor),
        ])
        headerStack.addArrangedSubview(captureCard)

        // Error banner (hidden unless the tunnel reported an error)
        errorCard.backgroundColor = .secondarySystemGroupedBackground
        errorCard.layer.cornerRadius = 12
        errorCard.layer.cornerCurve = .continuous
        errorLabel.font = .preferredFont(forTextStyle: .footnote)
        errorLabel.textColor = .systemRed
        errorLabel.numberOfLines = 0
        errorDismissButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .medium)
        errorDismissButton.setTitleColor(.systemRed, for: .normal)
        errorDismissButton.setContentHuggingPriority(.required, for: .horizontal)
        errorDismissButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        errorDismissButton.addAction(UIAction { [weak self] _ in
            self?.store.tunnel.clearError()
        }, for: .touchUpInside)
        let errorRow = UIStackView(arrangedSubviews: [errorLabel, errorDismissButton])
        errorRow.axis = .horizontal
        errorRow.alignment = .top
        errorRow.spacing = 10
        errorRow.isLayoutMarginsRelativeArrangement = true
        errorRow.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        errorRow.translatesAutoresizingMaskIntoConstraints = false
        errorCard.addSubview(errorRow)
        NSLayoutConstraint.activate([
            errorRow.topAnchor.constraint(equalTo: errorCard.topAnchor),
            errorRow.bottomAnchor.constraint(equalTo: errorCard.bottomAnchor),
            errorRow.leadingAnchor.constraint(equalTo: errorCard.leadingAnchor),
            errorRow.trailingAnchor.constraint(equalTo: errorCard.trailingAnchor),
        ])
        headerStack.addArrangedSubview(errorCard)

        hintLabel.font = .preferredFont(forTextStyle: .footnote)
        hintLabel.textColor = .secondaryLabel
        hintLabel.numberOfLines = 0
        headerStack.addArrangedSubview(hintLabel)

        headerStack.addArrangedSubview(chipsView)
        chipsView.heightAnchor.constraint(equalToConstant: 38).isActive = true

        // TRAFFIC row
        trafficLabel.font = .preferredFont(forTextStyle: .footnote)
        trafficLabel.textColor = .secondaryLabel
        trafficCountLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        trafficCountLabel.textColor = .secondaryLabel
        trafficRow.axis = .horizontal
        trafficRow.alignment = .center
        trafficRow.spacing = 8
        trafficRow.addArrangedSubview(trafficLabel)
        trafficRow.addArrangedSubview(trafficCountLabel)
        trafficRow.addArrangedSubview(UIView())

        for (button, action) in [
            (pauseButton, #selector(pauseButtonTapped)),
            (deleteFilteredButton, #selector(deleteFilteredTapped)),
            (clearButton, #selector(clearButtonTapped)),
        ] {
            button.titleLabel?.font = .systemFont(ofSize: 12.5, weight: .medium)
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.addTarget(self, action: action, for: .touchUpInside)
            trafficRow.addArrangedSubview(button)
        }
        deleteFilteredButton.tintColor = .systemRed
        clearButton.tintColor = .systemRed
        trafficRow.isLayoutMarginsRelativeArrangement = true
        trafficRow.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4)
        headerStack.addArrangedSubview(trafficRow)
        headerStack.setCustomSpacing(4, after: chipsView)
    }

    private func updateHeader() {
        let isActive = store.isEffectivelyConnected || store.tunnel.isConnectedOrConnecting
        let isBusy = store.isStartingVPN || store.tunnel.isTransitioning
        let isDisabled = store.tunnel.status == .disconnecting || store.isStartingVPN

        captureSubtitleLabel.text = proxySubtitle
        if captureSwitch.isOn != isActive {
            captureSwitch.setOn(isActive, animated: true)
        }
        captureSwitch.isEnabled = !isDisabled
        if isBusy {
            captureSpinner.startAnimating()
        } else {
            captureSpinner.stopAnimating()
        }

        let error = store.tunnel.lastError ?? ""
        errorCard.isHidden = error.isEmpty
        errorLabel.text = error

        hintLabel.isHidden = store.isEffectivelyConnected || !store.captures.isEmpty

        chipsView.isHidden = store.captures.isEmpty
        if !store.captures.isEmpty {
            var counts: [CaptureFilter: Int] = [:]
            for filter in CaptureFilter.allCases {
                counts[filter] = store.count(for: filter)
            }
            chipsView.configure(selected: store.selectedFilter, counts: counts)
        }

        let showTraffic = !store.captures.isEmpty || store.isEffectivelyConnected
        trafficRow.isHidden = !showTraffic

        pauseButton.isHidden = !store.isEffectivelyConnected
        pauseButton.setTitle(
            store.isPaused ? L10n.t(.resumeCapture) : L10n.t(.pauseCapture),
            for: .normal
        )
        pauseButton.setImage(
            UIImage(systemName: store.isPaused ? "play.circle.fill" : "pause.circle"),
            for: .normal
        )
        pauseButton.tintColor = store.isPaused ? .systemOrange : nil
        pauseButton.accessibilityLabel = store.isPaused ? L10n.t(.resumeCapture) : L10n.t(.pauseCapture)

        clearButton.isHidden = store.captures.isEmpty
        clearButton.setTitle(L10n.t(.clearCurrent), for: .normal)
        clearButton.setImage(UIImage(systemName: "trash"), for: .normal)

        let showDeleteFiltered = store.isFiltered && !store.filteredCaptures.isEmpty
        deleteFilteredButton.isHidden = !showDeleteFiltered
        if showDeleteFiltered {
            deleteFilteredButton.setTitle(
                "\(L10n.t(.deleteFiltered)) (\(store.filteredCaptures.count))",
                for: .normal
            )
            deleteFilteredButton.setImage(UIImage(systemName: "trash.slash"), for: .normal)
        }
        if store.isFiltered {
            trafficCountLabel.text = L10n.f(.ofCount, store.filteredCaptures.count, store.captures.count)
        } else if !store.captures.isEmpty {
            trafficCountLabel.text = "\(store.captures.count) · \(Capture.formatBytes(store.totalBytes))"
        } else {
            trafficCountLabel.text = nil
        }
    }

    private func applyLanguage() {
        settingsItem?.accessibilityLabel = L10n.t(.settings)
        logsItem?.accessibilityLabel = L10n.t(.logs)
        historyItem?.accessibilityLabel = L10n.t(.historyAndFavorites)
        searchController.searchBar.placeholder = L10n.t(.searchPlaceholder)
        captureTitleLabel.text = L10n.t(.capture)
        errorDismissButton.setTitle(L10n.t(.dismiss), for: .normal)
        hintLabel.text = L10n.t(.interceptHint)
        trafficLabel.text = L10n.t(.traffic)
        updateHeader()
        tableView.reloadData()
    }

    private func scheduleReload() {
        guard !reloadScheduled else { return }
        reloadScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.reloadScheduled = false
            self.updateHeader()
            self.tableView.reloadData()
        }
    }

    @objc private func captureSwitchChanged() {
        store.setVPNEnabled(captureSwitch.isOn)
    }

    @objc private func pauseButtonTapped() {
        store.setPaused(!store.isPaused)
    }

    @objc private func clearButtonTapped() {
        let count = store.captures.count
        guard count > 0 else { return }
        let alert = UIAlertController(
            title: L10n.t(.clearCurrentTitle),
            message: L10n.f(.clearCurrentMessage, count),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: L10n.t(.cancel), style: .cancel))
        alert.addAction(UIAlertAction(
            title: L10n.f(.clearCurrentAction, count),
            style: .destructive
        ) { [weak self] _ in
            Task { @MainActor in
                await self?.store.clearCurrentCaptures()
            }
        })
        present(alert, animated: true)
    }

    @objc private func deleteFilteredTapped() {
        let targets = store.filteredCaptures
        guard store.isFiltered, !targets.isEmpty else { return }
        let alert = UIAlertController(
            title: L10n.t(.deleteFilteredTitle),
            message: L10n.f(.deleteFilteredMessage, targets.count),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: L10n.t(.cancel), style: .cancel))
        alert.addAction(UIAlertAction(
            title: L10n.f(.deleteFilteredAction, targets.count),
            style: .destructive
        ) { [weak self] _ in
            self?.store.deleteCaptures(fingerprints: Set(targets.map(\.fingerprint)))
        })
        present(alert, animated: true)
    }

    @objc private func openSettings() {
        let settingsVC = SettingsViewController()
        let nav = UINavigationController(rootViewController: settingsVC)
        present(nav, animated: true)
    }

    @objc private func openLogs() {
        let logsVC = ProxyLogViewController(store: store)
        let nav = UINavigationController(rootViewController: logsVC)
        present(nav, animated: true)
    }

    @objc private func openHistory() {
        let vc = HistoryViewController(store: store)
        navigationController?.pushViewController(vc, animated: true)
    }

    @objc private func handlePullToRefresh() {
        Task { @MainActor in
            await store.refreshCaptures()
            refreshControl.endRefreshing()
        }
    }

    private var proxySubtitle: String {
        if store.isEffectivelyConnected {
            return store.isPaused
                ? "\(L10n.t(.paused)) · 127.0.0.1:11451"
                : "127.0.0.1:11451"
        }
        switch store.tunnel.status {
        case .connecting, .reasserting:
            return L10n.t(.connecting)
        case .disconnecting:
            return L10n.t(.disconnecting)
        default:
            return L10n.t(.stopped)
        }
    }

    private func share(_ capture: Capture, sourceView: UIView?) {
        let activity = UIActivityViewController(activityItems: [capture.detailText], applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            popover.sourceView = sourceView ?? view
            popover.sourceRect = sourceView?.bounds ?? CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        }
        present(activity, animated: true)
    }
}

extension MainViewController: UISearchResultsUpdating {
    func updateSearchResults(for searchController: UISearchController) {
        let text = searchController.searchBar.text ?? ""
        if store.searchText != text {
            store.searchText = text
        }
    }
}

extension MainViewController: UITableViewDataSource, UITableViewDelegate {
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        max(1, store.filteredCaptures.count)
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        0.01
    }

    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        16
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if store.filteredCaptures.isEmpty {
            let cell = tableView.dequeueReusableCell(withIdentifier: EmptyStateCell.reuseIdentifier, for: indexPath) as! EmptyStateCell
            if store.isFiltered {
                cell.configure(
                    title: L10n.t(.noMatchingRequests),
                    message: L10n.t(.noMatchingMessage),
                    showReset: true
                )
            } else if store.isEffectivelyConnected {
                cell.configure(
                    title: L10n.t(.listeningForTraffic),
                    message: L10n.t(.listeningMessage),
                    showReset: false
                )
            } else {
                cell.configure(
                    title: L10n.t(.noCapturesYet),
                    message: L10n.t(.noCapturesMessage),
                    showReset: false
                )
            }
            cell.onResetFilters = { [weak self] in
                guard let self else { return }
                self.searchController.searchBar.text = ""
                self.store.resetFilters()
            }
            return cell
        }

        let cell = tableView.dequeueReusableCell(withIdentifier: CaptureTableViewCell.reuseIdentifier, for: indexPath) as! CaptureTableViewCell
        let capture = store.filteredCaptures[indexPath.row]
        cell.configure(with: capture, isFavorite: store.isFavorite(capture))
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard !store.filteredCaptures.isEmpty,
              store.filteredCaptures.indices.contains(indexPath.row)
        else { return }
        let capture = store.filteredCaptures[indexPath.row]
        let detail = CaptureDetailViewController(capture: capture, store: store)
        navigationController?.pushViewController(detail, animated: true)
    }

    func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        store.filteredCaptures.indices.contains(indexPath.row)
    }

    func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard !store.filteredCaptures.isEmpty,
              store.filteredCaptures.indices.contains(indexPath.row)
        else { return nil }

        let capture = store.filteredCaptures[indexPath.row]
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
        guard !store.filteredCaptures.isEmpty,
              store.filteredCaptures.indices.contains(indexPath.row)
        else { return nil }

        let capture = store.filteredCaptures[indexPath.row]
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

            var copyActions: [UIAction] = [
                UIAction(title: L10n.t(.copyURL)) { _ in
                    self.toast.copy(capture.fullURL, label: L10n.t(.copiedURL))
                },
                UIAction(title: L10n.t(.copyCURL)) { _ in
                    self.toast.copy(capture.cURLCommand, label: L10n.t(.copiedCURL))
                },
            ]
            if !capture.respPreview.isEmpty {
                copyActions.append(UIAction(title: L10n.t(.copyResponseBody)) { _ in
                    self.toast.copy(capture.respPreview, label: L10n.t(.copiedResponseBody))
                })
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
            let shareAction = UIAction(
                title: L10n.t(.shareCapture),
                image: UIImage(systemName: "square.and.arrow.up")
            ) { _ in
                self.share(capture, sourceView: cell)
            }

            return UIMenu(children: [
                UIMenu(options: .displayInline, children: [favAction]),
                UIMenu(options: .displayInline, children: copyActions),
                exportAction,
                shareAction,
            ])
        }
    }
}
