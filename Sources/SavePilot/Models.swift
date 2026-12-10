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

/// A research deliverable can use a subject's methods without belonging to a course.
struct ResearchSubmission {
    let identityTerms: Set<String>
    private let title: String

    init?(source: URL, text: String) {
        let title = Self.words(source.deletingPathExtension().lastPathComponent)
        let opening = Self.words(String(text.prefix(900)))
        let material = ["homework", "worksheet", "lesson", "lecture", "syllabus", "practice", "problem set",
                        "past paper", "exam", "课程标准", "模拟题", "讲义", "习题", "真题", "课件", "练习", "作业"]
        let defense = ["research defense", "research defence", "thesis defense", "thesis defence",
                       "project defense", "dissertation defense", "论文答辩", "研究答辩", "项目答辩", "课题答辩"]
        guard !Self.containsAny(material, in: title) else { return nil }
        let namedDefense = Self.containsAny(defense, in: title)
        let courseOpening = ["worksheet", "homework", "lecture notes", "practice problems", "problem set", "course objectives",
                             "problem 1", "question 1", "例题", "课程标准", "模拟题", "真题", "参考答案"]
        if !namedDefense, Self.containsAny(courseOpening, in: opening) {
            return nil
        }
        let event = Self.containsAny(["award", "prize", "competition", "conference", "contest", "竞赛", "参赛", "奖项", "科研奖", "大奖"], in: title)
        let presentation = Self.containsAny(["beamer", "presentation", "slides", "poster", "manuscript", "submission",
                                             "defense", "defence", "答辩", "参赛论文", "投稿", "研究汇报"], in: title)
        let researchPaper = Self.containsAny(["paper", "论文"], in: title) &&
            Self.containsAny(["abstract", "we investigate", "our study", "our findings", "摘要", "本文研究"], in: opening)
        guard namedDefense || (event && (presentation || researchPaper)) || Self.containsAny(defense, in: opening) else {
            return nil
        }
        self.title = title
        identityTerms = Self.identity(in: title)
    }

    /// Prefer a uniquely named existing project. Equivalent names in separate folders need a user choice.
    func matchingFolder(in folders: [URL]) -> URL? {
        var best = 0
        var winners = Set<URL>()
        let titleYears = Self.years(in: title)
        for folder in folders {
            let label = Self.words(folder.lastPathComponent)
            let terms = Self.identity(in: label)
            guard !terms.isEmpty, terms.isSubset(of: identityTerms) else { continue }
            let folderYears = Self.years(in: label)
            if !folderYears.isEmpty && !titleYears.isEmpty && folderYears.isDisjoint(with: titleYears) { continue }
            let score = terms.count * 2 + (Self.containsAny([label], in: title) ? 1 : 0)
            if score > best { best = score; winners.removeAll() }
            if score == best { winners.insert(folder.standardizedFileURL) }
        }
        return winners.count == 1 ? winners.first : nil
    }

    private static let generic: Set<String> = [
        "a", "an", "and", "of", "for", "the", "with", "our", "research", "project", "work", "school", "team",
        "award", "awards", "prize", "competition", "contest", "submission", "final", "finals", "draft",
        "beamer", "slides", "slide", "presentation", "poster", "paper", "manuscript", "report", "thesis",
        "defense", "defence", "dissertation", "files", "full", "archive", "documents", "materials", "pdf",
        "science", "statistics", "statistical", "probability", "mathematics", "math", "ap", "ib", "conference",
        "economics", "biology", "chemistry", "physics", "economy", "history", "geography"
    ]
    private static let qualifiers = ["参赛论文", "课题答辩", "科研奖", "大奖", "奖项", "奖", "答辩", "竞赛", "参赛",
                                     "项目", "课题", "研究", "展示", "论文", "终稿", "决赛", "文档", "资料", "数学", "统计"]
    private static func identity(in label: String) -> Set<String> {
        let stripped = qualifiers.reduce(label) { $0.replacingOccurrences(of: $1, with: " ") }
        return Set(stripped.split(separator: " ").map(String.init).filter {
            $0.count >= 2 && $0.contains(where: \.isLetter) && !generic.contains($0)
        })
    }

    private static func years(in label: String) -> Set<Substring> {
        Set(label.split(separator: " ").filter { $0.count == 4 && $0.allSatisfy(\.isNumber) })
    }

    private static let camelBoundary = try! NSRegularExpression(pattern: "(?<=[a-z0-9])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])")

    private static func words(_ text: String) -> String {
        let separated = camelBoundary.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
        return separated.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    private static func containsAny(_ terms: [String], in normalized: String) -> Bool {
        let padded = " " + normalized + " "
        return terms.contains { term in
            term.allSatisfy(\.isASCII) ? padded.contains(" " + term + " ") : normalized.contains(term)
        }
    }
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
