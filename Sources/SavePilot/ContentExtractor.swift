import CoreServices
import Foundation
import UniformTypeIdentifiers

enum SensitiveContentSanitizer {
    struct Result {
        let text: String
        let detected: Bool
    }

    private static let replacements: [(pattern: String, template: String)] = [
        (
            #"(?i)([\"']?(?:access[_-]?token|session[_-]?token|refresh[_-]?token|id[_-]?token|api[_-]?key|client[_-]?secret|authorization|password)[\"']?\s*:\s*[\"'])[^\"'\r\n]+([\"'])"#,
            "$1[REDACTED]$2"
        ),
        (
            #"(?i)\b(access[_-]?token|session[_-]?token|refresh[_-]?token|id[_-]?token|api[_-]?key|client[_-]?secret|authorization|password)\b\s*=\s*[^\s&;]+"#,
            "$1=[REDACTED]"
        ),
        (#"(?i)\bBearer\s+[A-Za-z0-9._~+/=\-]{12,}"#, "Bearer [REDACTED]"),
        (#"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b"#, "[REDACTED_JWT]"),
        (#"\bsk-[A-Za-z0-9_-]{12,}\b"#, "[REDACTED_API_KEY]")
    ]

    private static let patterns = replacements.map { (try! NSRegularExpression(pattern: $0.pattern), $0.template) }

    static func sanitize(_ value: String) -> Result {
        var output = value
        var detected = false
        for (regex, template) in patterns {
            let range = NSRange(output.startIndex..<output.endIndex, in: output)
            if regex.firstMatch(in: output, range: range) != nil {
                detected = true
                output = regex.stringByReplacingMatches(
                    in: output,
                    range: range,
                    withTemplate: template
                )
            }
        }
        return Result(text: output, detected: detected)
    }
}

enum ContentExtractor {
    private static let textExtensions: Set<String> = [
        "txt", "md", "markdown", "csv", "tsv", "json", "jsonl", "yaml", "yml", "toml", "xml",
        "html", "htm", "css", "scss", "js", "jsx", "ts", "tsx", "swift", "py", "rb", "go", "rs",
        "java", "kt", "c", "h", "m", "mm", "cpp", "hpp", "cs", "php", "sh", "zsh", "fish",
        "sql", "log", "ini", "conf", "env", "tex", "rtf"
    ]
    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "bmp", "gif", "webp", "avif"
    ]
    private static let officeExtensions: Set<String> = ["docx", "pptx", "xlsx", "pages"]
    private static let archiveExtensions: Set<String> = ["zip", "tar", "gz", "tgz", "rar", "7z"]
    private static let mediaExtensions: Set<String> = [
        "mp3", "wav", "m4a", "aac", "flac", "aiff", "mp4", "mov", "m4v", "mkv", "avi", "webm"
    ]

    static func extract(from url: URL) async -> ExtractedContent {
        let ext = url.pathExtension.lowercased()
        let type = UTType(filenameExtension: ext)
        var textParts: [String] = []
        var signals: [String] = []
        var metadata = baseMetadata(url: url, type: type)
        var kind = type?.localizedDescription ?? (ext.isEmpty ? "未知格式" : ext.uppercased())

        if textExtensions.contains(ext), let rawText = readText(url) {
            if ["md", "markdown"].contains(ext) {
                textParts.append(representativeText(MarkdownContentNormalizer.normalize(rawText)))
                signals.append("Markdown正文")
                if rawText.count > 24_000 { signals.append("长文本分层抽样") }
                kind = "Markdown 文档"
            } else {
                textParts.append(representativeText(rawText))
                signals.append("可读文本")
                if rawText.count > 24_000 { signals.append("长文本分层抽样") }
            }
        } else if ext == "pdf", let result = await AdvancedExtractors.extractPDF(at: url) {
            textParts.append(result.text)
            signals.append(contentsOf: result.signals)
            kind = "PDF / OCR"
        } else if officeExtensions.contains(ext), let text = AdvancedExtractors.extractOfficeText(at: url) {
            textParts.append(text)
            signals.append("Office XML内容")
            kind = "Office 文档"
        } else if imageExtensions.contains(ext), let result = await AdvancedExtractors.analyzeImage(at: url) {
            if !result.text.isEmpty { textParts.append(result.text) }
            if !result.labels.isEmpty { textParts.append("视觉标签: " + result.labels.joined(separator: ", ")) }
            if !result.barcodes.isEmpty { textParts.append("条码内容: " + result.barcodes.joined(separator: ", ")) }
            signals.append(contentsOf: ["Vision OCR", "图像分类"])
            if result.faceCount > 0 {
                let observation = "检测到人脸:\(result.faceCount)"
                textParts.append(observation)
                signals.append(observation)
            }
            if !result.barcodes.isEmpty { signals.append("条码/二维码:\(result.barcodes.count)") }
            metadata.merge(result.metadata) { current, _ in current }
            kind = "图片 / Vision"
        } else if archiveExtensions.contains(ext), let listing = AdvancedExtractors.archiveListing(at: url) {
            textParts.append("压缩包内文件:\n" + listing)
            signals.append("归档目录清单")
            kind = "压缩归档"
        } else if mediaExtensions.contains(ext), let media = await AdvancedExtractors.mediaMetadata(at: url) {
            textParts.append(media.text)
            metadata.merge(media.metadata) { current, _ in current }
            signals.append("音视频元数据")
            kind = "音视频"
        }

        // The text reader already has the source. OCR on a rendered text thumbnail
        // can duplicate the body, even introducing words from the preview icon.
        let directlyReadable = textExtensions.contains(ext) && ext != "rtf"
            && textParts.first.map { text in
                !text.contains("\u{FFFD}") && !text.utf8.contains(0) && text.contains { !$0.isWhitespace }
            } == true
        if !directlyReadable, let spotlight = spotlightText(url), !spotlight.isEmpty {
            textParts.append(spotlight)
            signals.append("Spotlight索引")
        }

        if !directlyReadable, textParts.lazy.flatMap({ $0 }).prefix(80).count < 80,
           let preview = await AdvancedExtractors.analyzeQuickLookPreview(at: url) {
            if !preview.text.isEmpty { textParts.append(preview.text) }
            if !preview.labels.isEmpty { textParts.append("视觉标签: " + preview.labels.joined(separator: ", ")) }
            signals.append("Quick Look预览分析")
        }

        if textParts.isEmpty, let fileDescription = fileTypeDescription(url) {
            metadata["文件特征"] = fileDescription
        }

        let fallback = [url.deletingPathExtension().lastPathComponent, ext, metadata["文件特征"]]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let rawText = (textParts.isEmpty ? fallback : textParts.joined(separator: "\n"))
        return finalize(text: rawText, kind: kind, signals: Array(Set(signals)).sorted(), metadata: metadata)
    }

    private static func finalize(
        text: String,
        kind: String,
        signals: [String],
        metadata: [String: String]
    ) -> ExtractedContent {
        let cleaned = text
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let sanitized = SensitiveContentSanitizer.sanitize(cleaned)
        let bounded = String(sanitized.text.prefix(20_000))
        let insights = AdvancedExtractors.linguisticInsights(for: bounded)
        var enrichedMetadata = metadata
        if let language = insights.language { enrichedMetadata["语言"] = language }
        if sanitized.detected { enrichedMetadata["敏感内容"] = "检测到账号凭证，具体值已隐藏" }
        let safeSignals = sanitized.detected
            ? Array(Set(signals + ["敏感凭证值已隐藏"])).sorted()
            : signals
        // Routing, learning and naming read this excerpt. Extraction diagnostics travel in signals.
        let summaryBase: String
        if sanitized.detected {
            summaryBase = "检测到敏感账号凭证或会话令牌；具体值已自动隐藏。请勿分享，并考虑撤销相关会话。"
        } else {
            summaryBase = bounded.isEmpty ? "未提取到可读内容，已使用格式和元数据判断" : String(bounded.prefix(260))
        }
        return ExtractedContent(
            text: bounded,
            kind: kind,
            summary: summaryBase,
            signals: safeSignals,
            entities: insights.entities,
            metadata: enrichedMetadata
        )
    }

    private static func readText(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 4_000_000)) ?? Data()
        guard !data.isEmpty else { return nil }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        return String(decoding: data, as: UTF8.self)
    }

    static func representativeText(_ value: String, limit: Int = 20_000) -> String {
        let count = value.count
        guard count > limit else { return value }
        // Leave room for segment delimiters so final bounding never truncates the tail sample.
        let windows = [(0.00, 5_200), (0.25, 3_400), (0.50, 3_800), (0.75, 3_400), (1.00, 3_400)]
        let parts = windows.map { position, length -> String in
            let desiredStart = position == 1.0
                ? max(0, count - length)
                : min(max(0, Int(Double(count - length) * position)), count - length)
            let start = value.index(value.startIndex, offsetBy: desiredStart)
            let end = value.index(start, offsetBy: min(length, count - desiredStart))
            return String(value[start..<end])
        }
        return parts.joined(separator: "\n\n")
    }

    private static func spotlightText(_ url: URL) -> String? {
        guard let item = MDItemCreateWithURL(nil, url as CFURL),
              let value = MDItemCopyAttribute(item, kMDItemTextContent) as? String else { return nil }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func fileTypeDescription(_ url: URL) -> String? {
        run("/usr/bin/file", arguments: ["-b", url.path])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func baseMetadata(url: URL, type: UTType?) -> [String: String] {
        var result: [String: String] = [:]
        if let type { result["UTType"] = type.identifier }
        if let values = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey]) {
            if let size = values.fileSize { result["大小"] = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file) }
            if let date = values.creationDate { result["创建"] = date.formatted() }
            if let date = values.contentModificationDate { result["修改"] = date.formatted() }
        }
        return result
    }

    private static func run(_ executable: String, arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }
}
