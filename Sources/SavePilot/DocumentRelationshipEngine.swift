import Foundation
import NaturalLanguage

struct DocumentRelationship: Sendable {
    let score: Double
    let sharedTerms: [String]
    let topicName: String?
    let evidence: [String]
}

struct NamedDocumentGroupRecommendation: Sendable {
    let topicName: String
    let peerNames: [String]
    let score: Double
}

/// Models file-to-file affinity independently of where either file currently
/// lives.  Directories are treated as mutable labels, not ground truth.  A
/// high-confidence two-file group needs a structured topic signature; generic
/// lexical similarity needs at least three files before it can redirect them.
enum DocumentRelationshipEngine {
    private struct TopicSignature {
        let folderName: String
        let conceptGroups: [[String]]
        let minimumGroups: Int
        var identityGroup: Int? = nil
        var peerPurposeTerms: Set<String> = []

        func matches<C: Collection>(_ groups: C) -> Bool where C.Element == Int {
            groups.count >= minimumGroups && (identityGroup.map(groups.contains) ?? true)
        }
    }

    private static let signatures: [TopicSignature] = [
        TopicSignature(
            folderName: "数学建模进阶课",
            conceptGroups: [
                ["投资组合", "资产配置", "portfolio", "asset allocation"],
                ["风险", "波动率", "标准差", "risk", "volatility", "standard deviation"],
                ["收益", "回报", "return", "expected return"],
                ["最优", "优化", "约束", "模型", "optimal", "optimization", "constraint", "markowitz"],
                ["股票", "资产", "银行", "stock", "asset", "bank"]
            ],
            minimumGroups: 4
        ),
        TopicSignature(
            folderName: "IEO经济学竞赛",
            conceptGroups: [
                ["ieo", "international economics olympiad", "国际经济学奥林匹克"],
                ["微观经济", "宏观经济", "microeconomics", "macroeconomics"],
                ["题库", "选拔赛", "真题", "problem set", "competition"],
                ["经济学", "economics", "供给", "需求", "supply", "demand"]
            ],
            minimumGroups: 3, identityGroup: 0, peerPurposeTerms: ["competition", "选拔赛", "真题"]
        )
    ]

    static func specificTopicName(for url: URL, content: ExtractedContent) -> String? {
        let text = normalizedText(url: url, content: content)
        let titleTokens = Set(
            url.deletingPathExtension().lastPathComponent.lowercased()
                .split { !$0.isLetter && !$0.isNumber }.map(String.init)
        )
        // Derive reusable project folders from any explicit acronym plus an
        // independently established content subject. This avoids adding a
        // special case for every competition, course, or research program.
        let rawTitleTokens = url.deletingPathExtension().lastPathComponent
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let ignoredAcronyms: Set<String> = [
            "PDF", "DOC", "DOCX", "PPT", "PPTX", "XLS", "XLSX", "TXT",
            "FINAL", "DRAFT", "COPY", "HW", "HOMEWORK", "ANSWERS", "SENIOR", "JUNIOR", "AP", "IB"
        ]
        let acronym = rawTitleTokens.first { token in
            let upper = token.uppercased()
            return token == upper && token.range(of: "^[A-Z][A-Z0-9]{1,7}$", options: .regularExpression) != nil
                && !ignoredAcronyms.contains(upper)
        }
        if let acronym,
           let subject = AcademicSubjectClassifier.classify(
               title: url.deletingPathExtension().lastPathComponent,
               body: "\(content.summary) \(String(content.text.prefix(12_000)))"
           ), subject.confidence >= 0.82 {
            let purpose: String
            if ["olympiad", "competition", "contest", "practice", "problem set", "竞赛", "比赛", "题库", "真题"]
                .contains(where: { contains($0, in: text) }) {
                purpose = "竞赛"
            } else if ["research", "study", "paper", "研究", "论文"]
                .contains(where: { contains($0, in: text) }) {
                purpose = "研究"
            } else if ["course", "class", "lesson", "homework", "课程", "课堂", "作业"]
                .contains(where: { contains($0, in: text) }) {
                purpose = "课程"
            } else {
                purpose = "项目"
            }
            return "\(acronym.uppercased())\(subject.folderName)\(purpose)"
        }
        // "sat" is too polysemous to act as a body-level relation signature.
        // It may identify a directory project only when the directory title
        // itself says SAT/PSAT and sampled contents confirm exam material.
        let satTitle = !titleTokens.intersection(["sat", "psat"]).isEmpty
        if satTitle {
            let satExamSignals = ["question bank", "practice test", "college board", "题库", "真题", "module", "psat"]
                .filter { contains($0, in: text) }.count
            if satExamSignals >= 2 { return "SAT备考研究" }
        }
        let hits = SignatureHits(text)
        for (signature, groups) in zip(signatures, hits.terms) {
            if signature.matches(groups.indices.filter { !groups[$0].isEmpty }) { return signature.folderName }
        }
        return nil
    }

    static func compare(
        lhsURL: URL,
        lhs: ExtractedContent,
        rhsURL: URL,
        rhs: ExtractedContent
    ) -> DocumentRelationship? {
        compare(Features(url: lhsURL, content: lhs), Features(url: rhsURL, content: rhs))
    }

    /// Keep word-boundary checks identical to contains(_:in:) while scanning
    /// the document only once for all ASCII signature words.
    fileprivate struct SignatureHits {
        let terms: [[[String]]]

        init(_ text: String) {
            let words = Set(text.split { !$0.isLetter && !$0.isNumber }.map(String.init))
            terms = signatures.map { signature in
                signature.conceptGroups.map { group in
                    group.filter { term in
                        if term.contains(" ") || term.contains(where: { !$0.isASCII }) {
                            return text.contains(term)
                        }
                        return words.contains(term)
                    }
                }
            }
        }

        var canMatch: Bool {
            zip(terms, signatures).contains { groups, signature in
                groups.filter { !$0.isEmpty }.count >= signature.minimumGroups
            }
        }
    }

    struct Features {
        fileprivate let counts: [String: Double]
        fileprivate let words: Set<String>
        fileprivate let norm: Double
        fileprivate let hits: SignatureHits

        init(url: URL, content: ExtractedContent) {
            let text = normalizedText(url: url, content: content)
            hits = SignatureHits(text)
            counts = tokenCounts(text)
            words = Set(counts.keys)
            norm = sqrt(counts.values.reduce(0) { $0 + $1 * $1 })
        }
    }

    private static func namedRelation(_ lhs: SignatureHits, _ rhs: SignatureHits) -> DocumentRelationship? {
        for (index, signature) in signatures.enumerated() {
            let left = lhs.terms[index]
            let right = rhs.terms[index]
            let shared = left.indices.filter { !left[$0].isEmpty && !right[$0].isEmpty }
            guard shared.count >= signature.minimumGroups else { continue }
            if let identity = signature.identityGroup, !shared.contains(identity) {
                // A named peer may support unbranded competition material.
                // Generic coursework sharing its subject lacks that purpose.
                let partner = !left[identity].isEmpty ? right : left
                guard !left[identity].isEmpty || !right[identity].isEmpty,
                      partner.joined().contains(where: signature.peerPurposeTerms.contains) else { continue }
            }
            let evidence = shared.prefix(8).map { group in
                left[group].first(where: right[group].contains) ?? signature.conceptGroups[group][0]
            }
            return DocumentRelationship(
                score: min(0.97, 0.76 + Double(shared.count) * 0.04),
                sharedTerms: Array(evidence),
                topicName: signature.folderName,
                evidence: ["结构化主题签名", "跨目录正文关联"]
            )
        }
        return nil
    }

    static func compare(_ lhs: Features, _ rhs: Features) -> DocumentRelationship? {
        if let named = namedRelation(lhs.hits, rhs.hits) { return named }
        let leftCounts = lhs.counts
        let rightCounts = rhs.counts
        let left = lhs.words
        let right = rhs.words
        let shared = left.intersection(right)
        guard shared.count >= 4 else { return nil }
        let containment = Double(shared.count) / Double(max(1, min(left.count, right.count)))
        let union = Double(left.count + right.count - shared.count)
        let jaccard = Double(shared.count) / union
        let dot = shared.reduce(0.0) { $0 + leftCounts[$1, default: 0] * rightCounts[$1, default: 0] }
        let cosine = dot / (lhs.norm * rhs.norm)
        let score = cosine * 0.50 + containment * 0.34 + jaccard * 0.16
        guard score >= 0.34 else { return nil }
        let ranked = shared.sorted {
            (leftCounts[$0, default: 0] + rightCounts[$0, default: 0])
                > (leftCounts[$1, default: 0] + rightCounts[$1, default: 0])
        }
        return DocumentRelationship(
            score: min(0.90, score),
            sharedTerms: Array(ranked.prefix(8)),
            topicName: nil,
            evidence: ["正文关键词", "文件级余弦相似度"]
        )
    }

    /// Reuse only the peer signature, never the decision. A replacement at the
    /// same path invalidates the entry when any of its inputs changes.
    final class SignatureCache {
        private var entries: [String: (content: ExtractedContent, hits: SignatureHits)] = [:]

        fileprivate func hits(for path: String, content: ExtractedContent) -> SignatureHits {
            if let entry = entries[path], entry.content.text == content.text,
               entry.content.summary == content.summary, entry.content.entities == content.entities {
                return entry.hits
            }
            let url = URL(fileURLWithPath: path, isDirectory: false)
            let hits = SignatureHits(normalizedText(url: url, content: content))
            entries[path] = (content, hits)
            return hits
        }

        func restrict(to corpus: [String: ExtractedContent]) {
            entries = entries.filter { corpus[$0.key] != nil }
        }
    }

    /// Resolve a structured project relation against the already extracted
    /// corpus before a suggestion is shown. This prevents a weak directory
    /// match from flashing first and being corrected only after its peer is
    /// processed later in the queue.
    static func namedRecommendation(
        for source: URL,
        content: ExtractedContent,
        corpus: [String: ExtractedContent],
        cache: SignatureCache = SignatureCache()
    ) -> NamedDocumentGroupRecommendation? {
        var matches: [String: [(name: String, score: Double)]] = [:]
        let sourcePath = source.standardizedFileURL.path
        let sourceHits = SignatureHits(normalizedText(url: source, content: content))
        guard sourceHits.canMatch else { return nil }
        for (path, peerContent) in corpus where path != sourcePath {
            let peerHits = cache.hits(for: path, content: peerContent)
            guard let relation = namedRelation(sourceHits, peerHits),
                  let topic = relation.topicName, relation.score >= 0.80 else { continue }
            let peerURL = URL(fileURLWithPath: path, isDirectory: false)
            matches[topic, default: []].append((peerURL.deletingPathExtension().lastPathComponent, relation.score))
        }
        let ranked = matches.map { topic, peers in
            (
                topic: topic,
                peers: peers,
                strength: peers.reduce(0) { $0 + $1.score } / Double(peers.count)
            )
        }.sorted {
            if $0.peers.count != $1.peers.count { return $0.peers.count > $1.peers.count }
            return $0.strength > $1.strength
        }
        guard let best = ranked.first else { return nil }
        // Abstain when two project signatures have the same support and
        // nearly identical strength instead of making an arbitrary choice.
        if let second = ranked.dropFirst().first,
           second.peers.count == best.peers.count,
           best.strength - second.strength < 0.04 { return nil }
        return NamedDocumentGroupRecommendation(
            topicName: best.topic,
            peerNames: Array(best.peers.sorted { $0.score > $1.score }.prefix(3).map(\.name)),
            score: best.strength
        )
    }

    private static func normalizedText(url: URL, content: ExtractedContent) -> String {
        "\(url.deletingPathExtension().lastPathComponent) \(content.summary) \(content.entities.joined(separator: " ")) \(String(content.text.prefix(12_000)))"
            .lowercased()
    }

    private static func contains(_ signal: String, in text: String) -> Bool {
        let signal = signal.lowercased()
        if signal.contains(" ") || signal.contains(where: { !$0.isASCII }) {
            return text.contains(signal)
        }
        return Set(text.split { !$0.isLetter && !$0.isNumber }.map(String.init)).contains(signal)
    }

    private static func tokenCounts(_ text: String) -> [String: Double] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var counts: [String: Double] = [:]
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let token = String(text[range]).lowercased()
                .trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))
            if token.count >= 2,
               token.rangeOfCharacter(from: .alphanumerics) != nil,
               !stopWords.contains(token) {
                counts[token, default: 0] += 1
            }
            return true
        }
        return counts.mapValues { 1 + log($0) }
    }

    private static let stopWords: Set<String> = [
        "the", "and", "for", "with", "from", "that", "this", "are", "was", "were", "have", "has",
        "into", "file", "document", "page", "http", "https", "com", "www", "model", "article",
        "chapter", "section", "part", "content", "type", "role", "message", "response", "question",
        "export", "scan", "scanned", "img", "image",
        "author", "unknown", "final", "draft", "copyright", "footer", "header", "generated",
        "answer", "user", "assistant", "conversation", "because", "about", "which", "their", "there",
        "的", "了", "和", "与", "及", "是", "在", "为", "对", "将", "中", "有", "一个", "文件",
        "文档", "内容", "问题", "回答", "用户", "可以", "这个", "进行", "需要", "我们", "认为"
    ]
}

/// Appends and confirmed removals preserve unaffected edges. Reordering
/// or replacing content rebuilds the suffix from the first differing input.
final class RelationshipGraphCache {
    typealias Edge = (left: Int, right: Int, relation: DocumentRelationship)
    private struct Node {
        let source: URL
        let content: ExtractedContent?
        let features: DocumentRelationshipEngine.Features?

        func matches(_ url: URL, _ value: ExtractedContent?) -> Bool {
            source == url && content?.text == value?.text
                && content?.summary == value?.summary && content?.entities == value?.entities
        }
    }
    private var nodes: [Node] = []
    private var edges: [Edge] = []
    private(set) var comparisons = 0

    func discard(from source: URL) {
        guard let index = nodes.firstIndex(where: { $0.source == source }) else { return }
        nodes.remove(at: index)
        edges = edges.compactMap { edge in
            guard edge.left != index, edge.right != index else { return nil }
            let left = edge.left > index ? edge.left - 1 : edge.left
            let right = edge.right > index ? edge.right - 1 : edge.right
            return (left, right, edge.relation)
        }
    }

    private func discardSuffix(from index: Int) {
        nodes.removeLast(nodes.count - index)
        edges.removeAll { $0.right >= index }
    }

    func update(_ suggestions: [FileSuggestion], contents: [String: ExtractedContent]) -> [Edge] {
        var prefix = 0
        for suggestion in suggestions.prefix(nodes.count) {
            let content = contents[suggestion.source.standardizedFileURL.path]
            guard nodes[prefix].matches(suggestion.source, content) else { break }
            prefix += 1
        }
        if prefix < nodes.count {
            discardSuffix(from: prefix)
        }
        for suggestion in suggestions.dropFirst(prefix) {
            let source = suggestion.source
            let content = contents[source.standardizedFileURL.path]
            let features = content.map { DocumentRelationshipEngine.Features(url: source, content: $0) }
            if let features {
                for (left, node) in nodes.enumerated() {
                    guard let prior = node.features else { continue }
                    comparisons += 1
                    if let relation = DocumentRelationshipEngine.compare(prior, features) {
                        edges.append((left, nodes.count, relation))
                    }
                }
            }
            nodes.append(Node(source: source, content: content, features: features))
        }
        return edges
    }
}

enum RelatedFileConsensus {
    static func consolidate(
        _ suggestions: [FileSuggestion],
        contents: [String: ExtractedContent],
        roots: [URL],
        cache: RelationshipGraphCache = RelationshipGraphCache()
    ) -> [FileSuggestion] {
        guard let root = roots.first?.standardizedFileURL else { return suggestions }
        let edges = cache.update(suggestions, contents: contents)
        guard !edges.isEmpty else { return suggestions }
        var result = suggestions

        func components(for selected: [(left: Int, right: Int)]) -> [[Int]] {
            var adjacency: [Int: Set<Int>] = [:]
            for edge in selected {
                adjacency[edge.left, default: []].insert(edge.right)
                adjacency[edge.right, default: []].insert(edge.left)
            }
            var groups: [[Int]] = []
            var visited = Set<Int>()
            for start in adjacency.keys where !visited.contains(start) {
                var queue = [start]
                var component: [Int] = []
                while let current = queue.popLast() {
                    guard visited.insert(current).inserted else { continue }
                    component.append(current)
                    queue.append(contentsOf: adjacency[current, default: []])
                }
                groups.append(component)
            }
            return groups
        }

        func apply(component: [Int], folderName: String, edgeKind: String) {
            let target = root.appendingPathComponent(folderName, isDirectory: true)
            let exists = FileManager.default.fileExists(atPath: target.path)
            let peerNames = component.map { result[$0].source.deletingPathExtension().lastPathComponent }
            for index in component {
                let original = result[index]
                if original.finalDestinationFolder.standardizedFileURL == target,
                   original.reason.contains("文件关系图（\(edgeKind)）"),
                   original.reason.contains("“\(folderName)”") {
                    continue
                }
                let name = original.source.deletingPathExtension().lastPathComponent
                let otherNames = peerNames.lazy.filter { $0 != name }
                result[index] = FileSuggestion(
                    id: original.id,
                    source: original.source,
                    destinationFolder: exists ? target : root,
                    proposedFolderName: exists ? "" : folderName,
                    reason: "文件关系图（\(edgeKind)）：与“\(otherNames.prefix(3).joined(separator: "、"))”形成高置信同主题组，建议共同归入“\(folderName)”。原判断：\(original.reason)",
                    summary: original.summary,
                    confidence: max(0.84, original.confidence),
                    createsFolder: !exists,
                    detectedAt: original.detectedAt,
                    proposedFileName: original.proposedFileName
                )
            }
        }

        // Never let a generic similarity edge bridge an unrelated file into a
        // named project. Topic labels propagate only through edges carrying
        // the exact same structured signature.
        var assigned = Set<Int>()
        let topics = Set(edges.compactMap { edge in
            edge.relation.score >= 0.80 ? edge.relation.topicName : nil
        })
        var namedGroups: [(topic: String, component: [Int], strength: Double)] = []
        for topic in topics {
            let topicEdges = edges.filter {
                $0.relation.topicName == topic && $0.relation.score >= 0.80
            }
            for component in components(for: topicEdges.map { ($0.left, $0.right) }) where component.count >= 2 {
                let nodeSet = Set(component)
                let scores = topicEdges.filter {
                    nodeSet.contains($0.left) && nodeSet.contains($0.right)
                }.map(\.relation.score)
                namedGroups.append((topic, component, scores.reduce(0, +) / Double(max(1, scores.count))))
            }
        }
        for group in namedGroups.sorted(by: {
            if $0.component.count != $1.component.count { return $0.component.count > $1.component.count }
            return $0.strength > $1.strength
        }) where Set(group.component).isDisjoint(with: assigned) {
            apply(component: group.component, folderName: group.topic, edgeKind: "结构化主题边")
            assigned.formUnion(group.component)
        }

        // Generic edges are useful for recurring personal themes but require
        // three mutually connected pending files and cannot touch a file that
        // has already joined a named project component.
        let genericEdges = edges.filter {
            $0.relation.topicName == nil
                && !assigned.contains($0.left) && !assigned.contains($0.right)
        }.map { ($0.left, $0.right) }
        for component in components(for: genericEdges) where component.count >= 3 {
            guard let folderName = reusableGenericName(component, result: result) else { continue }
            apply(component: component, folderName: folderName, edgeKind: "三文件以上普通相似边")
        }
        return result
    }

    private static func reusableGenericName(_ component: [Int], result: [FileSuggestion]) -> String? {
        let names = component.map { result[$0].proposedFolderName }.filter { !$0.isEmpty && $0 != "待整理" }
        let counts = Dictionary(grouping: names, by: { $0 }).mapValues(\.count)
        guard let winner = counts.max(by: { $0.value < $1.value }), winner.value >= 2 else { return nil }
        return winner.key
    }
}
