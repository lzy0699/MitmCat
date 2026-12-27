import Combine
import UIKit

@MainActor
final class CaptureDetailViewController: UIViewController {
    private let capture: Capture
    private let store: CaptureStore

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let segmentedControl = UISegmentedControl(items: [L10n.t(.overview), L10n.t(.request), L10n.t(.response)])

    private let overviewContainer = UIStackView()
    private let requestContainer = UIStackView()
    private let responseContainer = UIStackView()

    private var favoriteActionRowButton: UIButton?
    private var favoriteBarItem: UIBarButtonItem?
    private var exportBarItem: UIBarButtonItem?
    private var moreBarItem: UIBarButtonItem?
    private var languageObserver: NSObjectProtocol?
    private lazy var toast = ToastPresenter(hostView: view)
    private var cancellables: Set<AnyCancellable> = []

    init(capture: Capture, store: CaptureStore) {
        self.capture = capture
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = capture.host
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = .systemGroupedBackground

        setupToolbar()
        setupLayout()
        rebuildContent()

        segmentedControl.selectedSegmentIndex = 2
        updateSelectedTab()

        languageObserver = NotificationCenter.default.addObserver(
            forName: .appLanguageDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.applyLanguage()
            }
        }

        store.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshFavoriteUI()
            }
            .store(in: &cancellables)
    }

    deinit {
        if let languageObserver {
            NotificationCenter.default.removeObserver(languageObserver)
        }
    }

    private func applyLanguage() {
        segmentedControl.setTitle(L10n.t(.overview), forSegmentAt: 0)
        segmentedControl.setTitle(L10n.t(.request), forSegmentAt: 1)
        segmentedControl.setTitle(L10n.t(.response), forSegmentAt: 2)
        exportBarItem?.accessibilityLabel = L10n.t(.exportHAR)
        rebuildContent()
        updateSelectedTab()
        refreshFavoriteUI()
    }

    private func rebuildContent() {
        for view in contentStack.arrangedSubviews {
            contentStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for container in [overviewContainer, requestContainer, responseContainer] {
            for view in container.arrangedSubviews {
                container.removeArrangedSubview(view)
                view.removeFromSuperview()
            }
        }
        favoriteActionRowButton = nil
        buildSummaryCard()
        buildOverviewSection()
        buildRequestSection()
        buildResponseSection()
    }

    private func setupToolbar() {
        let favItem = UIBarButtonItem(
            image: UIImage(systemName: "star"),
            style: .plain,
            target: self,
            action: #selector(toggleFavorite)
        )
        let shareItem = UIBarButtonItem(
            image: UIImage(systemName: "square.and.arrow.up"),
            style: .plain,
            target: self,
            action: #selector(shareCapture)
        )
        let exportItem = UIBarButtonItem(
            image: UIImage(systemName: "arrow.up.doc"),
            style: .plain,
            target: self,
            action: #selector(exportHAR)
        )
        exportItem.accessibilityLabel = L10n.t(.exportHAR)
        exportBarItem = exportItem
        let moreItem = UIBarButtonItem(
            image: UIImage(systemName: "ellipsis.circle"),
            menu: makeMoreMenu()
        )
        favoriteBarItem = favItem
        moreBarItem = moreItem
        // First item is rightmost; the HAR export button sits immediately
        // to the left of the favorite (star) button.
        navigationItem.rightBarButtonItems = [moreItem, shareItem, favItem, exportItem]
        refreshFavoriteUI()
    }

    private func refreshFavoriteUI() {
        let isFav = store.isFavorite(capture)
        favoriteBarItem?.image = UIImage(systemName: isFav ? "star.fill" : "star")
        favoriteBarItem?.tintColor = isFav ? .systemOrange : nil
        favoriteBarItem?.accessibilityLabel = isFav ? L10n.t(.removeFromFavorites) : L10n.t(.addToFavorites)
        moreBarItem?.menu = makeMoreMenu()
        favoriteActionRowButton?.setTitle(isFav ? L10n.t(.removeFromFavorites) : L10n.t(.addToFavorites), for: .normal)
    }

    private func makeMoreMenu() -> UIMenu {
        let isFav = store.isFavorite(capture)
        let favAction = UIAction(title: isFav ? L10n.t(.removeFromFavorites) : L10n.t(.addToFavorites)) { [weak self] _ in
            self?.toggleFavorite()
        }

        var copyActions: [UIAction] = [
            UIAction(title: L10n.t(.copyURL)) { [weak self] _ in
                guard let self else { return }
                self.toast.copy(self.capture.fullURL, label: L10n.t(.copiedURL))
            },
            UIAction(title: L10n.t(.copyCURL)) { [weak self] _ in
                guard let self else { return }
                self.toast.copy(self.capture.cURLCommand, label: L10n.t(.copiedCURL))
            },
        ]
        if !capture.respPreview.isEmpty {
            copyActions.append(UIAction(title: L10n.t(.copyResponseBody)) { [weak self] _ in
                guard let self else { return }
                self.toast.copy(self.capture.respPreview, label: L10n.t(.copiedResponseBody))
            })
        }
        if !capture.reqPreview.isEmpty {
            copyActions.append(UIAction(title: L10n.t(.copyRequestBody)) { [weak self] _ in
                guard let self else { return }
                self.toast.copy(self.capture.reqPreview, label: L10n.t(.copiedRequestBody))
            })
        }

        let reportAction = UIAction(title: L10n.t(.copyFullReport)) { [weak self] _ in
            guard let self else { return }
            self.toast.copy(self.capture.detailText, label: L10n.t(.copiedFullReport))
        }
        let exportAction = UIAction(
            title: L10n.t(.exportHAR),
            image: UIImage(systemName: "arrow.up.doc")
        ) { [weak self] _ in
            guard let self else { return }
            HARExporter.export(
                captures: [self.capture],
                suggestedName: HARExporter.singleCaptureName(self.capture),
                from: self,
                barButtonItem: self.moreBarItem
            )
        }

        let replayAction = UIAction(
            title: L10n.t(.editAndReplay),
            image: UIImage(systemName: "pencil.and.outline")
        ) { [weak self] _ in
            self?.openReplay()
        }
        var children: [UIMenuElement] = [
            UIMenu(options: .displayInline, children: [favAction]),
            UIMenu(options: .displayInline, children: copyActions),
            reportAction,
            exportAction,
            replayAction,
        ]
        if capture.hasStoredRespBody || Capture.base64Payload(from: capture.respPreview) != nil {
            children.append(UIAction(
                title: L10n.t(.saveFile),
                image: UIImage(systemName: "square.and.arrow.down")
            ) { [weak self] _ in
                guard let self else { return }
                ResponseBodySaver.save(
                    capture: self.capture,
                    from: self,
                    barButtonItem: self.moreBarItem
                )
            })
        }
        return UIMenu(children: children)
    }

    @objc private func toggleFavorite() {
        FavoriteFlow.toggleFavorite(
            capture,
            store: store,
            from: self,
            toast: toast,
            barButtonItem: favoriteBarItem
        )
        refreshFavoriteUI()
    }

    private func openReplay() {
        let replay = ReplayViewController(capture: capture)
        navigationController?.pushViewController(replay, animated: true)
    }

    @objc private func exportHAR(_ sender: UIBarButtonItem) {
        HARExporter.export(
            captures: [capture],
            suggestedName: HARExporter.singleCaptureName(capture),
            from: self,
            barButtonItem: sender
        )
    }

    @objc private func shareCapture(_ sender: UIBarButtonItem) {
        let activity = UIActivityViewController(activityItems: [capture.detailText], applicationActivities: nil)
        activity.popoverPresentationController?.barButtonItem = sender
        present(activity, animated: true)
    }

    private func setupLayout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        view.addSubview(scrollView)

        contentStack.axis = .vertical
        contentStack.spacing = 14
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)

        segmentedControl.addTarget(self, action: #selector(segmentChanged), for: .valueChanged)

        for container in [overviewContainer, requestContainer, responseContainer] {
            container.axis = .vertical
            container.spacing = 14
        }

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 10),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -28),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -16),
        ])
    }

    @objc private func segmentChanged() {
        updateSelectedTab()
    }

    private func updateSelectedTab() {
        overviewContainer.isHidden = segmentedControl.selectedSegmentIndex != 0
        requestContainer.isHidden = segmentedControl.selectedSegmentIndex != 1
        responseContainer.isHidden = segmentedControl.selectedSegmentIndex != 2
    }

    // MARK: - Summary Card

    private func buildSummaryCard() {
        let card = makeCardContainer()
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
        ])

        let methodBadge = BadgeLabel()
        methodBadge.configureMethod(capture.method)
        let statusBadge = BadgeLabel()
        statusBadge.configureStatus(capture.status, hasError: capture.hasError)

        let schemeLabel = UILabel()
        schemeLabel.text = capture.scheme.uppercased()
        schemeLabel.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        schemeLabel.textColor = capture.isHTTPS ? .secondaryLabel : .systemOrange

        let timeLabel = UILabel()
        timeLabel.text = capture.compactDateTime
        timeLabel.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        timeLabel.textColor = .secondaryLabel
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)

        let topRow = UIStackView(arrangedSubviews: [methodBadge, statusBadge, schemeLabel, UIView(), timeLabel])
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = 8
        stack.addArrangedSubview(topRow)

        let urlButton = UIButton(type: .system)
        urlButton.backgroundColor = .tertiarySystemGroupedBackground
        urlButton.layer.cornerRadius = 8
        urlButton.layer.cornerCurve = .continuous
        urlButton.contentHorizontalAlignment = .leading
        var urlConfig = UIButton.Configuration.plain()
        urlConfig.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
        urlConfig.attributedTitle = AttributedString(NSAttributedString(
            string: capture.fullURL,
            attributes: [
                .font: UIFont.monospacedSystemFont(ofSize: 12.5, weight: .regular),
                .foregroundColor: UIColor.label,
            ]
        ))
        urlButton.configuration = urlConfig
        urlButton.titleLabel?.numberOfLines = 0
        urlButton.titleLabel?.lineBreakMode = .byCharWrapping
        urlButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.toast.copy(self.capture.fullURL, label: L10n.t(.copiedURL))
        }, for: .touchUpInside)
        stack.addArrangedSubview(urlButton)

        let metricsRow = UIStackView(arrangedSubviews: [
            makeMetricCell(label: L10n.t(.duration), value: capture.formattedDuration),
            makeMetricCell(label: L10n.t(.request), value: capture.formattedReqSize),
            makeMetricCell(label: L10n.t(.response), value: capture.formattedRespSize),
        ])
        metricsRow.axis = .horizontal
        metricsRow.distribution = .fillEqually
        metricsRow.spacing = 8
        stack.addArrangedSubview(metricsRow)

        if let error = capture.error, !error.isEmpty {
            let errorBox = UIView()
            errorBox.backgroundColor = UIColor.systemRed.withAlphaComponent(0.08)
            errorBox.layer.cornerRadius = 8
            errorBox.layer.cornerCurve = .continuous

            let errLabel = UILabel()
            errLabel.text = error
            errLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            errLabel.textColor = .systemRed
            errLabel.numberOfLines = 0
            errLabel.translatesAutoresizingMaskIntoConstraints = false
            errorBox.addSubview(errLabel)
            NSLayoutConstraint.activate([
                errLabel.topAnchor.constraint(equalTo: errorBox.topAnchor, constant: 10),
                errLabel.bottomAnchor.constraint(equalTo: errorBox.bottomAnchor, constant: -10),
                errLabel.leadingAnchor.constraint(equalTo: errorBox.leadingAnchor, constant: 10),
                errLabel.trailingAnchor.constraint(equalTo: errorBox.trailingAnchor, constant: -10),
            ])
            stack.addArrangedSubview(errorBox)
        }

        contentStack.addArrangedSubview(card)
        contentStack.addArrangedSubview(segmentedControl)
        contentStack.addArrangedSubview(overviewContainer)
        contentStack.addArrangedSubview(requestContainer)
        contentStack.addArrangedSubview(responseContainer)
    }

    private func makeMetricCell(label: String, value: String) -> UIView {
        let box = UIView()
        box.backgroundColor = .tertiarySystemGroupedBackground
        box.layer.cornerRadius = 8
        box.layer.cornerCurve = .continuous

        let title = UILabel()
        title.text = label
        title.font = .preferredFont(forTextStyle: .caption2)
        title.textColor = .secondaryLabel

        let val = UILabel()
        val.text = value
        val.font = .monospacedSystemFont(ofSize: 13, weight: .semibold)
        val.textColor = .label
        val.numberOfLines = 1

        let stack = UIStackView(arrangedSubviews: [title, val])
        stack.axis = .vertical
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: box.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -8),
            stack.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -10),
        ])
        return box
    }

    // MARK: - Overview Section

    private func buildOverviewSection() {
        var rows: [(String, String)] = [
            (L10n.t(.method), capture.method),
            (L10n.t(.status), capture.statusLabel),
            (L10n.t(.scheme), capture.scheme.uppercased()),
            (L10n.t(.host), capture.host),
            (L10n.t(.path), capture.path.isEmpty ? "/" : capture.path),
            (L10n.t(.timestamp), capture.detailedTime),
            (L10n.t(.duration), capture.formattedDuration),
            (L10n.t(.requestSize), "\(capture.formattedReqSize) (\(capture.reqSize) B)"),
            (L10n.t(.responseSize), "\(capture.formattedRespSize) (\(capture.respSize) B)"),
        ]
        if let ct = capture.responseContentType {
            rows.append((L10n.t(.contentType), ct))
        }

        let generalStack = UIStackView()
        generalStack.axis = .vertical
        for (index, item) in rows.enumerated() {
            generalStack.addArrangedSubview(makeKeyValueRow(key: item.0, value: item.1))
            if index < rows.count - 1 {
                generalStack.addArrangedSubview(makeInsetDivider())
            }
        }
        overviewContainer.addArrangedSubview(makeTitledCard(title: L10n.t(.general), content: generalStack))

        let actionsStack = UIStackView()
        actionsStack.axis = .vertical
        let favBtn = makeActionRow(title: store.isFavorite(capture) ? L10n.t(.removeFromFavorites) : L10n.t(.addToFavorites)) { [weak self] in
            self?.toggleFavorite()
        }
        favoriteActionRowButton = favBtn
        actionsStack.addArrangedSubview(favBtn)
        actionsStack.addArrangedSubview(makeInsetDivider())
        actionsStack.addArrangedSubview(makeActionRow(title: L10n.t(.copyURL)) { [weak self] in
            guard let self else { return }
            self.toast.copy(self.capture.fullURL, label: L10n.t(.copiedURL))
        })
        actionsStack.addArrangedSubview(makeInsetDivider())
        actionsStack.addArrangedSubview(makeActionRow(title: L10n.t(.copyCURL)) { [weak self] in
            guard let self else { return }
            self.toast.copy(self.capture.cURLCommand, label: L10n.t(.copiedCURL))
        })
        actionsStack.addArrangedSubview(makeInsetDivider())
        actionsStack.addArrangedSubview(makeActionRow(title: L10n.t(.copyFullReport)) { [weak self] in
            guard let self else { return }
            self.toast.copy(self.capture.detailText, label: L10n.t(.copiedFullReport))
        })
        actionsStack.addArrangedSubview(makeInsetDivider())
        actionsStack.addArrangedSubview(makeActionRow(title: L10n.t(.exportHAR)) { [weak self] in
            guard let self else { return }
            HARExporter.export(
                captures: [self.capture],
                suggestedName: HARExporter.singleCaptureName(self.capture),
                from: self
            )
        })
        actionsStack.addArrangedSubview(makeInsetDivider())
        actionsStack.addArrangedSubview(makeActionRow(title: L10n.t(.editAndReplay)) { [weak self] in
            self?.openReplay()
        })
        if capture.hasStoredRespBody || Capture.base64Payload(from: capture.respPreview) != nil {
            actionsStack.addArrangedSubview(makeInsetDivider())
            actionsStack.addArrangedSubview(makeActionRow(title: L10n.t(.saveFile)) { [weak self] in
                guard let self else { return }
                ResponseBodySaver.save(capture: self.capture, from: self)
            })
        }
        overviewContainer.addArrangedSubview(makeTitledCard(title: L10n.t(.actions), content: actionsStack))
    }

    private func makeKeyValueRow(key: String, value: String) -> UIView {
        let button = UIButton(type: .system)
        button.addAction(UIAction { [weak self] _ in
            self?.toast.copy(value, label: L10n.f(.copiedItem, key))
        }, for: .touchUpInside)

        let keyLabel = UILabel()
        keyLabel.text = key
        keyLabel.font = .preferredFont(forTextStyle: .subheadline)
        keyLabel.textColor = .secondaryLabel
        keyLabel.setContentHuggingPriority(.required, for: .horizontal)
        keyLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let valueLabel = UILabel()
        valueLabel.text = value
        valueLabel.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        valueLabel.textColor = .label
        valueLabel.textAlignment = .right
        valueLabel.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [keyLabel, valueLabel])
        stack.axis = .horizontal
        stack.alignment = .top
        stack.spacing = 12
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false

        button.addSubview(stack)
        NSLayoutConstraint.activate([
            keyLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 96),
            stack.topAnchor.constraint(equalTo: button.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -14),
        ])
        return button
    }

    private func makeActionRow(title: String, handler: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .preferredFont(forTextStyle: .subheadline)
        button.contentHorizontalAlignment = .leading
        var config = UIButton.Configuration.plain()
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)
        button.configuration = config
        button.addAction(UIAction { _ in handler() }, for: .touchUpInside)
        return button
    }

    // MARK: - Request & Response Sections

    private func buildRequestSection() {
        let headersCard = HeadersCardView(
            title: L10n.t(.requestHeaders),
            headers: capture.sortedReqHeaders,
            onCopy: { [weak self] text, label in self?.toast.copy(text, label: label) }
        )
        let bodyCard = BodyPreviewCardView(
            title: L10n.t(.body),
            rawBody: capture.reqPreview,
            byteCount: capture.reqSize,
            onCopy: { [weak self] text, label in self?.toast.copy(text, label: label) },
            onTapImage: { [weak self] image in self?.presentFullScreenImage(image) }
        )
        requestContainer.addArrangedSubview(headersCard)
        requestContainer.addArrangedSubview(bodyCard)
    }

    private func buildResponseSection() {
        if capture.hasStoredRespBody {
            let mediaCard = MediaPreviewCardView(
                capture: capture,
                onTapImage: { [weak self] image in self?.presentFullScreenImage(image) },
                onPlay: { [weak self] in
                    guard let self, let data = self.capture.respBodyData else { return }
                    MediaPlayerPresenter.play(
                        data: data,
                        fileName: self.capture.suggestedBodyFileName,
                        from: self
                    )
                },
                onSave: { [weak self] button in
                    guard let self else { return }
                    ResponseBodySaver.save(capture: self.capture, from: self, sourceView: button)
                }
            )
            responseContainer.addArrangedSubview(mediaCard)
        }
        let bodyCard = BodyPreviewCardView(
            title: L10n.t(.body),
            rawBody: capture.respPreview,
            byteCount: capture.respSize,
            onCopy: { [weak self] text, label in self?.toast.copy(text, label: label) },
            onTapImage: { [weak self] image in self?.presentFullScreenImage(image) }
        )
        let headersCard = HeadersCardView(
            title: L10n.t(.responseHeaders),
            headers: capture.sortedRespHeaders,
            onCopy: { [weak self] text, label in self?.toast.copy(text, label: label) }
        )
        responseContainer.addArrangedSubview(bodyCard)
        responseContainer.addArrangedSubview(headersCard)
    }

    private func presentFullScreenImage(_ image: UIImage) {
        present(FullScreenImageViewController(image: image), animated: true)
    }

    // MARK: - Card Helpers

    private func makeCardContainer() -> UIView {
        let view = UIView()
        view.backgroundColor = .secondarySystemGroupedBackground
        view.layer.cornerRadius = 14
        view.layer.cornerCurve = .continuous
        view.clipsToBounds = true
        return view
    }

    private func makeTitledCard(title: String, content: UIView) -> UIView {
        let card = makeCardContainer()
        let headerLabel = UILabel()
        headerLabel.text = title
        headerLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        headerLabel.textColor = .secondaryLabel
        headerLabel.translatesAutoresizingMaskIntoConstraints = false

        let headerWrap = UIView()
        headerWrap.addSubview(headerLabel)
        NSLayoutConstraint.activate([
            headerLabel.topAnchor.constraint(equalTo: headerWrap.topAnchor, constant: 10),
            headerLabel.bottomAnchor.constraint(equalTo: headerWrap.bottomAnchor, constant: -10),
            headerLabel.leadingAnchor.constraint(equalTo: headerWrap.leadingAnchor, constant: 14),
            headerLabel.trailingAnchor.constraint(equalTo: headerWrap.trailingAnchor, constant: -14),
        ])

        let stack = UIStackView(arrangedSubviews: [headerWrap, makeFullDivider(), content])
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
        ])
        return card
    }

    private func makeFullDivider() -> UIView {
        let line = UIView()
        line.backgroundColor = .separator
        line.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale).isActive = true
        return line
    }

    private func makeInsetDivider() -> UIView {
        let wrap = UIView()
        let line = UIView()
        line.backgroundColor = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(line)
        NSLayoutConstraint.activate([
            line.topAnchor.constraint(equalTo: wrap.topAnchor),
            line.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
            line.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 14),
            line.trailingAnchor.constraint(equalTo: wrap.trailingAnchor),
            line.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale),
        ])
        return wrap
    }
}

// MARK: - Collapsible Headers Card

private final class HeadersCardView: UIView {
    private let headers: [(key: String, value: String)]
    private let onCopy: (String, String) -> Void
    private var isExpanded = true

    private let chevronView = UIImageView()
    private let divider = UIView()
    private let bodyStack = UIStackView()

    init(title: String, headers: [(key: String, value: String)], onCopy: @escaping (String, String) -> Void) {
        self.headers = headers
        self.onCopy = onCopy
        super.init(frame: .zero)

        backgroundColor = .secondarySystemGroupedBackground
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
        clipsToBounds = true

        let chevronConfig = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        chevronView.image = UIImage(systemName: "chevron.down", withConfiguration: chevronConfig)
        chevronView.tintColor = .secondaryLabel
        chevronView.contentMode = .scaleAspectFit
        chevronView.widthAnchor.constraint(equalToConstant: 12).isActive = true

        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = .secondaryLabel

        let countLabel = UILabel()
        countLabel.text = "\(headers.count)"
        countLabel.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        countLabel.textColor = .secondaryLabel

        let toggleButton = UIButton(type: .system)
        let toggleStack = UIStackView(arrangedSubviews: [chevronView, titleLabel, countLabel])
        toggleStack.axis = .horizontal
        toggleStack.alignment = .center
        toggleStack.spacing = 6
        toggleStack.isUserInteractionEnabled = false
        toggleStack.translatesAutoresizingMaskIntoConstraints = false
        toggleButton.addSubview(toggleStack)
        NSLayoutConstraint.activate([
            toggleStack.topAnchor.constraint(equalTo: toggleButton.topAnchor),
            toggleStack.bottomAnchor.constraint(equalTo: toggleButton.bottomAnchor),
            toggleStack.leadingAnchor.constraint(equalTo: toggleButton.leadingAnchor),
            toggleStack.trailingAnchor.constraint(equalTo: toggleButton.trailingAnchor),
        ])
        toggleButton.addAction(UIAction { [weak self] _ in
            self?.toggleExpanded()
        }, for: .touchUpInside)

        let headerBar = UIStackView(arrangedSubviews: [toggleButton, UIView()])
        headerBar.axis = .horizontal
        headerBar.alignment = .center
        headerBar.spacing = 8
        headerBar.isLayoutMarginsRelativeArrangement = true
        headerBar.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14)

        if !headers.isEmpty {
            let copyBtn = UIButton(type: .system)
            copyBtn.setTitle(L10n.t(.copy), for: .normal)
            copyBtn.titleLabel?.font = .systemFont(ofSize: 12.5, weight: .medium)
            copyBtn.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                let all = self.headers.map { "\($0.key): \($0.value)" }.joined(separator: "\n")
                self.onCopy(all, L10n.t(.copiedHeaders))
            }, for: .touchUpInside)
            headerBar.addArrangedSubview(copyBtn)
        }

        divider.backgroundColor = .separator
        divider.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale).isActive = true

        bodyStack.axis = .vertical
        if headers.isEmpty {
            let empty = UILabel()
            empty.text = L10n.t(.noHeadersCaptured)
            empty.font = .preferredFont(forTextStyle: .subheadline)
            empty.textColor = .tertiaryLabel
            empty.textAlignment = .center
            empty.translatesAutoresizingMaskIntoConstraints = false
            let wrap = UIView()
            wrap.addSubview(empty)
            NSLayoutConstraint.activate([
                empty.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 18),
                empty.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -18),
                empty.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 14),
                empty.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -14),
            ])
            bodyStack.addArrangedSubview(wrap)
        } else {
            for (index, item) in headers.enumerated() {
                bodyStack.addArrangedSubview(makeHeaderRow(key: item.key, value: item.value))
                if index < headers.count - 1 {
                    let wrap = UIView()
                    let sep = UIView()
                    sep.backgroundColor = .separator
                    sep.translatesAutoresizingMaskIntoConstraints = false
                    wrap.addSubview(sep)
                    NSLayoutConstraint.activate([
                        sep.topAnchor.constraint(equalTo: wrap.topAnchor),
                        sep.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
                        sep.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 14),
                        sep.trailingAnchor.constraint(equalTo: wrap.trailingAnchor),
                        sep.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale),
                    ])
                    bodyStack.addArrangedSubview(wrap)
                }
            }
        }

        let root = UIStackView(arrangedSubviews: [headerBar, divider, bodyStack])
        root.axis = .vertical
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: topAnchor),
            root.bottomAnchor.constraint(equalTo: bottomAnchor),
            root.leadingAnchor.constraint(equalTo: leadingAnchor),
            root.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func makeHeaderRow(key: String, value: String) -> UIView {
        let button = UIButton(type: .system)
        button.addAction(UIAction { [weak self] _ in
            self?.onCopy("\(key): \(value)", L10n.f(.copiedItem, key))
        }, for: .touchUpInside)

        let kLabel = UILabel()
        kLabel.text = key
        kLabel.font = .monospacedSystemFont(ofSize: 12, weight: .semibold)
        kLabel.textColor = CapturePalette.adaptiveIndigo
        kLabel.numberOfLines = 0

        let vLabel = UILabel()
        vLabel.text = value
        vLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        vLabel.textColor = .label
        vLabel.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [kLabel, vLabel])
        stack.axis = .vertical
        stack.spacing = 2
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: button.topAnchor, constant: 9),
            stack.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -9),
            stack.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -14),
        ])
        return button
    }

    private func toggleExpanded() {
        isExpanded.toggle()
        let config = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        chevronView.image = UIImage(systemName: isExpanded ? "chevron.down" : "chevron.right", withConfiguration: config)
        UIView.animate(withDuration: 0.2) {
            self.divider.isHidden = !self.isExpanded
            self.bodyStack.isHidden = !self.isExpanded
            self.superview?.layoutIfNeeded()
        }
    }
}

// MARK: - Body Preview Card

private final class BodyPreviewCardView: UIView {
    private let rawBody: String
    private let prettyJSONText: String?
    private let onCopy: (String, String) -> Void
    private let onTapImage: ((UIImage) -> Void)?
    /// Set when the body is pure Base64 text / a data URI that decodes to
    /// printable text or an image; shown decoded by default with a toggle
    /// back to the original.
    private let decodedBase64: Base64BodyDecoder.Decoded?

    private var prettyMode = true
    private var wrapLines = true
    private var decodedMode: Bool

    private var prettyButton: UIButton?
    private var wrapButton: UIButton?
    private var decodedButton: UIButton?
    private var decodedNoteLabel: UILabel?
    private var decodedImageView: UIImageView?
    private let wrappedTextView = UITextView()
    private let horizontalScroll = UIScrollView()
    private let unwrappedTextView = UITextView()

    private var effectiveText: String {
        if decodedMode, let text = decodedBase64?.text {
            return text
        }
        return rawBody
    }

    private var displayedText: String {
        if prettyMode, let pretty = prettyJSONText, decodedMode || decodedBase64 == nil {
            return pretty
        }
        return effectiveText
    }

    init(
        title: String,
        rawBody: String,
        byteCount: Int64,
        onCopy: @escaping (String, String) -> Void,
        onTapImage: ((UIImage) -> Void)? = nil
    ) {
        self.rawBody = rawBody
        self.decodedBase64 = Base64BodyDecoder.decode(rawBody)
        self.decodedMode = decodedBase64 != nil
        self.prettyJSONText = Capture.prettyJSON(from: decodedBase64?.text ?? rawBody)
        self.onCopy = onCopy
        self.onTapImage = onTapImage
        super.init(frame: .zero)

        backgroundColor = .secondarySystemGroupedBackground
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
        clipsToBounds = true

        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = .secondaryLabel

        let sizeLabel = UILabel()
        sizeLabel.text = Capture.formatBytes(byteCount)
        sizeLabel.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        sizeLabel.textColor = .secondaryLabel

        let leftStack = UIStackView(arrangedSubviews: [titleLabel, sizeLabel])
        leftStack.axis = .horizontal
        leftStack.alignment = .center
        leftStack.spacing = 6

        let headerBar = UIStackView(arrangedSubviews: [leftStack, UIView()])
        headerBar.axis = .horizontal
        headerBar.alignment = .center
        headerBar.spacing = 10
        headerBar.isLayoutMarginsRelativeArrangement = true
        headerBar.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14)

        if !rawBody.isEmpty {
            if decodedBase64 != nil {
                let btn = UIButton(type: .system)
                btn.titleLabel?.font = .systemFont(ofSize: 12.5, weight: .medium)
                btn.addAction(UIAction { [weak self] _ in
                    guard let self else { return }
                    self.decodedMode.toggle()
                    Haptics.selection()
                    self.refreshCodeDisplay()
                }, for: .touchUpInside)
                decodedButton = btn
                headerBar.addArrangedSubview(btn)
            }

            if prettyJSONText != nil {
                let btn = UIButton(type: .system)
                btn.titleLabel?.font = .systemFont(ofSize: 12.5, weight: .medium)
                btn.addAction(UIAction { [weak self] _ in
                    guard let self else { return }
                    self.prettyMode.toggle()
                    Haptics.selection()
                    self.refreshCodeDisplay()
                }, for: .touchUpInside)
                prettyButton = btn
                headerBar.addArrangedSubview(btn)
            }

            let wrapBtn = UIButton(type: .system)
            wrapBtn.titleLabel?.font = .systemFont(ofSize: 12.5, weight: .medium)
            wrapBtn.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.wrapLines.toggle()
                Haptics.selection()
                self.refreshCodeDisplay()
            }, for: .touchUpInside)
            wrapButton = wrapBtn
            headerBar.addArrangedSubview(wrapBtn)

            let copyBtn = UIButton(type: .system)
            copyBtn.setTitle(L10n.t(.copy), for: .normal)
            copyBtn.titleLabel?.font = .systemFont(ofSize: 12.5, weight: .medium)
            copyBtn.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                if let payload = Capture.base64Payload(from: self.rawBody) {
                    self.onCopy(payload, L10n.t(.copiedBase64))
                } else {
                    self.onCopy(self.displayedText, L10n.t(.copiedBody))
                }
            }, for: .touchUpInside)
            headerBar.addArrangedSubview(copyBtn)
        }

        let divider = UIView()
        divider.backgroundColor = .separator
        divider.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale).isActive = true

        let contentStack = UIStackView()
        contentStack.axis = .vertical
        contentStack.spacing = 8

        if rawBody.isEmpty {
            let empty = UILabel()
            empty.text = byteCount > 0 ? L10n.t(.bodyNotCaptured) : L10n.t(.emptyBody)
            empty.font = .preferredFont(forTextStyle: .subheadline)
            empty.textColor = .tertiaryLabel
            empty.textAlignment = .center
            empty.translatesAutoresizingMaskIntoConstraints = false
            let wrap = UIView()
            wrap.addSubview(empty)
            NSLayoutConstraint.activate([
                empty.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 22),
                empty.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -22),
                empty.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 14),
                empty.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -14),
            ])
            contentStack.addArrangedSubview(wrap)
        } else {
            contentStack.isLayoutMarginsRelativeArrangement = true
            contentStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)

            if Capture.isBinaryPreview(rawBody) {
                let binLabel = UILabel()
                binLabel.text = L10n.t(.binaryPayload)
                binLabel.font = .preferredFont(forTextStyle: .caption1)
                binLabel.textColor = .secondaryLabel
                contentStack.addArrangedSubview(binLabel)
            }

            if decodedBase64 != nil {
                let note = UILabel()
                note.text = L10n.t(.base64Decoded)
                note.font = .preferredFont(forTextStyle: .caption1)
                note.textColor = .secondaryLabel
                decodedNoteLabel = note
                contentStack.addArrangedSubview(note)
            }

            if let decodedBase64, decodedBase64.text == nil,
               let image = UIImage(data: decodedBase64.data) {
                let imageView = UIImageView(image: image)
                imageView.contentMode = .scaleAspectFit
                imageView.backgroundColor = .tertiarySystemGroupedBackground
                imageView.layer.cornerRadius = 8
                imageView.layer.cornerCurve = .continuous
                imageView.clipsToBounds = true
                imageView.isUserInteractionEnabled = true
                let aspect = image.size.height > 0 ? image.size.width / image.size.height : 1
                let height = min(320, max(120, 320 / max(aspect, 0.2)))
                imageView.heightAnchor.constraint(equalToConstant: height).isActive = true
                imageView.addGestureRecognizer(
                    UITapGestureRecognizer(target: self, action: #selector(decodedImageTapped))
                )
                decodedImageView = imageView
                contentStack.addArrangedSubview(imageView)
            }

            configureCodeTextView(wrappedTextView)
            wrappedTextView.backgroundColor = .tertiarySystemGroupedBackground
            wrappedTextView.layer.cornerRadius = 8
            wrappedTextView.layer.cornerCurve = .continuous
            wrappedTextView.textContainerInset = UIEdgeInsets(top: 12, left: 10, bottom: 12, right: 10)

            horizontalScroll.backgroundColor = .tertiarySystemGroupedBackground
            horizontalScroll.layer.cornerRadius = 8
            horizontalScroll.layer.cornerCurve = .continuous
            horizontalScroll.showsHorizontalScrollIndicator = true
            horizontalScroll.showsVerticalScrollIndicator = false

            configureCodeTextView(unwrappedTextView)
            unwrappedTextView.backgroundColor = .clear
            unwrappedTextView.textContainerInset = UIEdgeInsets(top: 12, left: 10, bottom: 12, right: 10)
            unwrappedTextView.textContainer.lineBreakMode = .byClipping
            unwrappedTextView.textContainer.widthTracksTextView = false
            unwrappedTextView.textContainer.size = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            unwrappedTextView.translatesAutoresizingMaskIntoConstraints = false
            horizontalScroll.addSubview(unwrappedTextView)
            NSLayoutConstraint.activate([
                unwrappedTextView.topAnchor.constraint(equalTo: horizontalScroll.contentLayoutGuide.topAnchor),
                unwrappedTextView.bottomAnchor.constraint(equalTo: horizontalScroll.contentLayoutGuide.bottomAnchor),
                unwrappedTextView.leadingAnchor.constraint(equalTo: horizontalScroll.contentLayoutGuide.leadingAnchor),
                unwrappedTextView.trailingAnchor.constraint(equalTo: horizontalScroll.contentLayoutGuide.trailingAnchor),
                unwrappedTextView.heightAnchor.constraint(equalTo: horizontalScroll.frameLayoutGuide.heightAnchor),
            ])

            contentStack.addArrangedSubview(wrappedTextView)
            contentStack.addArrangedSubview(horizontalScroll)
            refreshCodeDisplay()

            if Capture.base64Payload(from: rawBody) != nil {
                for tv in [wrappedTextView, unwrappedTextView] {
                    let tap = UITapGestureRecognizer(target: self, action: #selector(copyBase64Payload))
                    tap.cancelsTouchesInView = false
                    tv.addGestureRecognizer(tap)
                }
            }
        }

        let root = UIStackView(arrangedSubviews: [headerBar, divider, contentStack])
        root.axis = .vertical
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: topAnchor),
            root.bottomAnchor.constraint(equalTo: bottomAnchor),
            root.leadingAnchor.constraint(equalTo: leadingAnchor),
            root.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func decodedImageTapped() {
        if let image = decodedImageView?.image {
            onTapImage?(image)
        }
    }

    @objc private func copyBase64Payload() {
        guard let payload = Capture.base64Payload(from: rawBody) else { return }
        onCopy(payload, L10n.t(.copiedBase64))
    }

    private func configureCodeTextView(_ tv: UITextView) {
        tv.isEditable = false
        tv.isSelectable = true
        tv.isScrollEnabled = false
        tv.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        tv.textColor = .label
    }

    private func refreshCodeDisplay() {
        prettyButton?.setTitle(prettyMode ? L10n.t(.pretty) : L10n.t(.raw), for: .normal)
        wrapButton?.setTitle(wrapLines ? L10n.t(.wrap) : L10n.t(.noWrap), for: .normal)
        decodedButton?.setTitle(decodedMode ? L10n.t(.showOriginal) : L10n.t(.showDecoded), for: .normal)
        decodedNoteLabel?.isHidden = !decodedMode

        let showDecodedImage = decodedMode && decodedImageView != nil
        decodedImageView?.isHidden = !showDecodedImage
        wrapButton?.isHidden = showDecodedImage
        prettyButton?.isHidden = showDecodedImage

        let attributed: NSAttributedString
        if prettyMode, let pretty = prettyJSONText, decodedMode || decodedBase64 == nil {
            attributed = JSONSyntaxHighlighter.highlight(pretty, fontSize: 12)
        } else {
            attributed = NSAttributedString(
                string: displayedText,
                attributes: [
                    .font: UIFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                    .foregroundColor: UIColor.label,
                ]
            )
        }

        wrappedTextView.attributedText = attributed
        unwrappedTextView.attributedText = attributed
        wrappedTextView.isHidden = showDecodedImage || !wrapLines
        horizontalScroll.isHidden = showDecodedImage || wrapLines
    }
}
