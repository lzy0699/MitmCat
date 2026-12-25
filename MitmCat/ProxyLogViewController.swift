import Combine
import UIKit

@MainActor
final class ProxyLogViewController: UIViewController {
    private let store: CaptureStore
    private let textView = UITextView()
    private let emptyStack = UIStackView()
    private let emptyTitleLabel = UILabel()
    private let emptyMessageLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private lazy var toast = ToastPresenter(hostView: view)
    private var cancellables: Set<AnyCancellable> = []
    private var languageObserver: NSObjectProtocol?
    private var doneItem: UIBarButtonItem?

    init(store: CaptureStore) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground

        let done = UIBarButtonItem(
            title: L10n.t(.done),
            style: .done,
            target: self,
            action: #selector(dismissSelf)
        )
        doneItem = done
        navigationItem.leftBarButtonItem = done

        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        textView.textColor = .label
        textView.backgroundColor = .secondarySystemGroupedBackground
        textView.textContainerInset = UIEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)

        emptyTitleLabel.font = .preferredFont(forTextStyle: .headline)
        emptyTitleLabel.textColor = .label
        emptyTitleLabel.textAlignment = .center

        emptyMessageLabel.font = .preferredFont(forTextStyle: .subheadline)
        emptyMessageLabel.textColor = .secondaryLabel
        emptyMessageLabel.textAlignment = .center
        emptyMessageLabel.numberOfLines = 0

        emptyStack.axis = .vertical
        emptyStack.spacing = 8
        emptyStack.alignment = .center
        emptyStack.translatesAutoresizingMaskIntoConstraints = false
        emptyStack.addArrangedSubview(emptyTitleLabel)
        emptyStack.addArrangedSubview(emptyMessageLabel)

        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(textView)
        view.addSubview(emptyStack)
        view.addSubview(spinner)

        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            textView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            emptyStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyStack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyStack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            emptyStack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),

            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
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

        refreshUI(scrollToBottom: false)
        Task { @MainActor in
            await store.fetchProxyLog()
            self.refreshUI(scrollToBottom: true)
        }
    }

    deinit {
        if let languageObserver {
            NotificationCenter.default.removeObserver(languageObserver)
        }
    }

    private func refreshUI(scrollToBottom: Bool = false) {
        title = L10n.t(.logs)
        doneItem?.title = L10n.t(.done)
        let combined = store.combinedLogText
        let trimmed = combined.trimmingCharacters(in: .whitespacesAndNewlines)

        var items: [UIBarButtonItem] = []
        if !trimmed.isEmpty {
            let clearItem = UIBarButtonItem(title: L10n.t(.clear), style: .plain, target: self, action: #selector(clearLogs))
            clearItem.tintColor = .systemRed
            let copyItem = UIBarButtonItem(title: L10n.t(.copy), style: .plain, target: self, action: #selector(copyLogs))
            items.append(clearItem)
            items.append(copyItem)
        }
        if store.isEffectivelyConnected {
            let refreshItem = UIBarButtonItem(title: L10n.t(.refresh), style: .plain, target: self, action: #selector(refreshLogs))
            items.append(refreshItem)
        }
        navigationItem.rightBarButtonItems = items

        if store.isLoadingLog && trimmed.isEmpty {
            spinner.startAnimating()
            textView.isHidden = true
            emptyStack.isHidden = true
        } else if trimmed.isEmpty {
            spinner.stopAnimating()
            textView.isHidden = true
            emptyStack.isHidden = false
            emptyTitleLabel.text = L10n.t(.noLogsYet)
            emptyMessageLabel.text = L10n.t(.noLogsMessage)
        } else {
            spinner.stopAnimating()
            textView.isHidden = false
            emptyStack.isHidden = true
            if textView.text != combined {
                textView.text = combined
            }
            if scrollToBottom {
                DispatchQueue.main.async { [weak self] in
                    guard let self, !self.textView.text.isEmpty else { return }
                    let end = NSRange(location: max(0, self.textView.text.utf16.count - 1), length: 1)
                    self.textView.scrollRangeToVisible(end)
                }
            }
        }
    }

    @objc private func dismissSelf() {
        dismiss(animated: true)
    }

    @objc private func refreshLogs() {
        Task { @MainActor in
            await store.fetchProxyLog()
            self.refreshUI(scrollToBottom: true)
        }
    }

    @objc private func copyLogs() {
        toast.copy(store.combinedLogText, label: L10n.t(.copiedLogs))
    }

    @objc private func clearLogs() {
        Task { @MainActor in
            await store.clearProxyLog()
        }
    }
}
