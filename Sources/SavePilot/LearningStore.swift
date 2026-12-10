import Foundation

final class LearningStore {
    struct Rule: Codable {
        var fileExtension: String
        var terms: [String]
        var destinationPath: String
        var approvals: Int
        var rejections: Int
        var updatedAt: Date

        init(fileExtension: String, terms: [String], destinationPath: String, approvals: Int, rejections: Int = 0, updatedAt: Date) {
            self.fileExtension = fileExtension
            self.terms = terms
            self.destinationPath = destinationPath
            self.approvals = approvals
            self.rejections = rejections
            self.updatedAt = updatedAt
        }

        private enum CodingKeys: String, CodingKey {
            case fileExtension, terms, destinationPath, approvals, rejections, updatedAt
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            fileExtension = try values.decode(String.self, forKey: .fileExtension)
            terms = try values.decode([String].self, forKey: .terms)
            destinationPath = try values.decode(String.self, forKey: .destinationPath)
            approvals = try values.decode(Int.self, forKey: .approvals)
            rejections = try values.decodeIfPresent(Int.self, forKey: .rejections) ?? 0
            updatedAt = try values.decode(Date.self, forKey: .updatedAt)
        }
    }

    struct NovelCluster: Codable {
        var topic: String
        var terms: [String]
        var sourcePaths: [String]
        var updatedAt: Date
    }

    struct Recommendation {
        let destination: URL
        let confidence: Double
        let evidence: String
        let approvals: Int
        let rejections: Int
        var matchesResearchProject = false
    }

    private struct TrainingKey: Hashable {
        let path: String
        let ext: String
    }

    private struct ApprovedExample {
        let terms: Set<String>
        let submission: ResearchSubmission?
    }

    struct TrainingEvent: Codable {
        let id: UUID
        let fileName: String
        let fileExtension: String
        let summary: String
        let terms: [String]
        let destinationPath: String
        let outcome: String
        let createdAt: Date
        let proposedFileName: String?
        let approvedFileName: String?
    }

    private struct TrainingBucket {
        var examples: [ApprovedExample]
        var byRuleTerms: [Set<String>: [ApprovedExample]] = [:]
    }

    private var approvedExamples: [TrainingKey: TrainingBucket] = [:]
    private var rules: [Rule]
    private var novelClusters: [NovelCluster]
    private var trainingEvents: [TrainingEvent]
    private let defaults: UserDefaults
    private let key = "learningRules.v2"
    private let legacyKey = "learningRules.v1"
    private let clusterKey = "novelThemeClusters.v3"
    private let eventKey = "personalTrainingEvents.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let loadedEvents: [TrainingEvent]
        if let data = defaults.data(forKey: eventKey),
           let decoded = try? JSONDecoder().decode([TrainingEvent].self, from: data) {
            loadedEvents = decoded
        } else {
            loadedEvents = []
        }
        trainingEvents = loadedEvents

        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([Rule].self, from: data) {
            rules = decoded
        } else if !loadedEvents.isEmpty {
            // v1 merged every approved file of the same extension and target
            // into one ever-growing bag of terms. Rebuild from the immutable
            // training log into multiple topic clusters instead.
            rules = Self.rebuildRules(from: loadedEvents)
            defaults.set(try? JSONEncoder().encode(rules), forKey: key)
        } else if let data = defaults.data(forKey: legacyKey),
                  let decoded = try? JSONDecoder().decode([Rule].self, from: data) {
            rules = decoded
        } else {
            rules = []
        }
        if let data = defaults.data(forKey: clusterKey),
           let decoded = try? JSONDecoder().decode([NovelCluster].self, from: data) {
            novelClusters = decoded
        } else {
            novelClusters = []
        }
    }

    var summary: String {
        let approvals = rules.reduce(0) { $0 + $1.approvals }
        let rejections = rules.reduce(0) { $0 + $1.rejections }
        let namingCorrections = trainingEvents.filter {
            guard let approved = $0.approvedFileName else { return false }
            return approved != $0.fileName
        }.count
        return "已积累 \(trainingEvents.count) 条个人训练样本（\(approvals) 次确认、\(rejections) 次纠正/拒绝、\(namingCorrections) 次命名样本），形成 \(rules.count) 条本地记忆"
    }

    var preferredFileNameSeparator: String {
        var counts = ["_": 0, " - ": 0, "-": 0, " ": 0]
        for event in trainingEvents {
            guard let name = event.approvedFileName,
                  name != event.fileName
            else { continue }
            let base = URL(fileURLWithPath: name).deletingPathExtension().lastPathComponent
            if base.contains("_") { counts["_", default: 0] += 1 }
            else if base.contains(" - ") { counts[" - ", default: 0] += 1 }
            else if base.contains("-") { counts["-", default: 0] += 1 }
            else if base.contains(" ") { counts[" ", default: 0] += 1 }
        }
        let winner = counts.max { lhs, rhs in lhs.value < rhs.value }
        return (winner?.value ?? 0) >= 2 ? winner!.key : "_"
    }

    func recommendation(for source: URL, content: ExtractedContent, roots: [URL]) -> Recommendation? {
        guard !rules.isEmpty else { return nil }
        let terms = queryTerms(source: source, content: content)
        let ext = source.pathExtension.lowercased()
        let submission = ResearchSubmission(source: source, text: content.text.isEmpty ? content.summary : content.text)
        let candidates = rules.compactMap { rule -> (rule: Rule, score: Double, projectMatch: Bool)? in
            guard rule.approvals > rule.rejections else { return nil }
            let destination = URL(fileURLWithPath: rule.destinationPath, isDirectory: true).standardizedFileURL
            guard FileManager.default.fileExists(atPath: destination.path),
                  roots.contains(where: { root in
                      let rootPath = root.standardizedFileURL.path
                      return destination.path == rootPath || destination.path.hasPrefix(rootPath + "/")
                  }),
                  let evidence = similarity(to: rule, terms: terms, submission: submission)
            else { return nil }
            let extensionBonus = !ext.isEmpty && ext == rule.fileExtension ? 0.055 : 0
            let approvalBonus = min(0.16, log1p(Double(rule.approvals)) * 0.055)
            let rejectionPenalty = negativePenalty(
                for: terms,
                destinationPath: rule.destinationPath,
                fileExtension: ext
            )
            return (rule, evidence.score + extensionBonus + approvalBonus - rejectionPenalty, evidence.projectMatch)
        }.sorted { $0.score > $1.score }
        let projectMatches = candidates.filter(\.projectMatch)
        let eligible = projectMatches.isEmpty ? candidates : projectMatches
        guard let best = eligible.first, best.score >= 0.24 else { return nil }
        let runnerUp = eligible.dropFirst().first { $0.rule.destinationPath != best.rule.destinationPath }
        let margin = best.score - (runnerUp?.score ?? 0)
        guard margin >= 0.055 || (!best.projectMatch && best.rule.approvals >= 3 && best.score >= 0.42) else { return nil }
        let confidence = min(0.97, 0.57 + best.score * 0.31 + margin * 0.20)
        return Recommendation(
            destination: URL(fileURLWithPath: best.rule.destinationPath, isDirectory: true),
            confidence: confidence,
            evidence: "检索到 \(best.rule.approvals) 次相似归档记忆，且领先其他记忆 \(Int(margin * 100)) 分",
            approvals: best.rule.approvals,
            rejections: best.rule.rejections,
            matchesResearchProject: best.projectMatch
        )
    }

    private func similarity(to rule: Rule, terms: Set<String>, submission: ResearchSubmission?) -> (score: Double, projectMatch: Bool)? {
        let stored = Set(rule.terms.filter(Self.isMeaningful))
        let lexicalRule = Self.lexical(terms, stored)
        guard lexicalRule != nil || submission != nil else { return nil }
        let supporting = examples(for: rule, terms: stored)
        guard !supporting.isEmpty else {
            // Some older rules predate the retained event log. Keep their genuine terms and counts.
            return lexicalRule.map { ($0, false) }
        }
        return supporting.compactMap { example -> (score: Double, projectMatch: Bool)? in
            let lexical = Self.lexical(terms, example.terms)
            guard let prior = example.submission else { return lexical.map { ($0, false) } }
            guard let submission else { return nil }
            let previousIdentity = prior.identityTerms.filter(Self.isMeaningful)
            let currentIdentity = submission.identityTerms.filter(Self.isMeaningful)
            if !currentIdentity.isDisjoint(with: previousIdentity) {
                return (max(0.64, lexical ?? 0), true)
            }
            // Unnamed submissions need distinctive overlap with an individual confirmed document.
            guard previousIdentity.isEmpty, currentIdentity.isEmpty,
                  terms.intersection(example.terms).count >= 4, Self.jaccard(terms, example.terms) >= 0.55
            else { return nil }
            return lexical.map { ($0, false) }
        }.max {
            if $0.projectMatch != $1.projectMatch { return !$0.projectMatch }
            return $0.score < $1.score
        }
    }

    private func examples(for rule: Rule, terms: Set<String>) -> [ApprovedExample] {
        let key = TrainingKey(path: rule.destinationPath, ext: rule.fileExtension)
        if let matches = approvedExamples[key]?.byRuleTerms[terms] { return matches }
        if approvedExamples[key] == nil {
            let examples = trainingEvents.compactMap { event -> ApprovedExample? in
                guard event.outcome == "approved", event.destinationPath == key.path, event.fileExtension == key.ext else { return nil }
                let source = URL(fileURLWithPath: event.fileName)
                // Older extractors appended this footer after whitespace-normalizing the author's text.
                let body = event.summary.components(separatedBy: "\n技术信号：").first ?? event.summary
                return ApprovedExample(
                    terms: tokenSet("\(source.deletingPathExtension().lastPathComponent) \(body)"),
                    submission: ResearchSubmission(source: source, text: body)
                )
            }
            approvedExamples[key] = TrainingBucket(examples: examples)
        }
        let matches = (approvedExamples[key]?.examples ?? []).filter { Self.jaccard(terms, $0.terms) >= 0.18 }
        approvedExamples[key]?.byRuleTerms[terms] = matches
        return matches
    }

    private static func lexical(_ query: Set<String>, _ stored: Set<String>) -> Double? {
        let shared = query.intersection(stored).count
        guard shared >= 2 else { return nil }
        return 0.72 * Double(shared) / Double(query.count) + 0.28 * Double(shared) / Double(stored.count)
    }

    func record(
        source: URL,
        summary: String,
        destination: URL,
        proposedFileName: String? = nil,
        approvedFileName: String? = nil
    ) {
        let terms = tokenSet("\(source.deletingPathExtension().lastPathComponent) \(summary)")
        updateRule(
            fileExtension: source.pathExtension.lowercased(),
            terms: terms,
            destinationPath: destination.standardizedFileURL.path,
            approved: true,
            at: Date()
        )
        persistRules()
        appendTrainingEvent(
            source: source,
            summary: summary,
            destination: destination,
            outcome: "approved",
            proposedFileName: proposedFileName,
            approvedFileName: approvedFileName
        )
    }

    func recordRejection(source: URL, summary: String, destination: URL) {
        let terms = tokenSet("\(source.deletingPathExtension().lastPathComponent) \(summary)")
        updateRule(
            fileExtension: source.pathExtension.lowercased(),
            terms: terms,
            destinationPath: destination.standardizedFileURL.path,
            approved: false,
            at: Date()
        )
        persistRules()
        appendTrainingEvent(source: source, summary: summary, destination: destination, outcome: "rejected")
    }

    /// A new folder becomes eligible only after three distinct files with a
    /// similar topic have accumulated. One unfamiliar file can never create a
    /// one-off directory.
    func observeNovelTheme(source: URL, content: ExtractedContent, topic: String) -> Bool {
        guard topic != "待整理" else { return false }
        let terms = queryTerms(source: source, content: content)
        let sourcePath = source.standardizedFileURL.path
        let index = novelClusters.indices.max { lhs, rhs in
            clusterSimilarity(novelClusters[lhs], topic: topic, terms: terms)
                < clusterSimilarity(novelClusters[rhs], topic: topic, terms: terms)
        }
        if let index, clusterSimilarity(novelClusters[index], topic: topic, terms: terms) >= 0.28 {
            novelClusters[index].terms = Array(Set(novelClusters[index].terms).union(terms).prefix(120))
            if !novelClusters[index].sourcePaths.contains(sourcePath) {
                novelClusters[index].sourcePaths.append(sourcePath)
            }
            novelClusters[index].sourcePaths = Array(novelClusters[index].sourcePaths.suffix(20))
            novelClusters[index].updatedAt = Date()
            persistClusters()
            return novelClusters[index].sourcePaths.count >= 3
        }
        novelClusters.append(NovelCluster(
            topic: topic,
            terms: Array(terms.prefix(80)),
            sourcePaths: [sourcePath],
            updatedAt: Date()
        ))
        novelClusters = Array(novelClusters.sorted { $0.updatedAt > $1.updatedAt }.prefix(100))
        persistClusters()
        return false
    }

    func reset() {
        rules.removeAll()
        novelClusters.removeAll()
        trainingEvents.removeAll()
        approvedExamples.removeAll()
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: legacyKey)
        defaults.removeObject(forKey: clusterKey)
        defaults.removeObject(forKey: eventKey)
    }

    private func queryTerms(source: URL, content: ExtractedContent) -> Set<String> {
        tokenSet("\(source.deletingPathExtension().lastPathComponent) \(content.summary) \(content.entities.joined(separator: " "))")
    }

    private func clusterSimilarity(_ cluster: NovelCluster, topic: String, terms: Set<String>) -> Double {
        guard cluster.topic == topic else { return 0 }
        let known = Set(cluster.terms)
        let union = max(1, terms.union(known).count)
        return 0.55 + 0.45 * Double(terms.intersection(known).count) / Double(union)
    }

    private func updateRule(
        fileExtension: String,
        terms: Set<String>,
        destinationPath: String,
        approved: Bool,
        at date: Date
    ) {
        let eligible = rules.indices.filter {
            rules[$0].fileExtension == fileExtension && rules[$0].destinationPath == destinationPath
        }
        let ranked = eligible.map { index in
            (index, Self.jaccard(terms, Set(rules[index].terms.filter(Self.isMeaningful))))
        }.sorted { $0.1 > $1.1 }
        let threshold = approved ? 0.18 : 0.12
        if let best = ranked.first, best.1 >= threshold {
            let index = best.0
            rules[index].terms = Array(Set(rules[index].terms.filter(Self.isMeaningful)).union(terms).prefix(100))
            if approved {
                rules[index].approvals += 1
                rules[index].rejections = max(0, rules[index].rejections - 1)
            } else {
                rules[index].rejections += 1
            }
            rules[index].updatedAt = date
        } else {
            rules.append(Rule(
                fileExtension: fileExtension,
                terms: Array(terms.prefix(100)),
                destinationPath: destinationPath,
                approvals: approved ? 1 : 0,
                rejections: approved ? 0 : 1,
                updatedAt: date
            ))
        }
    }

    private func negativePenalty(for terms: Set<String>, destinationPath: String, fileExtension: String) -> Double {
        rules.filter {
            $0.destinationPath == destinationPath
                && $0.fileExtension == fileExtension
                && $0.rejections > 0
        }.reduce(0.0) { penalty, rule in
            let similarity = Self.jaccard(terms, Set(rule.terms.filter(Self.isMeaningful)))
            guard similarity >= 0.12 else { return penalty }
            let strength = min(0.62, Double(rule.rejections) * 0.22)
            return max(penalty, similarity * strength)
        }
    }

    private static func rebuildRules(from events: [TrainingEvent]) -> [Rule] {
        var result: [Rule] = []
        for event in events.sorted(by: { $0.createdAt < $1.createdAt }) {
            let terms = Set(event.terms.filter(isMeaningful))
            let eligible = result.indices.filter {
                result[$0].fileExtension == event.fileExtension
                    && result[$0].destinationPath == event.destinationPath
            }
            let ranked = eligible.map { index in
                (index, jaccard(terms, Set(result[index].terms)))
            }.sorted { $0.1 > $1.1 }
            let approved = event.outcome == "approved"
            let threshold = approved ? 0.18 : 0.12
            if let best = ranked.first, best.1 >= threshold {
                let index = best.0
                result[index].terms = Array(Set(result[index].terms).union(terms).prefix(100))
                if approved { result[index].approvals += 1 } else { result[index].rejections += 1 }
                result[index].updatedAt = event.createdAt
            } else {
                result.append(Rule(
                    fileExtension: event.fileExtension,
                    terms: Array(terms.prefix(100)),
                    destinationPath: event.destinationPath,
                    approvals: approved ? 1 : 0,
                    rejections: approved ? 0 : 1,
                    updatedAt: event.createdAt
                ))
            }
        }
        return Array(result.sorted { $0.updatedAt > $1.updatedAt }.prefix(500))
    }

    private static func jaccard(_ lhs: Set<String>, _ rhs: Set<String>) -> Double {
        guard !lhs.isEmpty, !rhs.isEmpty else { return 0 }
        return Double(lhs.intersection(rhs).count) / Double(lhs.union(rhs).count)
    }

    private func persistRules() {
        rules = Array(rules.sorted { $0.updatedAt > $1.updatedAt }.prefix(500))
        defaults.set(try? JSONEncoder().encode(rules), forKey: key)
    }

    private func persistClusters() {
        defaults.set(try? JSONEncoder().encode(novelClusters), forKey: clusterKey)
    }

    private func appendTrainingEvent(
        source: URL,
        summary: String,
        destination: URL,
        outcome: String,
        proposedFileName: String? = nil,
        approvedFileName: String? = nil
    ) {
        let path = destination.standardizedFileURL.path
        approvedExamples[TrainingKey(path: path, ext: source.pathExtension.lowercased())] = nil
        if trainingEvents.count == 2_000, let oldest = trainingEvents.first {
            approvedExamples[TrainingKey(path: oldest.destinationPath, ext: oldest.fileExtension)] = nil
        }
        trainingEvents.append(TrainingEvent(
            id: UUID(),
            fileName: source.lastPathComponent,
            fileExtension: source.pathExtension.lowercased(),
            summary: String(summary.prefix(1_500)),
            terms: Array(tokenSet("\(source.deletingPathExtension().lastPathComponent) \(summary)").prefix(120)),
            destinationPath: destination.standardizedFileURL.path,
            outcome: outcome,
            createdAt: Date(),
            proposedFileName: proposedFileName,
            approvedFileName: approvedFileName
        ))
        trainingEvents = Array(trainingEvents.suffix(2_000))
        defaults.set(try? JSONEncoder().encode(trainingEvents), forKey: eventKey)
    }

    private static let stopWords: Set<String> = [
        "an", "and", "are", "as", "at", "be", "been", "by", "can", "for", "from", "has", "have", "in",
        "into", "is", "it", "its", "of", "on", "or", "our", "that", "the", "their", "these", "this",
        "those", "to", "was", "we", "were", "which", "will", "with", "you", "your",
        "copy", "document", "draft", "file", "files", "final", "finals", "full", "new", "page", "pages", "revision", "version",
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "md", "xml", "ocr", "office",
        "技术信号", "代表页分层抽样", "长文本分层抽样", "扫描件ocr", "spotlight索引", "可读文本", "正文",
        "markdown正文", "xml内容", "quick", "look预览分析",
        "文档", "文件", "副本", "最终", "草稿", "终稿", "最终版"
    ]

    private static func isMeaningful(_ term: String) -> Bool {
        guard term.count >= 2, !stopWords.contains(term), term.contains(where: \.isLetter) else { return false }
        if term.hasSuffix("页"), term.drop(while: { $0 == "第" }).dropLast().allSatisfy(\.isNumber) { return false }
        for prefix in ["v", "rev", "page"] where term.hasPrefix(prefix) {
            if term.dropFirst(prefix.count).allSatisfy(\.isNumber) { return false }
        }
        return true
    }

    private func tokenSet(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter(Self.isMeaningful))
    }
}
