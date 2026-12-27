import AVKit
import UIKit

/// Detects bodies that are pure Base64 text (or a data: URI) so the detail
/// screen can show the decoded content. Detection is strict to avoid
/// misjudging ordinary text: the payload must be canonical Base64 and the
/// decoded bytes must be printable text or a known media signature.
enum Base64BodyDecoder {
    struct Decoded {
        let data: Data
        let mimeType: String?
        /// Printable UTF-8 text, when the decoded bytes are text.
        let text: String?
        var isImage: Bool { UIImage(data: data) != nil }
    }

    static func decode(_ rawBody: String) -> Decoded? {
        let trimmed = rawBody.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !Capture.isBinaryPreview(trimmed) else { return nil }

        if trimmed.lowercased().hasPrefix("data:") {
            return decodeDataURI(trimmed)
        }
        // A body preview may carry the truncation marker; that is not
        // decodable as a whole.
        guard !trimmed.hasSuffix("...[truncated]") else { return nil }
        guard let data = strictBase64Data(trimmed) else { return nil }
        return makeDecoded(data: data, mimeType: nil)
    }

    private static func decodeDataURI(_ uri: String) -> Decoded? {
        guard let comma = uri.firstIndex(of: ",") else { return nil }
        let meta = String(uri[uri.index(uri.startIndex, offsetBy: 5)..<comma])
        let payload = String(uri[uri.index(after: comma)...])
        let parts = meta.split(separator: ";").map { $0.lowercased() }
        let mime = parts.first.flatMap { $0.isEmpty ? nil : $0 }
        if parts.contains("base64") {
            guard let data = strictBase64Data(payload) else { return nil }
            return makeDecoded(data: data, mimeType: mime)
        }
        let text = payload.removingPercentEncoding ?? payload
        return Decoded(data: Data(text.utf8), mimeType: mime, text: text)
    }

    /// Canonical Base64 only: valid charset, length multiple of 4, padding
    /// only at the end, and re-encoding reproduces the input exactly.
    static func strictBase64Data(_ raw: String) -> Data? {
        let compact = raw.filter { !$0.isWhitespace }
        guard compact.count >= 16, compact.count % 4 == 0 else { return nil }
        let padding = compact.reversed().prefix { $0 == "=" }.count
        guard padding <= 2 else { return nil }
        let core = compact.dropLast(padding)
        let allowed = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/-_"
        )
        guard core.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }

        let standard = compact
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        guard let data = Data(base64Encoded: standard) else { return nil }
        // Canonical check rejects tokens that merely look Base64-ish.
        let reencoded = data.base64EncodedString()
        let normalized = standard
        guard reencoded == normalized
            || reencoded == normalized.replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
        else { return nil }
        return data
    }

    private static func makeDecoded(data: Data, mimeType: String?) -> Decoded? {
        if let text = printableText(data) {
            return Decoded(data: data, mimeType: mimeType, text: text)
        }
        if Capture.sniffMediaKind(data) != nil || UIImage(data: data) != nil {
            return Decoded(data: data, mimeType: mimeType, text: nil)
        }
        if let mimeType, mimeType.hasPrefix("image/")
            || mimeType.hasPrefix("video/") || mimeType.hasPrefix("audio/") {
            return Decoded(data: data, mimeType: mimeType, text: nil)
        }
        return nil
    }

    static func printableText(_ data: Data) -> String? {
        guard let text = String(data: data, encoding: .utf8), !text.isEmpty else {
            return nil
        }
        for scalar in text.unicodeScalars {
            if scalar == "\n" || scalar == "\r" || scalar == "\t" {
                continue
            }
            if CharacterSet.controlCharacters.contains(scalar) {
                return nil
            }
        }
        return text
    }
}

/// Full-screen, centered image viewer with pinch zoom. The image fills the
/// screen on a black background with no bars covering it; tap or the close
/// button dismisses.
@MainActor
final class FullScreenImageViewController: UIViewController, UIScrollViewDelegate {
    private let image: UIImage
    private let scrollView = UIScrollView()
    private let imageView = UIImageView()

    init(image: UIImage) {
        self.image = image
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.delegate = self
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 4
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        view.addSubview(scrollView)

        imageView.image = image
        imageView.contentMode = .scaleAspectFit
        imageView.frame = scrollView.bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.addSubview(imageView)
        scrollView.contentSize = scrollView.bounds.size

        let tap = UITapGestureRecognizer(target: self, action: #selector(dismissSelf))
        view.addGestureRecognizer(tap)

        let close = UIButton(type: .system)
        close.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        close.tintColor = .white
        close.translatesAutoresizingMaskIntoConstraints = false
        close.addAction(UIAction { [weak self] _ in self?.dismissSelf() }, for: .touchUpInside)
        view.addSubview(close)
        NSLayoutConstraint.activate([
            close.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            close.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            close.widthAnchor.constraint(equalToConstant: 36),
            close.heightAnchor.constraint(equalToConstant: 36),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if scrollView.zoomScale == 1 {
            imageView.frame = scrollView.bounds
            scrollView.contentSize = scrollView.bounds.size
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView
    }

    @objc private func dismissSelf() {
        dismiss(animated: true)
    }
}

/// Plays stored video/audio bytes through AVPlayer from a temporary file.
@MainActor
enum MediaPlayerPresenter {
    static func play(data: Data, fileName: String, from viewController: UIViewController) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        do {
            try data.write(to: url, options: [.atomic])
        } catch {
            return
        }
        let player = AVPlayer(url: url)
        let playerVC = AVPlayerViewController()
        playerVC.player = player
        viewController.present(playerVC, animated: true) {
            player.play()
        }
    }
}

/// Saving the raw response body through the share sheet, with graceful
/// degradation for records that have no (or only partial) stored bytes.
@MainActor
enum ResponseBodySaver {
    static func save(
        capture: Capture,
        from viewController: UIViewController,
        sourceView: UIView? = nil,
        barButtonItem: UIBarButtonItem? = nil
    ) {
        if let data = capture.respBodyData {
            if capture.respBodyTruncated == true {
                confirm(
                    message: L10n.t(.truncatedBodyNote),
                    from: viewController,
                    sourceView: sourceView,
                    barButtonItem: barButtonItem
                ) {
                    CaptureExporter.share(
                        data: data,
                        fileName: capture.suggestedBodyFileName,
                        from: viewController,
                        sourceView: sourceView,
                        barButtonItem: barButtonItem
                    )
                }
            } else {
                CaptureExporter.share(
                    data: data,
                    fileName: capture.suggestedBodyFileName,
                    from: viewController,
                    sourceView: sourceView,
                    barButtonItem: barButtonItem
                )
            }
            return
        }

        // Older records: only the Base64 preview prefix may exist.
        if let payload = Capture.base64Payload(from: capture.respPreview),
           let data = Data(base64Encoded: payload) {
            confirm(
                message: L10n.t(.partialBodyNote),
                from: viewController,
                sourceView: sourceView,
                barButtonItem: barButtonItem
            ) {
                CaptureExporter.share(
                    data: data,
                    fileName: capture.suggestedBodyFileName,
                    from: viewController,
                    sourceView: sourceView,
                    barButtonItem: barButtonItem
                )
            }
            return
        }

        let alert = UIAlertController(
            title: L10n.t(.saveFile),
            message: L10n.t(.bodyBytesUnavailable),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: L10n.t(.done), style: .default))
        viewController.present(alert, animated: true)
    }

    private static func confirm(
        message: String,
        from viewController: UIViewController,
        sourceView: UIView?,
        barButtonItem: UIBarButtonItem?,
        action: @escaping () -> Void
    ) {
        let alert = UIAlertController(
            title: L10n.t(.saveFile),
            message: message,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: L10n.t(.cancel), style: .cancel))
        alert.addAction(UIAlertAction(title: L10n.t(.saveFile), style: .default) { _ in
            action()
        })
        viewController.present(alert, animated: true)
    }
}

/// Card shown in the response tab when raw media/binary bytes are stored:
/// inline image (tap for full screen), play button for video/audio, and a
/// save-file button.
@MainActor
final class MediaPreviewCardView: UIView {
    init(
        capture: Capture,
        onTapImage: @escaping (UIImage) -> Void,
        onPlay: @escaping () -> Void,
        onSave: @escaping (UIView) -> Void
    ) {
        super.init(frame: .zero)
        backgroundColor = .secondarySystemGroupedBackground
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
        clipsToBounds = true

        let titleLabel = UILabel()
        titleLabel.text = L10n.t(.mediaPreview)
        titleLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = .secondaryLabel

        let sizeLabel = UILabel()
        if let data = capture.respBodyData {
            sizeLabel.text = Capture.formatBytes(Int64(data.count))
        }
        sizeLabel.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        sizeLabel.textColor = .secondaryLabel

        let headerBar = UIStackView(arrangedSubviews: [titleLabel, sizeLabel, UIView()])
        headerBar.axis = .horizontal
        headerBar.alignment = .center
        headerBar.spacing = 6
        headerBar.isLayoutMarginsRelativeArrangement = true
        headerBar.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14)

        let divider = UIView()
        divider.backgroundColor = .separator
        divider.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale).isActive = true

        let contentStack = UIStackView()
        contentStack.axis = .vertical
        contentStack.spacing = 10
        contentStack.isLayoutMarginsRelativeArrangement = true
        contentStack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)

        if capture.mediaKind == .image,
           let data = capture.respBodyData,
           let image = UIImage(data: data) {
            let imageView = UIImageView(image: image)
            imageView.contentMode = .scaleAspectFit
            imageView.backgroundColor = .tertiarySystemGroupedBackground
            imageView.layer.cornerRadius = 8
            imageView.layer.cornerCurve = .continuous
            imageView.clipsToBounds = true
            imageView.isUserInteractionEnabled = true
            let aspect = image.size.height > 0 ? image.size.width / image.size.height : 1
            // Cap the inline height; the full image is one tap away.
            let height = min(320, max(120, 320 / max(aspect, 0.2)))
            imageView.heightAnchor.constraint(equalToConstant: height).isActive = true
            imageView.addGestureRecognizer(
                UITapGestureRecognizer(target: self, action: #selector(imageTapped))
            )
            self.tapImageHandler = { onTapImage(image) }
            contentStack.addArrangedSubview(imageView)
        }

        let buttonRow = UIStackView()
        buttonRow.axis = .horizontal
        buttonRow.spacing = 10
        buttonRow.distribution = .fillEqually

        if capture.mediaKind == .video || capture.mediaKind == .audio {
            let playButton = UIButton(type: .system)
            var config = UIButton.Configuration.filled()
            config.title = L10n.t(capture.mediaKind == .video ? .playVideo : .playAudio)
            config.image = UIImage(systemName: "play.fill")
            config.imagePadding = 6
            config.cornerStyle = .medium
            playButton.configuration = config
            playButton.addAction(UIAction { _ in onPlay() }, for: .touchUpInside)
            buttonRow.addArrangedSubview(playButton)
        }

        let saveButton = UIButton(type: .system)
        var saveConfig = UIButton.Configuration.tinted()
        saveConfig.title = L10n.t(.saveFile)
        saveConfig.image = UIImage(systemName: "square.and.arrow.down")
        saveConfig.imagePadding = 6
        saveConfig.cornerStyle = .medium
        saveButton.configuration = saveConfig
        saveButton.addAction(UIAction { [weak saveButton] _ in
            if let saveButton { onSave(saveButton) }
        }, for: .touchUpInside)
        buttonRow.addArrangedSubview(saveButton)
        contentStack.addArrangedSubview(buttonRow)

        if capture.respBodyTruncated == true {
            let note = UILabel()
            note.text = L10n.t(.truncatedBodyNote)
            note.font = .preferredFont(forTextStyle: .caption1)
            note.textColor = .systemOrange
            note.numberOfLines = 0
            contentStack.addArrangedSubview(note)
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

    private var tapImageHandler: (() -> Void)?

    @objc private func imageTapped() {
        tapImageHandler?()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
