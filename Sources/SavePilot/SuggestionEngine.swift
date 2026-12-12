import Foundation
import NaturalLanguage

struct StrongContentIntent: Sendable {
    let folderName: String
    let confidence: Double
    let evidence: [String]
}

struct SuggestionEngine {
    struct Category: Sendable {
        let folder: String
        let aliases: [String]
        let keywords: [String]

        var description: String { ([folder] + aliases + keywords).joined(separator: " ") }
    }

    private static let categories: [Category] = [
        .init(folder: "敏感资料", aliases: ["credentials", "secrets", "private credentials", "凭证", "密码", "密钥"], keywords: ["password", "access token", "session token", "api key", "client secret", "authorization", "密码", "令牌", "密钥", "凭证"]),
        .init(folder: "工作", aliases: ["work", "business", "office", "interview", "resume", "cv", "项目", "客户", "面试", "简历"], keywords: ["project", "meeting", "report", "proposal", "client", "interview", "resume", "工作", "会议", "报告", "方案", "客户", "面试", "简历"]),
        .init(folder: "财务", aliases: ["finance", "financial", "money", "bank", "portfolio", "税务", "金融", "投资"], keywords: ["bank", "statement", "tax", "budget", "finance", "financial", "invoice", "portfolio", "investment", "stock", "bond", "银行", "税", "预算", "账单", "发票", "金融", "投资", "股票", "债券", "资产配置"]),
        .init(folder: "收据", aliases: ["receipts", "receipt", "报销"], keywords: ["receipt", "purchase", "order", "paid", "total", "收据", "小票", "订单", "付款", "报销"]),
        .init(folder: "合同与法律", aliases: ["legal", "contracts", "contract"], keywords: ["agreement", "contract", "legal", "terms", "signature", "合同", "协议", "法律", "签署"]),
        .init(folder: "历史", aliases: ["history", "historical", "world history", "global history", "世界史", "通史"], keywords: ["history", "historical", "civilization", "empire", "ancient", "modern history", "历史", "世界史", "全球史", "通史", "文明", "帝国", "古代史", "近代史"]),
        .init(folder: "学习", aliases: ["study", "school", "education", "research", "course", "homework", "hw", "textbook", "physics", "课程", "教材"], keywords: ["course", "lecture", "homework", "textbook", "physics", "research", "学习", "课程", "作业", "论文", "研究", "教材"]),
        .init(folder: "医疗", aliases: ["health", "medical"], keywords: ["medical", "health", "hospital", "prescription", "diagnosis", "医疗", "健康", "医院", "处方", "诊断"]),
        .init(folder: "旅行", aliases: ["travel", "trip"], keywords: ["flight", "hotel", "booking", "itinerary", "visa", "旅行", "航班", "酒店", "预订", "签证"]),
        .init(folder: "截图", aliases: ["screenshots", "screenshot"], keywords: ["screenshot", "screen shot", "截屏", "截图"]),
        .init(folder: "图片", aliases: ["images", "photos", "pictures", "photo"], keywords: ["image", "photo", "portrait", "camera", "图片", "照片", "相机"]),
        .init(folder: "代码", aliases: ["code", "development", "dev", "source"], keywords: ["function", "class", "import", "repository", "source code", "代码", "开发", "函数"]),
        .init(folder: "安装包", aliases: ["installers", "installer", "setup"], keywords: ["installer", "installation", "setup", "安装包", "安装程序"]),
        .init(folder: "压缩包", aliases: ["archives", "archive", "compressed"], keywords: ["zip", "archive", "compressed", "压缩", "归档"]),
        .init(folder: "音视频", aliases: ["media", "video", "audio", "music"], keywords: ["video", "audio", "music", "recording", "视频", "音频", "音乐", "录音"]),
        .init(folder: "个人", aliases: ["personal", "family"], keywords: ["personal", "family", "private", "个人", "家庭", "私人"]),
        .init(folder: "待整理", aliases: ["inbox", "unsorted", "review"], keywords: [])
    ]

    private static let contentCategories = categories.dropLast().filter {
        !["截图", "图片", "代码", "安装包", "压缩包", "音视频"].contains($0.folder)
    }

    /// The live queue consults the same document for memory, topic creation
    /// and final routing. Keep these results local to one file and profile.
    struct Analysis: Sendable {
        let academic: AcademicSubjectMatch?
        let intent: StrongContentIntent?
        let strongTitle: String?
        let submission: ResearchSubmission?
        let stableFolder: String?
        fileprivate let category: Category
        fileprivate let evidence: Signals

        var topic: String { intent?.folderName ?? academic?.folderName ?? category.folder }
    }

    func analyze(source: URL, content: ExtractedContent, profile: UserProfileSnapshot? = nil) -> Analysis {
        let academic = specificTopicMatch(for: source, content: content, profile: profile)
        let intent = strongContentIntent(for: source, content: content)
        let title = strongTitleCategoryName(for: source)
        let submission = intent == nil ? ResearchSubmission(source: source, text: content.text) : nil
        let evidence = Signals("\(source.lastPathComponent) \(content.text)")
        // A submission bypasses generic category scoring and new-folder creation.
        let category = intent.flatMap { intent in
            Self.categories.first { $0.folder == intent.folderName }
        } ?? (submission == nil ? bestCategory(for: source, evidence: evidence, strongTitle: title) : Self.categories.last!)
        let stableFolder = submission == nil ? stableNewFolderName(
            for: source, content: content, intent: intent, strongTitle: title, academic: academic
        ) : nil
        return Analysis(academic: academic, intent: intent, strongTitle: title, submission: submission,
                        stableFolder: stableFolder, category: category, evidence: evidence)
    }

    func suggest(
        for source: URL,
        content: ExtractedContent,
        roots: [URL],
        excludingFolders: Set<String> = [],
        allowCreatingFolder: Bool = false,
        profile: UserProfileSnapshot? = nil,
        analysis: Analysis? = nil
    ) -> FileSuggestion {
        let analysis = analysis ?? analyze(source: source, content: content, profile: profile)
        // Folder-name routing uses the filename only. Automatically extracted
        // entities are intentionally excluded: generic entities such as
        // “model”, “article” or “student” caused unrelated template folders to
        // win with misleading confidence.
        let retrievalEvidence = source.deletingPathExtension().lastPathComponent.lowercased()
        let contentIntent = analysis.intent
        let existingFolders = discoverFolders(in: roots, excludingFolders: excludingFolders)
        if let submission = analysis.submission {
            let folder = submission.matchingFolder(in: existingFolders)
            let reason = folder.map { "识别为项目研究交付件，文件名中的项目标识与已有目录“\($0.lastPathComponent)”相符。" }
                ?? "识别为项目研究交付件，尚无唯一匹配的项目目录。建议暂时保留原位，可手动指定归档位置。"
            return FileSuggestion(id: UUID(), source: source,
                                  destinationFolder: folder ?? source.deletingLastPathComponent(), proposedFolderName: "",
                                  reason: reason, summary: content.summary, confidence: folder == nil ? 0.5 : 0.85,
                                  createsFolder: false, detectedAt: Date())
        }
        let category = analysis.category
        let academic = contentIntent == nil && (analysis.strongTitle == nil || analysis.strongTitle == "学习")
            ? analysis.academic : nil
        // An identifiable document purpose (such as a receipt for course books)
        // constrains both the category and eligible fallback destinations.
        let eligibleFolders = existingFolders.filter { folder in
            if let contentIntent { return self.destination(folder, matchesCategoryNamed: contentIntent.folderName) }
            let name = folder.lastPathComponent.lowercased()
            if academic?.folderName != "地理", AcademicSubjectClassifier.folderLabel(name, matchesSubject: "地理") {
                // A filename such as "geography-maintenance" can name a mapping
                // service. The academic destination needs coursework evidence.
                return false
            }
            // An unqualified study inbox should not absorb a well-supported
            // specific subject when the user can review a new subject folder.
            return academic == nil || !allowCreatingFolder || !Self.generalStudyFolders.contains(name)
        }
        let existing: URL?
        if academic?.folderName == "地理" {
            // The lexical fallback would select a course solely because its
            // name shares "geography" with every other course on this list.
            existing = AcademicSubjectClassifier.geographyDestination(
                in: eligibleFolders, title: retrievalEvidence, body: content.text
            )
        } else {
            existing = bestAcademicFolder(match: academic, folders: eligibleFolders)
                ?? bestExistingFolder(category: category, evidence: retrievalEvidence, folders: eligibleFolders, sourceExtension: source.pathExtension.lowercased())
        }

        let proposedTopic = academic?.folderName ?? category.folder
        let createsFolder = existing == nil && allowCreatingFolder && proposedTopic != "待整理"
        let destination = existing
            ?? (createsFolder ? roots.first?.standardizedFileURL : nil)
            ?? bestInbox(in: existingFolders)
            ?? source.deletingLastPathComponent()
        let folderName = createsFolder ? proposedTopic : ""
        let reason: String
        if let existing {
            if let academic {
                reason = "识别为“学习 › \(academic.folderName)”，并与现有文件夹“\(existing.lastPathComponent)”匹配（证据：\(academic.evidence.joined(separator: "、"))）"
            } else {
                reason = "内容与现有文件夹“\(existing.lastPathComponent)”最匹配（\(content.kind)）"
            }
        } else if createsFolder {
            if let academic {
                reason = "层级识别为“学习 › \(academic.folderName)”，建议新建学科文件夹“\(academic.folderName)”（证据：\(academic.evidence.joined(separator: "、"))）"
            } else {
                reason = "没有找到足够匹配的现有目录，建议新建“\(category.folder)”（\(content.kind)）"
            }
        } else if destination.standardizedFileURL.path != source.deletingLastPathComponent().standardizedFileURL.path {
            reason = "主题匹配证据有限，建议暂存到已有的“\(destination.lastPathComponent)”目录（\(content.kind)）"
        } else {
            reason = "现有目录中没有足够可靠的匹配，建议暂时保留原位；可直接修改目标路径来教会我（\(content.kind)）"
        }

        let confidence = confidenceFor(
            category: category, evidence: analysis.evidence, matchedExisting: existing != nil,
            minimum: max(contentIntent?.confidence ?? 0, academic?.confidence ?? 0)
        )
        return FileSuggestion(
            id: UUID(),
            source: source,
            destinationFolder: destination,
            proposedFolderName: folderName,
            reason: reason,
            summary: content.summary,
            confidence: confidence,
            createsFolder: createsFolder,
            detectedAt: Date()
        )
    }

    func topicName(for source: URL, content: ExtractedContent, profile: UserProfileSnapshot? = nil) -> String {
        if let intent = strongContentIntent(for: source, content: content) {
            return intent.folderName
        }
        if let academic = AcademicSubjectClassifier.classify(source: source, content: content, profile: profile) {
            return academic.folderName
        }
        return bestCategory(for: source, evidence: Signals("\(source.lastPathComponent) \(content.text)"),
                            strongTitle: strongTitleCategoryName(for: source)).folder
    }

    func specificTopicMatch(
        for source: URL,
        content: ExtractedContent,
        profile: UserProfileSnapshot? = nil
    ) -> AcademicSubjectMatch? {
        AcademicSubjectClassifier.classify(source: source, content: content, profile: profile)
    }

    func strongTitleCategoryName(for source: URL) -> String? {
        let title = source.deletingPathExtension().lastPathComponent.lowercased()
        if isHomeworkTitle(title) { return "学习" }
        let titleSignals = Signals(title)
        let matches = Self.contentCategories.compactMap { category -> (Category, Int)? in
            let count = directTitleSignals(for: category).filter { titleSignals.contains($0) }.count
            return count > 0 ? (category, count) : nil
        }.sorted { $0.1 > $1.1 }
        guard let best = matches.first,
              matches.dropFirst().first?.1 != best.1
        else { return nil }
        return best.0.folder
    }

    func destination(_ destination: URL, matchesCategoryNamed name: String) -> Bool {
        let academicAliases = AcademicSubjectClassifier.aliases(for: name)
        if !academicAliases.isEmpty {
            return destination.pathComponents.suffix(2).contains { component in
                AcademicSubjectClassifier.folderLabel(component, matchesSubject: name)
            }
        }
        guard let category = Self.categories.first(where: { $0.folder == name }) else { return false }
        return destination.pathComponents.suffix(2).contains { component in
            let normalized = component.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if category.folder.contains(where: { !$0.isASCII }),
               normalized.contains(category.folder.lowercased()) {
                return true
            }
            return category.aliases.contains { normalized == $0.lowercased() }
        }
    }

    func destinationConflictsWithAcademicTopic(
        _ destination: URL,
        match: AcademicSubjectMatch
    ) -> Bool {
        guard match.confidence >= 0.90,
              let destinationTopic = AcademicSubjectClassifier.classify(
                title: destination.lastPathComponent,
                body: ""
              )
        else { return false }
        return destinationTopic.folderName != match.folderName
    }

    func acceptsPersonalMemory(
        _ recommendation: LearningStore.Recommendation,
        academicMatch: AcademicSubjectMatch?,
        contentIntent: StrongContentIntent? = nil
    ) -> Bool {
        guard recommendation.approvals > recommendation.rejections else { return false }
        if let contentIntent {
            return destination(recommendation.destination, matchesCategoryNamed: contentIntent.folderName)
        }
        guard let academicMatch, academicMatch.confidence >= 0.82 else {
            return true
        }
        // A single confirmation is useful training evidence, not authority to
        // contradict the current file. Repeated memories also remain subject
        // to a hard semantic boundary.
        if destinationConflictsWithAcademicTopic(recommendation.destination, match: academicMatch) {
            return false
        }
        if recommendation.approvals < 2 {
            return destination(recommendation.destination, matchesCategoryNamed: academicMatch.folderName)
        }
        return true
    }

    func strongContentIntent(for source: URL, content: ExtractedContent) -> StrongContentIntent? {
        if content.signals.contains("敏感凭证值已隐藏") {
            return StrongContentIntent(
                folderName: "敏感资料", confidence: 0.99,
                evidence: ["检测到已脱敏的账号凭证或会话令牌"]
            )
        }
        let evidence = Signals("\(content.summary) \(String(content.text.prefix(8_000)))")
        let descriptors: [(folder: String, terms: [String], minimum: Int)] = [
            ("合同与法律", ["agreement", "contract", "parties", "signature", "legal terms", "合同", "协议", "签署", "当事人"], 3),
            ("医疗", ["diagnosis", "patient", "hospital", "prescription", "medical record", "诊断", "患者", "医院", "处方", "病历"], 3),
            ("收据", ["receipt", "purchase", "paid", "amount", "merchant", "收据", "小票", "已付", "商户"], 3),
            ("旅行", ["itinerary", "flight", "hotel", "booking", "visa", "行程", "航班", "酒店", "预订", "签证"], 4)
        ]
        let ranked = descriptors.map { descriptor in
            (descriptor, descriptor.terms.filter { evidence.contains($0) })
        }.sorted { $0.1.count > $1.1.count }
        guard let best = ranked.first,
              best.1.count >= best.0.minimum,
              best.1.count > (ranked.dropFirst().first?.1.count ?? 0)
        else { return nil }
        return StrongContentIntent(
            folderName: best.0.folder,
            confidence: min(0.96, 0.78 + Double(best.1.count) * 0.04),
            evidence: Array(best.1.prefix(6))
        )
    }

    /// Returns a bounded, reusable category rather than a one-off folder named
    /// after the file. A title keyword is sufficient; otherwise the body needs
    /// at least two independent category signals. Format categories are stable
    /// by construction (for example, 安装包 or 音视频).
    func stableNewFolderName(
        for source: URL,
        content: ExtractedContent,
        profile: UserProfileSnapshot? = nil
    ) -> String? {
        stableNewFolderName(
            for: source, content: content,
            intent: strongContentIntent(for: source, content: content),
            strongTitle: strongTitleCategoryName(for: source),
            academic: specificTopicMatch(for: source, content: content, profile: profile)
        )
    }

    private func stableNewFolderName(
        for source: URL, content: ExtractedContent, intent: StrongContentIntent?,
        strongTitle: String?, academic: AcademicSubjectMatch?
    ) -> String? {
        if let intent { return intent.folderName }
        if let strongTitle, strongTitle != "学习" { return strongTitle }
        if let academic { return academic.folderName }
        let title = source.deletingPathExtension().lastPathComponent.lowercased()
        if isHomeworkTitle(title) { return "学习" }
        let evidence = Signals("\(source.lastPathComponent) \(content.summary) \(content.entities.joined(separator: " ")) \(String(content.text.prefix(4_000)))")
        let category = bestCategory(for: source, evidence: evidence, strongTitle: strongTitle, forCreation: true)
        guard category.folder != "待整理" else { return nil }

        let formatCategories: Set<String> = ["截图", "图片", "代码", "安装包", "压缩包", "音视频"]
        if formatCategories.contains(category.folder) { return category.folder }

        let titleSignals = Signals(title)
        if directTitleSignals(for: category).contains(where: { titleSignals.contains($0) }) {
            return category.folder
        }
        let bodyHits = Set(category.keywords.filter { evidence.contains($0) })
        let anchors = Self.strongAnchors[category.folder] ?? category.keywords
        let anchorHits = anchors.filter { evidence.contains($0) }
        let requiredHits = ["工作", "学习", "个人"].contains(category.folder) ? 3 : 2
        return bodyHits.count >= requiredHits && !anchorHits.isEmpty ? category.folder : nil
    }

    func isPlausibleModelDestination(source: URL, content: ExtractedContent, destination: URL) -> Bool {
        if destination.standardizedFileURL == source.deletingLastPathComponent().standardizedFileURL { return true }
        if let academic = AcademicSubjectClassifier.classify(source: source, content: content),
           self.destination(destination, matchesCategoryNamed: academic.folderName) {
            return true
        }
        let evidence = "\(source.lastPathComponent) \(content.summary) \(String(content.text.prefix(1_200)))".lowercased()
        let category = bestCategory(for: source, evidence: Signals(evidence), strongTitle: strongTitleCategoryName(for: source))
        if folderNameMatches(category: category, folder: destination) { return true }

        let titleTerms = Self.tokens(source.deletingPathExtension().lastPathComponent).filter { $0.count >= 3 }
        let pathTerms = Self.tokens(destination.pathComponents.suffix(2).joined(separator: " "))
        if !titleTerms.intersection(pathTerms).isEmpty { return true }

        let target = destination.pathComponents.suffix(2).joined(separator: " ")
        return semanticSimilarity(evidence: String(evidence.prefix(420)), target: target) >= 0.64
    }

    private func bestCategory(
        for source: URL, evidence: Signals, strongTitle: String?, forCreation: Bool = false
    ) -> Category {
        let ext = source.pathExtension.lowercased()
        let forced: String?
        switch ext {
        case "png", "jpg", "jpeg", "heic", "tiff", "bmp", "webp":
            forced = source.lastPathComponent.lowercased().contains("screen") || source.lastPathComponent.contains("截") ? "截图" : "图片"
        case "zip", "rar", "7z", "tar", "gz": forced = "压缩包"
        case "dmg", "pkg", "iso": forced = "安装包"
        case "mp4", "mov", "mkv", "mp3", "wav", "m4a", "flac": forced = "音视频"
        case "swift", "py", "js", "ts", "go", "rs", "java", "c", "cpp", "h", "hpp": forced = "代码"
        default: forced = nil
        }
        if let forced, let category = Self.categories.first(where: { $0.folder == forced }) {
            return category
        }

        let title = Signals(source.deletingPathExtension().lastPathComponent)
        if let strongTitle,
           let category = Self.categories.first(where: { $0.folder == strongTitle }) {
            return category
        }

        let keywordRanked = Self.contentCategories.map { category in
            (category, Double(score(category: category, evidence: evidence)))
        }.sorted { $0.1 > $1.1 }
        if let best = keywordRanked.first {
            let titleHasDirectSignal = directTitleSignals(for: best.0).contains {
                title.contains($0)
            }
            if best.1 >= 4 || (best.1 >= 2 && titleHasDirectSignal) { return best.0 }
        }

        // A new generic folder needs two keywords (already handled above)
        // or a direct title anchor. A semantic score cannot satisfy either.
        if forCreation, !Self.contentCategories.contains(where: { category in
            directTitleSignals(for: category).contains { title.contains($0) }
        }) { return Self.categories.last! }

        let semanticRanked = rankCategories(for: String(evidence.text.prefix(360)))
        guard let best = semanticRanked.first else { return Self.categories.last! }
        let second = semanticRanked.dropFirst().first?.1 ?? 0
        guard best.1 >= 0.64, best.1 - second >= 0.06 else {
            return Self.categories.last!
        }
        return best.0
    }

    private func score(category: Category, evidence: Signals) -> Int {
        category.keywords.reduce(0) { score, keyword in
            score + (evidence.contains(keyword) ? 2 : 0)
        }
    }

    private func bestExistingFolder(category: Category, evidence: String, folders: [URL], sourceExtension: String) -> URL? {
        let evidenceTokens = Self.tokens(evidence)
        let lexicalRanked = folders.map { folder -> (URL, Int) in
            let folderName = folder.lastPathComponent.lowercased()
            var value = 0
            let folderTokens = Self.tokens(folder.lastPathComponent)
            let folderOverlap = folderTokens.intersection(evidenceTokens).count
            let genericTechnical = isGenericTechnicalFolder(folder)
            if !genericTechnical {
                if folderName.contains(category.folder.lowercased()) { value += 8 }
                for alias in category.aliases where folderName == alias.lowercased() { value += 6 }
                value += folderOverlap * 6
            } else {
                // A folder called “images”, “data” or “output” belongs to its
                // parent project; it is never a global destination merely
                // because the incoming file is an image or data file.
                let contextTerms = Self.tokens(folder.pathComponents.suffix(2).joined(separator: " "))
                    .subtracting(folderTokens)
                let contextOverlap = contextTerms.intersection(evidenceTokens).count
                value += contextOverlap * 8
            }
            // Neither extension preferences nor resident filenames can
            // promote a folder with no lexical support to the threshold.
            guard value >= 4 || folderOverlap > 0 else { return (folder, value) }
            let sample = residentSample(in: folder)
            if folderOverlap > 0 {
                let names = sample.map { $0.deletingPathExtension().lastPathComponent + " " + $0.pathExtension }
                let overlap = Self.tokens(names.joined(separator: " ")).intersection(evidenceTokens).count
                if overlap >= 2 { value += overlap * 2 }
            }
            if sample.count >= 8, !sourceExtension.isEmpty {
                let files = sample.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
                if files.count >= 8, !files.contains(where: { $0.pathExtension.lowercased() == sourceExtension }) {
                    value -= 5
                }
            }
            return (folder, value)
        }.sorted { $0.1 > $1.1 }
        if let best = lexicalRanked.first, best.1 >= 4 { return best.0 }
        // Apple's generic sentence embeddings produced confident but plainly
        // wrong folder matches on short directory names. Existing-folder
        // retrieval therefore requires auditable lexical evidence here; an
        // enabled LLM may still refine the conservative result afterwards.
        return nil
    }

    private static let generalStudyFolders: Set<String> = ["学习", "学习资料", "课程", "study", "school", "education", "course", "courses"]

    private func bestAcademicFolder(match: AcademicSubjectMatch?, folders: [URL]) -> URL? {
        guard let match else { return nil }
        return folders
            .filter { AcademicSubjectClassifier.folderLabel($0.lastPathComponent, matchesSubject: match.folderName) }
            .sorted { $0.pathComponents.count < $1.pathComponents.count }
            .first
    }

    private func isGenericTechnicalFolder(_ folder: URL) -> Bool {
        let names: Set<String> = [
            "images", "image", "archive", "output", "out", "tmp", "temp", "docs", "doc", "content",
            "src", "source", "data", "results", "scripts", "tools", "backup", "backups",
            "附件", "补充材料"
        ]
        return names.contains(folder.lastPathComponent.lowercased())
    }

    private func folderNameMatches(category: Category, folder: URL) -> Bool {
        let name = folder.lastPathComponent.lowercased()
        return name.contains(category.folder.lowercased())
            || category.aliases.contains(where: { name.contains($0.lowercased()) })
    }

    private func bestInbox(in folders: [URL]) -> URL? {
        let names = ["待整理", "inbox", "unsorted", "review", "收件箱"]
        return folders.first { names.contains($0.lastPathComponent.lowercased()) }
    }

    /// A lightweight local RAG corpus: folder path plus the names of files that
    /// already live there. It lets a user's real filing structure outrank a
    /// generic category name without uploading any content.
    private func residentSample(in folder: URL) -> ArraySlice<URL> {
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        return children.prefix(80)
    }

    private func confidenceFor(category: Category, evidence: Signals, matchedExisting: Bool, minimum: Double) -> Double {
        let hits = category.keywords.filter { evidence.contains($0) }.count
        let bonus = matchedExisting ? 0.1 : 0
        // The entire semantic contribution is capped at 0.22.
        if hits == 0 && minimum >= 0.48 + 0.22 + bonus { return minimum }
        let semantic = hits == 0 ? semanticSimilarity(
            evidence: String(evidence.text.prefix(360)), target: category.description
        ) : 0
        return max(minimum, min(0.98, 0.48 + Double(hits) * 0.07 + semantic * 0.22 + bonus))
    }

    /// All built-in signals are normalized literals. Build one word set
    /// per evidence string, not one per English keyword being tested.
    fileprivate struct Signals: Sendable {
        let text: String
        let words: Set<String>
        private let utf8: Data

        init(_ value: String) {
            text = value.lowercased()
            words = SuggestionEngine.tokens(text)
            utf8 = Data(text.precomposedStringWithCanonicalMapping.utf8)
        }

        func contains(_ signal: String) -> Bool {
            guard signal.count >= 2 else { return false }
            if signal.utf8.contains(where: { $0 >= 128 || $0 == 32 }) {
                return utf8.range(of: Data(signal.utf8)) != nil
            }
            return words.contains(signal)
        }
    }

    private func isHomeworkTitle(_ title: String) -> Bool {
        let parts = title.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return parts.contains { token in
            if token == "hw" || token == "homework" { return true }
            guard token.hasPrefix("hw") else { return false }
            let suffix = token.dropFirst(2)
            return !suffix.isEmpty && suffix.allSatisfy { $0.isNumber }
        }
    }

    private func directTitleSignals(for category: Category) -> [String] {
        // A title is strong evidence only when it contains a category alias or
        // a high-specificity anchor. Broad words such as “statement”,
        // “report” and “order” need corroboration from the document body.
        Array(Set(category.aliases + (Self.strongAnchors[category.folder] ?? [])))
    }

    private static let strongAnchors: [String: [String]] = [
        "工作": ["client", "proposal", "meeting", "business", "interview", "resume", "客户", "方案", "会议", "工作", "面试", "简历"],
        "财务": ["finance", "financial", "bank", "tax", "invoice", "portfolio", "investment", "金融", "银行", "税", "发票", "投资"],
        "收据": ["receipt", "paid", "purchase", "报销", "收据", "小票", "付款"],
        "合同与法律": ["contract", "legal", "signature", "合同", "法律", "签署"],
        "历史": ["history", "historical", "civilization", "empire", "历史", "通史", "文明", "帝国"],
        "学习": ["course", "homework", "textbook", "research", "课程", "作业", "论文", "研究", "教材"],
        "医疗": ["medical", "hospital", "prescription", "diagnosis", "医疗", "医院", "处方", "诊断"],
        "旅行": ["flight", "hotel", "itinerary", "visa", "旅行", "航班", "酒店", "签证"],
        "个人": ["family", "personal", "家庭", "个人"]
    ]

    private func discoverFolders(in roots: [URL], excludingFolders: Set<String>) -> [URL] {
        var result: [URL] = []
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isHiddenKey]
        for root in roots where FileManager.default.fileExists(atPath: root.path) {
            var addedForRoot = 0
            if !isExcluded(root, exclusions: excludingFolders), !isGenericPersonalRoot(root) {
                result.append(root)
                addedForRoot += 1
            }
            guard let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            for case let url as URL in enumerator {
                if enumerator.level == 2 { enumerator.skipDescendants() }
                let values = try? url.resourceValues(forKeys: keys)
                if values?.isDirectory == true,
                   values?.isHidden != true,
                   !FolderMonitor.shouldIgnore(path: url.path),
                   !isExcluded(url, exclusions: excludingFolders) {
                    result.append(url)
                    addedForRoot += 1
                }
                if addedForRoot >= 160 { break }
            }
        }
        return result
    }

    private func isGenericPersonalRoot(_ url: URL) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        return ["Desktop", "Documents", "Downloads"].contains { name in
            url.standardizedFileURL == home.appendingPathComponent(name, isDirectory: true).standardizedFileURL
        }
    }

    private func isExcluded(_ url: URL, exclusions: Set<String>) -> Bool {
        let path = url.standardizedFileURL.path
        return exclusions.contains { excluded in
            path == excluded || path.hasPrefix(excluded + "/")
        }
    }

    private static func tokens(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter {
            $0.count >= 2
                && $0.contains(where: { $0.isLetter })
                && !Self.lexicalStopWords.contains($0)
        })
    }

    /// Filename retrieval must ignore connective and template words. Without
    /// this gate, names such as “Physics ... for ... by ...” can falsely match
    /// a folder whose only overlap is “of / for / by / article / template”.
    private static let lexicalStopWords: Set<String> = [
        "the", "and", "for", "with", "from", "that", "this", "into", "about", "over", "under",
        "of", "to", "in", "is", "it", "as", "an", "be", "by", "on", "or", "a", "are", "was", "were",
        "model", "article", "student", "students", "template", "version", "document", "file", "day",
        "的", "了", "和", "与", "及", "是", "在", "为", "对", "将", "中", "有", "一个", "文件", "文档"
    ]

    /// Only the fixed, public category vocabulary is shared across documents.
    /// A sentence model can expose a different cosine scale across OS revisions.
    private struct CategoryVectors: Sendable {
        let revision: Int
        let vectors: [[Double]]
        let chordDistance: Bool

        static let english = CategoryVectors(language: .english)
        static let chinese = CategoryVectors(language: .simplifiedChinese)

        init?(language: NLLanguage) {
            guard let embedding = NLEmbedding.sentenceEmbedding(for: language) else { return nil }
            let labels = contentCategories.map(\.description)
            let normalized = labels.compactMap { Self.vector(for: $0, in: embedding) }
            guard normalized.count == labels.count, labels.count > 1 else { return nil }
            let measured = embedding.distance(between: labels[0], and: labels[1], distanceType: .cosine)
            let cosine = Self.cosineDistance(normalized[0], normalized[1])
            let chord = sqrt(2 * cosine)
            guard abs(chord - cosine) > 0.001,
                  min(abs(measured - chord), abs(measured - cosine)) < 0.00001 else { return nil }
            revision = embedding.revision
            vectors = normalized
            chordDistance = abs(measured - chord) < abs(measured - cosine)
        }

        static func vector(for text: String, in embedding: NLEmbedding) -> [Double]? {
            guard let vector = embedding.vector(for: text) else { return nil }
            let norm = sqrt(vector.reduce(0) { $0 + $1 * $1 })
            guard norm.isFinite, norm > 0 else { return nil }
            return vector.map { $0 / norm }
        }

        private static func cosineDistance(_ lhs: [Double], _ rhs: [Double]) -> Double {
            max(0, 1 - zip(lhs, rhs).reduce(0.0) { $0 + $1.0 * $1.1 })
        }

        func score(_ query: [Double], _ target: [Double]) -> Double {
            let cosine = Self.cosineDistance(query, target)
            let distance = chordDistance ? sqrt(2 * cosine) : cosine
            return max(0, min(1, 1 - distance / 2))
        }
    }

    private func rankCategories(for text: String) -> [(Category, Double)] {
        let language = embeddingLanguage(for: text)
        guard let embedding = NLEmbedding.sentenceEmbedding(for: language) else { return [] }
        let cached = language == .simplifiedChinese ? CategoryVectors.chinese : CategoryVectors.english
        if let cached, cached.revision == embedding.revision,
           let query = CategoryVectors.vector(for: text, in: embedding) {
            let ranked = zip(Self.contentCategories, cached.vectors)
                .map { ($0, cached.score(query, $1)) }
                .sorted { $0.1 > $1.1 }
            // Keep the OS's original precision for borderline decisions.
            if abs(ranked[0].1 - 0.64) > 0.0001, abs(ranked[0].1 - ranked[1].1 - 0.06) > 0.0001 {
                return ranked
            }
        }
        return Self.contentCategories.map { category in
            (category, semanticSimilarity(evidence: text, target: category.description))
        }.sorted { $0.1 > $1.1 }
    }

    private func embeddingLanguage(for evidence: String) -> NLLanguage {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(evidence)
        let language = recognizer.dominantLanguage ?? .english
        return language == .simplifiedChinese || language == .traditionalChinese ? .simplifiedChinese : .english
    }

    private func semanticSimilarity(evidence: String, target: String) -> Double {
        guard !evidence.isEmpty, !target.isEmpty else { return 0 }
        let supported = embeddingLanguage(for: evidence)
        guard let embedding = NLEmbedding.sentenceEmbedding(for: supported) else { return 0 }
        let distance = embedding.distance(between: evidence, and: target, distanceType: .cosine)
        guard distance.isFinite else { return 0 }
        return max(0, min(1, 1 - (distance / 2)))
    }
}
