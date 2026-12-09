import Foundation

struct WatchedFolder: Identifiable, Codable, Hashable {
    var id: String { path }
    let path: String

    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
}

struct DestinationRoot: Identifiable, Codable, Hashable {
    var id: String { path }
    let path: String

    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
}

struct FileSuggestion: Identifiable, Hashable {
    let id: UUID
    let source: URL
    let destinationFolder: URL
    let proposedFolderName: String
    let reason: String
    let summary: String
    let confidence: Double
    let createsFolder: Bool
    let detectedAt: Date
    let proposedFileName: String

    init(
        id: UUID,
        source: URL,
        destinationFolder: URL,
        proposedFolderName: String,
        reason: String,
        summary: String,
        confidence: Double,
        createsFolder: Bool,
        detectedAt: Date,
        proposedFileName: String? = nil
    ) {
        self.id = id
        self.source = source
        self.destinationFolder = destinationFolder
        self.proposedFolderName = proposedFolderName
        self.reason = reason
        self.summary = summary
        self.confidence = confidence
        self.createsFolder = createsFolder
        self.detectedAt = detectedAt
        self.proposedFileName = proposedFileName ?? source.lastPathComponent
    }

    enum ReviewAction {
        case keep, rename, move, moveAndRename

        var moves: Bool { self == .move || self == .moveAndRename }

        var confirmationLabel: String {
            switch self {
            case .keep: return "确认保留原位"
            case .rename: return "确认改名"
            case .move: return "确认移动"
            case .moveAndRename: return "确认移动并改名"
            }
        }
    }

    struct ReviewChoice: Equatable {
        let folder: URL
        let fileName: String
        let action: ReviewAction
    }

    var reviewAction: ReviewAction { action(for: finalDestinationFolder, name: proposedFileName) }

    func action(for folder: URL, name: String) -> ReviewAction {
        reviewChoice(for: folder, name: name).action
    }

    func reviewChoice(for folder: URL, name: String) -> ReviewChoice {
        let target = Self.resolvedReviewFolder(folder)
        let parent = source.deletingLastPathComponent()
        let moves = parent.path != folder.path && Self.resolvedReviewFolder(parent).path != target.path
        let fileName = normalizedFileName(name)
        let renames = fileName != source.lastPathComponent
        let action: ReviewAction
        switch (moves, renames) {
        case (false, false): action = .keep
        case (false, true): action = .rename
        case (true, false): action = .move
        case (true, true): action = .moveAndRename
        }
        return ReviewChoice(folder: target, fileName: fileName, action: action)
    }

    // Foundation collapses ".." lexically when the full path does not exist.
    // Resolve the existing prefix first so a link/../new target follows the link.
    static func resolvedReviewFolder(_ folder: URL) -> URL {
        var prefix = folder.path as NSString
        var missing: [String] = []
        while prefix.length > 1, !FileManager.default.fileExists(atPath: prefix as String) {
            missing.append(prefix.lastPathComponent)
            prefix = prefix.deletingLastPathComponent as NSString
        }
        var target = URL(fileURLWithPath: prefix as String, isDirectory: true).resolvingSymlinksInPath()
        for component in missing.reversed() {
            switch component {
            case ".": continue
            case "..": target.deleteLastPathComponent()
            default:
                target.appendPathComponent(component, isDirectory: true)
                if FileManager.default.fileExists(atPath: target.path) {
                    target = target.resolvingSymlinksInPath()
                }
            }
        }
        return target.standardizedFileURL
    }

    var reviewSummary: String {
        switch reviewAction {
        case .keep: return "建议保留原位"
        case .rename: return "原位改名为“\(normalizedFileName(proposedFileName))”"
        case .move: return "移至 \(finalDestinationFolder.lastPathComponent)"
        case .moveAndRename: return "移至 \(finalDestinationFolder.lastPathComponent) 并改名"
        }
    }

    func normalizedFileName(_ rawName: String) -> String {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != source.lastPathComponent else { return source.lastPathComponent }
        var name = URL(fileURLWithPath: trimmed).lastPathComponent
        name = name.replacingOccurrences(of: #"[/:\\\x00-\x1F]"#, with: "_", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        guard !name.isEmpty else { return source.lastPathComponent }
        let isDirectory = (try? source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        if isDirectory { return String(name.prefix(180)) }
        let originalExtension = source.pathExtension
        if !originalExtension.isEmpty {
            let candidate = URL(fileURLWithPath: name)
            let base = candidate.pathExtension.isEmpty
                ? candidate.lastPathComponent
                : candidate.deletingPathExtension().lastPathComponent
            name = "\(String(base.prefix(160))).\(originalExtension)"
            return name
        }
        return String(name.prefix(180))
    }

    var finalDestinationFolder: URL {
        createsFolder
            ? destinationFolder.appendingPathComponent(proposedFolderName, isDirectory: true)
            : destinationFolder
    }

    var finalDestinationURL: URL {
        finalDestinationFolder.appendingPathComponent(proposedFileName)
    }
}

enum SuggestionDependencyResolver {
    static func relocationPrerequisite(
        for suggestion: FileSuggestion,
        in suggestions: [FileSuggestion]
    ) -> FileSuggestion? {
        let target = FileSuggestion.resolvedReviewFolder(suggestion.finalDestinationFolder).path
        return suggestions.first { candidate in
            guard candidate.id != suggestion.id,
                  (try? candidate.source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            else { return false }
            return FileSuggestion.resolvedReviewFolder(candidate.finalDestinationURL).path == target
        }
    }

    static func retargetDependents(
        in suggestions: [FileSuggestion],
        from plannedFolder: URL,
        to actualFolder: URL,
        reasonSuffix: String
    ) -> [FileSuggestion] {
        let plannedPath = FileSuggestion.resolvedReviewFolder(plannedFolder).path
        return suggestions.map { suggestion in
            guard FileSuggestion.resolvedReviewFolder(suggestion.finalDestinationFolder).path == plannedPath else {
                return suggestion
            }
            return FileSuggestion(
                id: suggestion.id,
                source: suggestion.source,
                destinationFolder: actualFolder,
                proposedFolderName: "",
                reason: suggestion.reason + reasonSuffix,
                summary: suggestion.summary,
                confidence: suggestion.confidence,
                createsFolder: false,
                detectedAt: suggestion.detectedAt,
                proposedFileName: suggestion.proposedFileName
            )
        }
    }
}

struct MoveRecord: Codable, Identifiable {
    let id: UUID
    let sourcePath: String
    let destinationPath: String
    let movedAt: Date
}

struct ExtractedContent {
    let text: String
    let kind: String
    let summary: String
    let signals: [String]
    let entities: [String]
    let metadata: [String: String]

    init(
        text: String,
        kind: String,
        summary: String,
        signals: [String] = [],
        entities: [String] = [],
        metadata: [String: String] = [:]
    ) {
        self.text = text
        self.kind = kind
        self.summary = summary
        self.signals = signals
        self.entities = entities
        self.metadata = metadata
    }
}

enum AIBackend: String, CaseIterable, Identifiable {
    case automatic
    case appleFoundation
    case ollama
    case deepseekCloud
    case builtIn

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: return "自动选择（推荐）"
        case .appleFoundation: return "Apple 本地大模型"
        case .ollama: return "Ollama 本地模型"
        case .deepseekCloud: return "DeepSeek API（云端）"
        case .builtIn: return "内置语义引擎"
        }
    }
}

enum ReviewState: Equatable {
    case waiting
    case analyzing(String)
    case ready
    case moving
    case error(String)
}

struct FolderAuditDocument {
    let url: URL
    let content: ExtractedContent
}

struct FolderAuditOutlier {
    let document: FolderAuditDocument
    let similarity: Double
    let medianSimilarity: Double
    let commonTerms: [String]
}
