import UIKit

/// Multi-format export (HAR / JSON / CSV / ZIP) for a set of captures,
/// presented through the system share sheet. HAR generation itself lives
/// in HARExporter; this file adds the other formats and the format picker
/// used by session / favorite-group export actions.
@MainActor
enum CaptureExporter {
    enum Format {
        case har, json, csv, zip

        var fileExtension: String {
            switch self {
            case .har: return "har"
            case .json: return "json"
            case .csv: return "csv"
            case .zip: return "zip"
            }
        }

        var title: String {
            switch self {
            case .har: return L10n.t(.exportHAR)
            case .json: return L10n.t(.exportJSON)
            case .csv: return L10n.t(.exportCSV)
            case .zip: return L10n.t(.exportZIP)
            }
        }
    }

    /// Shows the format picker, then exports in the chosen format.
    static func presentFormatPicker(
        captures: [Capture],
        suggestedName: String,
        from viewController: UIViewController,
        sourceView: UIView? = nil,
        barButtonItem: UIBarButtonItem? = nil
    ) {
        let sheet = UIAlertController(
            title: L10n.t(.export),
            message: L10n.t(.chooseExportFormat),
            preferredStyle: .actionSheet
        )
        for format in [Format.har, .json, .csv, .zip] {
            sheet.addAction(UIAlertAction(title: format.title, style: .default) { _ in
                export(
                    format: format,
                    captures: captures,
                    suggestedName: suggestedName,
                    from: viewController,
                    sourceView: sourceView,
                    barButtonItem: barButtonItem
                )
            })
        }
        sheet.addAction(UIAlertAction(title: L10n.t(.cancel), style: .cancel))
        if let popover = sheet.popoverPresentationController {
            anchor(popover, in: viewController, sourceView: sourceView, barButtonItem: barButtonItem)
        }
        viewController.present(sheet, animated: true)
    }

    static func export(
        format: Format,
        captures: [Capture],
        suggestedName: String,
        from viewController: UIViewController,
        sourceView: UIView? = nil,
        barButtonItem: UIBarButtonItem? = nil
    ) {
        if format == .har {
            HARExporter.export(
                captures: captures,
                suggestedName: suggestedName,
                from: viewController,
                sourceView: sourceView,
                barButtonItem: barButtonItem
            )
            return
        }
        let baseName = HARExporter.sanitizedFileName(suggestedName)
        let data: Data?
        switch format {
        case .json:
            data = jsonData(for: captures)
        case .csv:
            data = csvData(for: captures)
        case .zip:
            data = zipData(for: captures, baseName: baseName)
        case .har:
            data = nil
        }
        guard let data else { return }
        share(
            data: data,
            fileName: baseName + "." + format.fileExtension,
            from: viewController,
            sourceView: sourceView,
            barButtonItem: barButtonItem
        )
    }

    /// Writes data to a temporary file and presents the share sheet.
    static func share(
        data: Data,
        fileName: String,
        from viewController: UIViewController,
        sourceView: UIView? = nil,
        barButtonItem: UIBarButtonItem? = nil
    ) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        do {
            try data.write(to: url, options: [.atomic])
        } catch {
            return
        }
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            anchor(popover, in: viewController, sourceView: sourceView, barButtonItem: barButtonItem)
        }
        viewController.present(activity, animated: true)
    }

    private static func anchor(
        _ popover: UIPopoverPresentationController,
        in viewController: UIViewController,
        sourceView: UIView?,
        barButtonItem: UIBarButtonItem?
    ) {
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

    // MARK: - JSON

    static func jsonData(for captures: [Capture]) -> Data? {
        let sorted = captures.sorted {
            ($0.parsedDate ?? .distantPast) < ($1.parsedDate ?? .distantPast)
        }
        let records: [[String: Any]] = sorted.map { capture in
            var record: [String: Any] = [
                "id": capture.id,
                "time": capture.time,
                "method": capture.method,
                "scheme": capture.scheme,
                "host": capture.host,
                "path": capture.path,
                "url": capture.fullURL,
                "status": capture.status,
                "durationMs": capture.durationMs,
                "reqSize": capture.reqSize,
                "respSize": capture.respSize,
                "reqHeaders": capture.reqHeaders,
                "respHeaders": capture.respHeaders,
                "reqPreview": capture.reqPreview,
                "respPreview": capture.respPreview,
            ]
            if let error = capture.error, !error.isEmpty {
                record["error"] = error
            }
            if let body = capture.respBodyBase64, !body.isEmpty {
                record["respBodyBase64"] = body
                record["respBodyTruncated"] = capture.respBodyTruncated ?? false
            }
            return record
        }
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let root: [String: Any] = [
            "creator": ["name": "MitmCat", "version": version],
            "exportedAt": ISO8601DateFormatter().string(from: Date()),
            "count": records.count,
            "captures": records,
        ]
        return try? JSONSerialization.data(
            withJSONObject: root,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
    }

    // MARK: - CSV

    static func csvData(for captures: [Capture]) -> Data {
        let sorted = captures.sorted {
            ($0.parsedDate ?? .distantPast) < ($1.parsedDate ?? .distantPast)
        }
        var lines: [String] = [
            "time,method,scheme,host,path,url,status,duration_ms,req_size,resp_size,content_type,error"
        ]
        for capture in sorted {
            let fields: [String] = [
                capture.time,
                capture.method,
                capture.scheme,
                capture.host,
                capture.path,
                capture.fullURL,
                String(capture.status),
                String(capture.durationMs),
                String(capture.reqSize),
                String(capture.respSize),
                capture.responseContentType ?? "",
                capture.error ?? "",
            ]
            lines.append(fields.map(csvEscape).joined(separator: ","))
        }
        // UTF-8 BOM so Excel renders Chinese host/path text correctly.
        var data = Data([0xEF, 0xBB, 0xBF])
        data.append(Data(lines.joined(separator: "\r\n").utf8))
        data.append(Data("\r\n".utf8))
        return data
    }

    private static func csvEscape(_ field: String) -> String {
        guard field.contains(",") || field.contains("\"")
            || field.contains("\n") || field.contains("\r")
        else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    // MARK: - ZIP (store method, no compression, no dependencies)

    static func zipData(for captures: [Capture], baseName: String) -> Data? {
        var entries: [(name: String, data: Data)] = []
        if let har = HARExporter.harData(for: captures) {
            entries.append(("\(baseName).har", har))
        }
        if let json = jsonData(for: captures) {
            entries.append(("\(baseName).json", json))
        }
        entries.append(("\(baseName).csv", csvData(for: captures)))

        // Attach stored media/binary response bodies as separate files.
        var mediaIndex = 0
        for capture in captures {
            guard let body = capture.respBodyData else { continue }
            mediaIndex += 1
            let name = String(format: "media/%03d-%@", mediaIndex, capture.suggestedBodyFileName)
            entries.append((name, body))
        }
        return ZipWriter.archive(entries: entries)
    }
}

/// Minimal ZIP writer using the store (no compression) method.
enum ZipWriter {
    static func archive(entries: [(name: String, data: Data)]) -> Data {
        var out = Data()
        var central = Data()
        let (dosTime, dosDate) = dosDateTime(Date())

        for entry in entries {
            let nameBytes = [UInt8](entry.name.utf8)
            let crc = crc32(entry.data)
            let size = UInt32(truncatingIfNeeded: entry.data.count)
            let offset = UInt32(truncatingIfNeeded: out.count)

            // Local file header
            out.appendLE(UInt32(0x04034B50))
            out.appendLE(UInt16(20))          // version needed
            out.appendLE(UInt16(0x0800))      // UTF-8 file names
            out.appendLE(UInt16(0))           // store
            out.appendLE(dosTime)
            out.appendLE(dosDate)
            out.appendLE(crc)
            out.appendLE(size)                // compressed size
            out.appendLE(size)                // uncompressed size
            out.appendLE(UInt16(nameBytes.count))
            out.appendLE(UInt16(0))           // extra length
            out.append(contentsOf: nameBytes)
            out.append(entry.data)

            // Central directory header
            central.appendLE(UInt32(0x02014B50))
            central.appendLE(UInt16(20))      // version made by
            central.appendLE(UInt16(20))      // version needed
            central.appendLE(UInt16(0x0800))
            central.appendLE(UInt16(0))
            central.appendLE(dosTime)
            central.appendLE(dosDate)
            central.appendLE(crc)
            central.appendLE(size)
            central.appendLE(size)
            central.appendLE(UInt16(nameBytes.count))
            central.appendLE(UInt16(0))       // extra
            central.appendLE(UInt16(0))       // comment
            central.appendLE(UInt16(0))       // disk number
            central.appendLE(UInt16(0))       // internal attributes
            central.appendLE(UInt32(0))       // external attributes
            central.appendLE(offset)
            central.append(contentsOf: nameBytes)
        }

        let centralOffset = UInt32(truncatingIfNeeded: out.count)
        out.append(central)
        // End of central directory
        out.appendLE(UInt32(0x06054B50))
        out.appendLE(UInt16(0))
        out.appendLE(UInt16(0))
        out.appendLE(UInt16(truncatingIfNeeded: entries.count))
        out.appendLE(UInt16(truncatingIfNeeded: entries.count))
        out.appendLE(UInt32(truncatingIfNeeded: central.count))
        out.appendLE(centralOffset)
        out.appendLE(UInt16(0))               // comment length
        return out
    }

    private static func dosDateTime(_ date: Date) -> (UInt16, UInt16) {
        let cal = Calendar(identifier: .gregorian)
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max(1980, c.year ?? 1980)
        let dosDate = UInt16(((year - 1980) << 9) | ((c.month ?? 1) << 5) | (c.day ?? 1))
        let dosTime = UInt16(((c.hour ?? 0) << 11) | ((c.minute ?? 0) << 5) | ((c.second ?? 0) / 2))
        return (dosTime, dosDate)
    }

    private static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var crc = UInt32(i)
        for _ in 0..<8 {
            crc = (crc & 1) != 0 ? (0xEDB88320 ^ (crc >> 1)) : (crc >> 1)
        }
        return crc
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        var v = value.littleEndian
        append(Data(bytes: &v, count: 2))
    }

    mutating func appendLE(_ value: UInt32) {
        var v = value.littleEndian
        append(Data(bytes: &v, count: 4))
    }
}
