import UIKit

/// Edit & replay: modify method / URL / headers / body of a captured
/// request and send it again, showing the response inline. The replayed
/// request goes through the system proxy like any other, so while capture
/// is on it also appears as a new record — which is intentional.
@MainActor
final class ReplayViewController: UIViewController {
    private let capture: Capture
    private let methodField = UITextField()
    private let urlView = UITextView()
    private let headersView = UITextView()
    private let bodyView = UITextView()
    private let resultLabel = UILabel()
    private let resultView = UITextView()
    private let resultImageView = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var sendItem: UIBarButtonItem?
    private var task: URLSessionDataTask?
    private var languageObserver: NSObjectProtocol?
    private lazy var toast = ToastPresenter(hostView: view)

    private static let quickMethods = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]

    init(capture: Capture) {
        self.capture = capture
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        navigationItem.largeTitleDisplayMode = .never

        let send = UIBarButtonItem(
            title: L10n.t(.sendRequest),
            style: .done,
            target: self,
            action: #selector(sendTapped)
        )
        sendItem = send
        navigationItem.rightBarButtonItem = send

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        scroll.keyboardDismissMode = .interactive
        view.addSubview(scroll)

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -28),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -16),
        ])

        // Method: quick-pick chips plus a free-text field for custom verbs.
        methodField.text = capture.method.uppercased()
        methodField.font = .monospacedSystemFont(ofSize: 15, weight: .semibold)
        methodField.autocapitalizationType = .allCharacters
        methodField.autocorrectionType = .no
        methodField.placeholder = L10n.t(.customMethod)
        methodField.borderStyle = .roundedRect
        methodField.backgroundColor = .secondarySystemGroupedBackground

        let chips = UIStackView()
        chips.axis = .horizontal
        chips.spacing = 6
        chips.distribution = .fillEqually
        for method in Self.quickMethods {
            let chip = UIButton(type: .system)
            chip.setTitle(method, for: .normal)
            chip.titleLabel?.font = .monospacedSystemFont(ofSize: 11, weight: .semibold)
            chip.backgroundColor = .secondarySystemGroupedBackground
            chip.layer.cornerRadius = 8
            chip.layer.cornerCurve = .continuous
            chip.contentEdgeInsets = UIEdgeInsets(top: 7, left: 2, bottom: 7, right: 2)
            chip.addAction(UIAction { [weak self] _ in
                self?.methodField.text = method
                Haptics.selection()
            }, for: .touchUpInside)
            chips.addArrangedSubview(chip)
        }
        stack.addArrangedSubview(section(title: L10n.t(.method), content: methodField))
        stack.addArrangedSubview(chips)

        configureEditor(urlView, height: 64)
        urlView.text = capture.fullURL
        stack.addArrangedSubview(section(title: L10n.t(.urlLabel), content: urlView))

        configureEditor(headersView, height: 150)
        headersView.text = capture.sortedReqHeaders
            .filter { !["host", "content-length", "connection", "proxy-connection"]
                .contains($0.key.lowercased()) }
            .map { "\($0.key): \($0.value)" }
            .joined(separator: "\n")
        stack.addArrangedSubview(section(
            title: "\(L10n.t(.requestHeaders)) · \(L10n.t(.headersEditHint))",
            content: headersView
        ))

        configureEditor(bodyView, height: 150)
        if !Capture.isBinaryPreview(capture.reqPreview) {
            bodyView.text = capture.reqPreview
        }
        stack.addArrangedSubview(section(
            title: "\(L10n.t(.detailRequestBody)) · \(L10n.t(.bodyEditHint))",
            content: bodyView
        ))

        let sendButton = UIButton(type: .system)
        var sendConfig = UIButton.Configuration.filled()
        sendConfig.title = L10n.t(.sendRequest)
        sendConfig.image = UIImage(systemName: "paperplane.fill")
        sendConfig.imagePadding = 8
        sendConfig.cornerStyle = .large
        sendConfig.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        sendButton.configuration = sendConfig
        sendButton.addAction(UIAction { [weak self] _ in self?.sendTapped() }, for: .touchUpInside)
        stack.addArrangedSubview(sendButton)

        spinner.hidesWhenStopped = true
        resultLabel.font = .preferredFont(forTextStyle: .subheadline)
        resultLabel.numberOfLines = 0
        let resultHeader = UIStackView(arrangedSubviews: [spinner, resultLabel])
        resultHeader.axis = .horizontal
        resultHeader.alignment = .center
        resultHeader.spacing = 8
        resultHeader.isHidden = true
        resultHeader.tag = 100
        stack.addArrangedSubview(resultHeader)

        resultImageView.contentMode = .scaleAspectFit
        resultImageView.backgroundColor = .secondarySystemGroupedBackground
        resultImageView.layer.cornerRadius = 10
        resultImageView.layer.cornerCurve = .continuous
        resultImageView.clipsToBounds = true
        resultImageView.isHidden = true
        resultImageView.heightAnchor.constraint(equalToConstant: 240).isActive = true
        stack.addArrangedSubview(resultImageView)

        configureEditor(resultView, height: 320)
        resultView.isEditable = false
        resultView.isHidden = true
        stack.addArrangedSubview(resultView)

        applyLanguage()
        languageObserver = NotificationCenter.default.addObserver(
            forName: .appLanguageDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.applyLanguage() }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isMovingFromParent || isBeingDismissed {
            task?.cancel()
            task = nil
        }
    }

    deinit {
        task?.cancel()
        if let languageObserver {
            NotificationCenter.default.removeObserver(languageObserver)
        }
    }

    private func applyLanguage() {
        title = L10n.t(.editAndReplay)
        sendItem?.title = L10n.t(.sendRequest)
    }

    private func section(title: String, content: UIView) -> UIView {
        let label = UILabel()
        label.text = title
        label.font = .systemFont(ofSize: 12.5, weight: .semibold)
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        let stack = UIStackView(arrangedSubviews: [label, content])
        stack.axis = .vertical
        stack.spacing = 6
        return stack
    }

    private func configureEditor(_ textView: UITextView, height: CGFloat) {
        textView.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        textView.backgroundColor = .secondarySystemGroupedBackground
        textView.layer.cornerRadius = 10
        textView.layer.cornerCurve = .continuous
        textView.textContainerInset = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        textView.autocapitalizationType = .none
        textView.autocorrectionType = .no
        textView.heightAnchor.constraint(equalToConstant: height).isActive = true
    }

    @objc private func sendTapped() {
        view.endEditing(true)
        let method = (methodField.text ?? "GET")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        let urlText = urlView.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !method.isEmpty, let url = URL(string: urlText),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            showResult(status: nil, text: "\(L10n.t(.replayFailed)): invalid URL")
            return
        }

        // NSMutableURLRequest, not the Swift URLRequest value type: its
        // httpMethod setter symbol is absent on iOS 15.
        let request = NSMutableURLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        for line in headersView.text.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces)
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty,
                  !["host", "content-length", "connection"].contains(key.lowercased())
            else { continue }
            request.addValue(value, forHTTPHeaderField: key)
        }
        let bodyText = bodyView.text ?? ""
        if !bodyText.isEmpty {
            request.httpBody = Data(bodyText.utf8)
        }

        task?.cancel()
        setSending(true)
        let started = Date()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        let session = URLSession(configuration: config)
        let dataTask = session.dataTask(with: request as URLRequest) { [weak self] data, response, error in
            let elapsedMs = Int(Date().timeIntervalSince(started) * 1000)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.setSending(false)
                if let error {
                    let nsError = error as NSError
                    if nsError.code == NSURLErrorCancelled {
                        return
                    }
                    self.showResult(
                        status: nil,
                        text: "\(L10n.t(.replayFailed)) · \(elapsedMs) ms\n\(error.localizedDescription)"
                    )
                    return
                }
                let http = response as? HTTPURLResponse
                var lines: [String] = []
                if let http {
                    lines.append("HTTP \(http.statusCode) \(HTTPURLResponse.localizedString(forStatusCode: http.statusCode)) · \(elapsedMs) ms")
                    let headerLines = http.allHeaderFields
                        .map { "\($0.key): \($0.value)" }
                        .sorted()
                    lines.append(contentsOf: headerLines)
                }
                lines.append("")
                let bodyData = data ?? Data()
                if let image = UIImage(data: bodyData) {
                    self.resultImageView.image = image
                    self.resultImageView.isHidden = false
                    lines.append("[image \(Capture.formatBytes(Int64(bodyData.count)))]")
                } else {
                    self.resultImageView.isHidden = true
                    lines.append(Self.decodeBodyText(bodyData, contentType: http?.value(forHTTPHeaderField: "Content-Type")))
                }
                self.showResult(status: http?.statusCode, text: lines.joined(separator: "\n"))
                Haptics.success()
            }
        }
        task = dataTask
        dataTask.resume()
    }

    private func setSending(_ sending: Bool) {
        sendItem?.isEnabled = !sending
        if sending {
            spinner.startAnimating()
            resultLabel.text = L10n.t(.sending)
            resultLabel.textColor = .secondaryLabel
            view.viewWithTag(100)?.isHidden = false
        } else {
            spinner.stopAnimating()
        }
    }

    private func showResult(status: Int?, text: String) {
        view.viewWithTag(100)?.isHidden = false
        if let status {
            resultLabel.text = "\(L10n.t(.replayResponse)): \(status)"
            resultLabel.textColor = CapturePalette.statusColor(status: status, hasError: status >= 400)
        } else {
            resultLabel.text = L10n.t(.replayFailed)
            resultLabel.textColor = .systemRed
        }
        resultView.text = text
        resultView.isHidden = false
    }

    /// Simplified charset decoding for replay responses: UTF-8 first, then
    /// GB18030 (covers GBK sites), then a Base64 note for binary bodies.
    static func decodeBodyText(_ data: Data, contentType: String?) -> String {
        if data.isEmpty {
            return L10n.t(.emptyBody)
        }
        if let text = String(data: data, encoding: .utf8),
           !text.unicodeScalars.contains(where: {
               CharacterSet.controlCharacters.contains($0)
                   && $0 != "\n" && $0 != "\r" && $0 != "\t"
           }) {
            return text
        }
        let gb18030 = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        if let text = String(data: data, encoding: gb18030),
           text.contains(where: { $0.unicodeScalars.first.map {
               (0x4E00...0x9FFF).contains(Int($0.value))
           } ?? false }) {
            return text
        }
        let preview = data.prefix(4096).base64EncodedString()
        return "[binary \(data.count) bytes] base64:\(preview)"
    }
}
