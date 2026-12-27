import UIKit

/// Builds HAR 1.2 files from captured requests and presents the system
/// share sheet. Bodies come from the stored previews: plain text as-is,
/// "[binary N bytes] base64:..." previews as base64 with encoding marked.
@MainActor
enum HARExporter {
    /// - Parameters:
    ///   - captures: entries to include (any order; written chronologically).
    ///   - suggestedName: base file name without extension (session/group
    ///     name, or host + time for a single request).
    ///   - sourceView/barButtonItem: popover anchor, required on iPad.
    static func export(
        captures: [Capture],
        suggestedName: String,
        from viewController: UIViewController,
        sourceView: UIView? = nil,
        barButtonItem: UIBarButtonItem? = nil
    ) {
        guard let data = harData(for: captures) else { return }
        let fileName = sanitizedFileName(suggestedName) + ".har"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        do {
            try data.write(to: url, options: [.atomic])
        } catch {
            return
        }

        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            if let barButtonItem {
                popover.barButtonItem = barButtonItem
            } else if let sourceView {
                popover.sourceView = sourceView
                popover.sourceRect = sourceView.bounds
            } else {
                popover.sourceView = viewController.view
                popover.sourceRect = CGRect(
                    x: viewController.view.bounds.midX,
                    y: viewController.view.bounds.midY,
                    width: 1,
                    height: 1
                )
            }
            popover.permittedArrowDirections = [.any]
        }
        viewController.present(activity, animated: true)
    }

    nonisolated static func singleCaptureName(_ capture: Capture) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = capture.parsedDate.map { formatter.string(from: $0) } ?? formatter.string(from: Date())
        return "\(capture.host)_\(stamp)"
    }

    nonisolated static func sanitizedFileName(_ raw: String) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|")
            .union(.controlCharacters)
            .union(.newlines)
        var name = raw.components(separatedBy: illegal).joined(separator: "-")
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        if name.count > 80 {
            name = String(name.prefix(80)).trimmingCharacters(in: .whitespaces)
        }
        return name.isEmpty ? "MitmCat" : name
    }

    // MARK: - HAR construction

    nonisolated static func harData(for captures: [Capture]) -> Data? {
        let entries = captures
            .sorted { ($0.parsedDate ?? .distantPast) < ($1.parsedDate ?? .distantPast) }
            .map(entry(for:))
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let log: [String: Any] = [
            "version": "1.2",
            "creator": ["name": "MitmCat", "version": version],
            "entries": entries,
        ]
        return try? JSONSerialization.data(
            withJSONObject: ["log": log],
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
    }

    nonisolated private static func entry(for capture: Capture) -> [String: Any] {
        var entry: [String: Any] = [
            "startedDateTime": startedDateTime(for: capture),
            "time": max(0, capture.durationMs),
            "request": requestObject(for: capture),
            "response": responseObject(for: capture),
            "cache": [String: Any](),
            "timings": [
                "blocked": -1,
                "dns": -1,
                "connect": -1,
                "send": 0,
                "wait": max(0, capture.durationMs),
                "receive": 0,
                "ssl": -1,
            ],
        ]
        if let error = capture.error, !error.isEmpty {
            entry["_error"] = error
        }
        return entry
    }

    nonisolated private static func requestObject(for capture: Capture) -> [String: Any] {
        var request: [String: Any] = [
            "method": capture.method,
            "url": capture.fullURL,
            "httpVersion": "HTTP/1.1",
            "cookies": cookies(from: capture.reqHeaders, headerName: "cookie"),
            "headers": headerList(capture.sortedReqHeaders),
            "queryString": queryString(from: capture.path),
            "headersSize": -1,
            "bodySize": capture.reqSize,
        ]
        if !capture.reqPreview.isEmpty {
            var postData: [String: Any] = [
                "mimeType": capture.requestContentType ?? "",
                "params": formParams(for: capture),
            ]
            if let payload = Capture.base64Payload(from: capture.reqPreview) {
                postData["text"] = payload
                postData["encoding"] = "base64"
            } else {
                postData["text"] = capture.reqPreview
            }
            request["postData"] = postData
        }
        return request
    }

    nonisolated private static func responseObject(for capture: Capture) -> [String: Any] {
        var content: [String: Any] = [
            "size": capture.respSize,
            "mimeType": capture.responseContentType ?? "",
        ]
        if let body = capture.respBodyBase64, !body.isEmpty {
            // Full stored media/binary bytes beat the 4 KiB preview prefix.
            content["text"] = body
            content["encoding"] = "base64"
        } else if let payload = Capture.base64Payload(from: capture.respPreview) {
            content["text"] = payload
            content["encoding"] = "base64"
        } else if !capture.respPreview.isEmpty {
            content["text"] = capture.respPreview
        }

        let redirect = capture.sortedRespHeaders
            .first { $0.key.lowercased() == "location" }?.value ?? ""

        return [
            "status": capture.status,
            "statusText": capture.status > 0
                ? HTTPURLResponse.localizedString(forStatusCode: capture.status)
                : "",
            "httpVersion": "HTTP/1.1",
            "cookies": cookies(from: capture.respHeaders, headerName: "set-cookie"),
            "headers": headerList(capture.sortedRespHeaders),
            "content": content,
            "redirectURL": redirect,
            "headersSize": -1,
            "bodySize": capture.respSize,
        ]
    }

    nonisolated private static func headerList(_ headers: [(key: String, value: String)]) -> [[String: String]] {
        headers.map { ["name": $0.key, "value": $0.value] }
    }

    nonisolated private static func queryString(from path: String) -> [[String: String]] {
        guard let questionMark = path.firstIndex(of: "?") else { return [] }
        let query = path[path.index(after: questionMark)...]
        guard !query.isEmpty else { return [] }
        return query.split(separator: "&", omittingEmptySubsequences: true).map { pair in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = parts.first.map(String.init) ?? ""
            let value = parts.count > 1 ? String(parts[1]) : ""
            return [
                "name": name.removingPercentEncoding ?? name,
                "value": value.removingPercentEncoding ?? value,
            ]
        }
    }

    nonisolated private static func formParams(for capture: Capture) -> [[String: String]] {
        guard let mime = capture.requestContentType?.lowercased(),
              mime.contains("application/x-www-form-urlencoded"),
              !Capture.isBinaryPreview(capture.reqPreview)
        else { return [] }
        return capture.reqPreview
            .split(separator: "&", omittingEmptySubsequences: true)
            .map { pair in
                let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let name = parts.first.map(String.init) ?? ""
                let value = parts.count > 1 ? String(parts[1]) : ""
                return [
                    "name": name.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? name,
                    "value": value.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? value,
                ]
            }
    }

    nonisolated private static func cookies(from headers: [String: [String]], headerName: String) -> [[String: String]] {
        var result: [[String: String]] = []
        for (key, values) in headers where key.lowercased() == headerName {
            for value in values {
                // For Set-Cookie only the first "name=value" pair is the cookie;
                // the rest are attributes. For Cookie every pair is a cookie.
                let pairs = headerName == "set-cookie"
                    ? [value.split(separator: ";").first.map(String.init) ?? value]
                    : value.split(separator: ";").map(String.init)
                for pair in pairs {
                    let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                    guard let rawName = parts.first else { continue }
                    let name = rawName.trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty else { continue }
                    let cookieValue = parts.count > 1
                        ? parts[1].trimmingCharacters(in: .whitespaces)
                        : ""
                    result.append(["name": name, "value": cookieValue])
                }
            }
        }
        return result
    }

    nonisolated private static func startedDateTime(for capture: Capture) -> String {
        if let date = capture.parsedDate {
            return isoFormatter.string(from: date)
        }
        return capture.time
    }

    nonisolated private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}
