import Foundation

struct UserProfileSnapshot: Codable, Sendable {
    var academicAffinity: [String: Double]
    var observedLooseFiles: Int
    var profiledFolders: Int
    var sampledFiles: Int
    var updatedAt: Date

    static let empty = UserProfileSnapshot(
        academicAffinity: [:], observedLooseFiles: 0,
        profiledFolders: 0, sampledFiles: 0, updatedAt: .distantPast
    )

    var summary: String {
        let interests = academicAffinity.sorted { $0.value > $1.value }.prefix(5).map(\.key)
        let interestText = interests.isEmpty ? "尚未形成稳定学科偏好" : "主要学科：" + interests.joined(separator: "、")
        return "\(interestText)；画像来自 \(profiledFolders) 个已有文件夹、\(sampledFiles) 个抽样文件和 \(observedLooseFiles) 个散落文件"
    }
}

struct AcademicSubjectMatch: Sendable {
    let folderName: String
    let score: Double
    let margin: Double
    let confidence: Double
    let evidence: [String]
}

enum AcademicSubjectClassifier {
    struct Subject: Sendable {
        let folder: String
        let aliases: [String]
        let keywords: [String]
    }

    static let subjects: [Subject] = [
        .init(folder: "物理", aliases: ["physics", "ap physics", "物理"], keywords: [
            "mechanics", "kinematics", "dynamics", "newton", "force", "motion", "energy", "momentum",
            "rotation", "torque", "thermodynamics", "electric", "electricity", "electromagnetism", "magnetism",
            "gauss", "flux", "optics", "quantum", "relativity", "物理", "力学", "电磁", "热力学", "光学", "动量"
        ]),
        .init(folder: "数学", aliases: ["mathematics", "math", "数学", "calculus", "微积分"], keywords: [
            "algebra", "geometry", "trigonometry", "derivative", "integral", "theorem", "matrix", "vector",
            "differential", "equation", "proof", "函数", "代数", "几何", "导数", "积分", "定理", "矩阵", "方程"
        ]),
        .init(folder: "统计", aliases: ["statistics", "statistical", "统计学", "统计"], keywords: [
            "probability", "regression", "distribution", "hypothesis", "variance", "bayes", "sampling", "random variable",
            "概率", "回归", "分布", "假设检验", "方差", "贝叶斯", "抽样"
        ]),
        .init(folder: "经济学", aliases: ["economics", "microeconomics", "macroeconomics", "经济学", "微观经济", "宏观经济"], keywords: [
            "market", "supply", "demand", "utility", "inflation", "gdp", "elasticity", "externality", "equilibrium",
            "labor", "trade", "monetary", "fiscal", "市场", "供给", "需求", "效用", "通胀", "均衡", "博弈"
        ]),
        .init(folder: "计算机", aliases: ["computer science", "computing", "计算机科学", "计算机"], keywords: [
            "algorithm", "data structure", "programming", "compiler", "database", "network", "operating system",
            "machine learning", "python", "java", "swift", "算法", "数据结构", "编程", "数据库", "机器学习"
        ]),
        .init(folder: "化学", aliases: ["chemistry", "化学"], keywords: [
            "molecule", "reaction", "organic", "inorganic", "stoichiometry", "element", "compound", "acid", "base",
            "分子", "反应", "有机", "无机", "元素", "化合物", "酸碱"
        ]),
        .init(folder: "生物", aliases: ["biology", "biological", "生物学", "生物"], keywords: [
            "cell", "genetics", "evolution", "ecology", "organism", "dna", "protein", "enzyme", "细胞", "遗传", "进化", "生态", "蛋白质"
        ]),
        .init(folder: "地理", aliases: ["geography", "地理"], keywords: [
            "watershed", "hydrology", "river basin", "surface runoff", "water cycle", "ocean salinity", "ocean current",
            "geomorphology", "landform", "karst", "erosion", "deposition", "plate tectonics", "monsoon",
            "cartography", "latitude", "longitude", "population density", "population pyramid", "urbanisation", "urbanization",
            "水循环", "水汽输送", "地表径流", "流域", "洋流", "海水盐度", "海洋盐度", "地貌", "喀斯特", "流水侵蚀", "风沙堆积",
            "板块构造", "季风", "等高线", "经纬度", "人口密度", "人口迁移", "城市化", "城镇化"
        ]),
        .init(folder: "历史", aliases: ["history", "historical", "world history", "global history", "历史", "世界史", "通史"], keywords: [
            "civilization", "empire", "ancient", "medieval", "revolution", "dynasty", "war", "文明", "帝国", "古代", "中世纪", "革命", "王朝"
        ]),
        .init(folder: "语言", aliases: ["language", "lang", "linguistics", "english", "chinese", "语言", "英语", "语文"], keywords: [
            "grammar", "vocabulary", "reading", "writing", "literature", "essay", "syntax", "语法", "词汇", "阅读", "写作", "文学"
        ])
    ]

    static func classify(
        source: URL,
        content: ExtractedContent,
        profile: UserProfileSnapshot? = nil
    ) -> AcademicSubjectMatch? {
        classify(
            title: source.deletingPathExtension().lastPathComponent,
            // ContentExtractor has already bounded and stratified this text.
            // Consuming the full sample preserves middle/tail evidence in long files.
            body: "\(content.summary) \(content.entities.joined(separator: " ")) \(content.text)",
            profile: profile
        )
    }

    static func classify(
        title: String,
        body: String,
        profile: UserProfileSnapshot? = nil
    ) -> AcademicSubjectMatch? {
        let title = Evidence(title)
        let body = Evidence(body)
        let ranked = subjects.compactMap { subject -> (Subject, Double, Int, Bool, Bool, [String])? in
            var score = 0.0
            var hits = Set<String>()
            var titleAlias = false
            var bodyAlias = false
            for alias in subject.aliases {
                if title.contains(alias) {
                    score += 5.0
                    hits.insert(alias)
                    titleAlias = true
                } else if body.contains(alias) {
                    score += 2.8
                    hits.insert(alias)
                    bodyAlias = true
                }
            }
            for keyword in subject.keywords where !subject.aliases.contains(keyword) {
                let inTitle = title.contains(keyword, allowPhrasePlural: true)
                if inTitle || body.contains(keyword, allowPhrasePlural: true) {
                    score += inTitle ? 1.8 : 1.0
                    hits.insert(keyword)
                }
            }
            if subject.folder == "地理", !(titleAlias && isGeographyFolderLabel(title.text)) {
                // Hydrology and landforms also occur in engineering reports,
                // travel, and biology. Require document purpose as separate
                // evidence before interpreting these terms as coursework.
                let topicCount = hits.subtracting(subject.aliases).count
                let requiredTopics = titleAlias || bodyAlias ? 1 : 2
                guard topicCount >= requiredTopics,
                      !operationalTitles.contains(where: { title.contains($0) }),
                      let purpose = courseSignals.first(where: { title.contains($0) || body.contains($0) })
                else { return nil }
                hits.insert(purpose)
                score += 2
            }
            // Personal history can break a close tie, but it can never create
            // a subject match without at least two current-file signals.
            if hits.count >= 2, let affinity = profile?.academicAffinity[subject.folder] {
                score += min(0.35, log1p(max(0, affinity)) * 0.10)
            }
            return (subject, score, hits.count, titleAlias, bodyAlias, Array(hits).sorted())
        }.sorted { $0.1 > $1.1 }

        guard let best = ranked.first else { return nil }
        let second = ranked.dropFirst().first?.1 ?? 0
        let margin = best.1 - second
        let hasEnoughEvidence: Bool
        if best.3 {
            hasEnoughEvidence = best.1 >= 4.0
        } else if best.4 {
            // A subject word in the body can be incidental (for example,
            // “historical data” in a finance model). Require at least one
            // additional, distinct current-file signal.
            hasEnoughEvidence = best.2 >= 2 && best.1 >= 3.8
        } else {
            hasEnoughEvidence = best.2 >= 3 && best.1 >= 3.0
        }
        guard hasEnoughEvidence, margin >= 1.0 else { return nil }
        let confidence = min(0.97, 0.58 + best.1 * 0.045 + margin * 0.035)
        return AcademicSubjectMatch(
            folderName: best.0.folder,
            score: best.1,
            margin: margin,
            confidence: confidence,
            evidence: Array(best.5.prefix(8))
        )
    }

    private static let folderAliases = Dictionary(uniqueKeysWithValues: subjects.map {
        ($0.folder, [$0.folder] + $0.aliases)
    })

    static func aliases(for folderName: String) -> [String] {
        folderAliases[folderName] ?? []
    }

    private static let courseSignals = [
        "课程标准", "课标", "必修", "选修", "单元练习", "参考答案", "练习题", "试题", "试卷", "习题", "课后作业",
        "教学目标", "学习目标", "课件", "课本", "教材", "讲义", "考点", "模拟考试",
        "worksheet", "homework", "textbook", "lesson", "lecture", "syllabus", "exam", "learning objectives", "answer key"
    ]

    private static let operationalTitles = [
        "工程验收", "施工记录", "检修", "巡检", "运维", "操作规程", "报价", "commissioning", "maintenance", "service manual"
    ]

    static func folderLabel(_ name: String, matchesSubject subject: String) -> Bool {
        let label = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if subject == "地理" { return isGeographyFolderLabel(label) }
        return aliases(for: subject).contains { alias in
            alias.contains(where: { !$0.isASCII }) ? label.contains(alias) : label == alias
        }
    }

    static func geographyDestination(in folders: [URL], title: String, body: String) -> URL? {
        let courses = folders.filter { folderLabel($0.lastPathComponent, matchesSubject: "地理") }
        let general: Set<String> = ["地理", "地理学", "geography"]
        if let broad = courses.filter({ general.contains($0.lastPathComponent.lowercased()) })
            .min(by: { ($0.pathComponents.count, $0.path) < ($1.pathComponents.count, $1.path) }) {
            return broad
        }
        guard courses.count > 1 else { return courses.first }
        let titleEvidence = Evidence(title)
        let bodyEvidence = Evidence(body)
        let explicitlyNamed = courses.filter { folder in
            let label = folder.lastPathComponent.lowercased()
                .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
            let labels: [String]
            switch label {
            case "physical geography", "自然地理": labels = ["physical geography", "自然地理"]
            case "human geography", "人文地理": labels = ["human geography", "人文地理"]
            default: labels = [label]
            }
            return labels.contains { titleEvidence.contains($0) || bodyEvidence.contains($0) }
        }
        return explicitlyNamed.count == 1 ? explicitlyNamed[0] : nil
    }

    private static func isGeographyFolderLabel(_ name: String) -> Bool {
        // Match a whole course label. A map database or a company address
        // directory containing "地理位置" is not a school subject folder.
        if name.contains("地理") {
            return name.range(of: #"^(?:高中|初中|高[一二三]|初[一二三]|大学|AP|IB)?(?:自然|人文)?地理(?:学)?(?:课程|课件|讲义|笔记|资料|复习|教材|习题|练习|试卷|作业|必修|选修|[一二三四五六0-9 ]+)*$"#,
                              options: [.regularExpression, .caseInsensitive]) != nil
        }
        guard name.contains("geography") else { return false }
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }
        let courseWords: Set<Substring> = ["ap", "ib", "igcse", "gcse", "a", "level", "hl", "sl", "physical", "human",
                                            "world", "regional", "geography", "course", "notes", "grade", "worksheet", "textbook", "exam"]
        return words.contains("geography") && words.allSatisfy { courseWords.contains($0) || $0.allSatisfy(\.isNumber) }
    }

    // Match inflections only for known subject keywords. Alias and decision
    // thresholds retain their own meanings (e.g. "physics" stays "physics").
    private static let pluralKeywords: [String: String] = {
        let irregular = ["matrix": "matrices", "hypothesis": "hypotheses", "momentum": "momenta"]
        var result: [String: String] = [:]
        for word in subjects.flatMap(\.keywords) where word.utf8.allSatisfy({ (97...122).contains($0) }) {
            if let plural = irregular[word] {
                result[plural] = word
            } else if word.hasSuffix("y"), let previous = word.dropLast().last, !"aeiou".contains(previous) {
                result[String(word.dropLast()) + "ies"] = word
            } else if ["ch", "sh", "x", "ss"].contains(where: { word.hasSuffix($0) }) {
                result[word + "es"] = word
            } else if !word.hasSuffix("s"), word != "base" {
                // "bases" also denotes bases of operations or plural "basis".
                result[word + "s"] = word
            }
        }
        return result
    }()

    private struct Evidence {
        let text: String
        let words: Set<String>
        private let textBytes: Data
        private let phraseBytes: Data

        // Avoid splitting within accented words while accepting Chinese and
        // English terms side by side in course notes.
        private static let wordPattern = try! NSRegularExpression(
            pattern: #"[\p{Latin}\p{M}\p{N}]+|\p{Han}+|[\p{L}&&[^\p{Latin}\p{Han}]]+"#
        )

        init(_ value: String) {
            text = value.lowercased()
            // ICU recognizes Han extensions and preserves punctuation boundaries.
            // Keeping Han spans as tokens also prevents two Latin words on
            // opposite sides of a Chinese sentence from forming a phrase.
            let nsText = text as NSString
            let tokens = Self.wordPattern.matches(in: text, range: NSRange(location: 0, length: nsText.length))
                .map { nsText.substring(with: $0.range) }
            let surfaceWords = Set(tokens)
            var allWords = surfaceWords
            for word in surfaceWords {
                if let singular = AcademicSubjectClassifier.pluralKeywords[word] { allWords.insert(singular) }
            }
            words = allWords
            // The vocabulary contains fixed, normalized literals. Reuse the
            // UTF-8 sample for all substring searches instead of bridging
            // and comparing an entire long document for each keyword.
            textBytes = Data(text.precomposedStringWithCanonicalMapping.utf8)
            phraseBytes = Data((" " + tokens.joined(separator: " ") + " ").utf8)
        }

        func contains(_ signal: String, allowPhrasePlural: Bool = false) -> Bool {
            if !signal.utf8.allSatisfy({ $0 < 128 }) { return textBytes.range(of: Data(signal.utf8)) != nil }
            if signal.contains(" ") {
                if phraseBytes.range(of: Data((" " + signal + " ").utf8)) != nil { return true }
                // The countable compound keywords currently use regular -s.
                return allowPhrasePlural && phraseBytes.range(of: Data((" " + signal + "s ").utf8)) != nil
            }
            return words.contains(signal)
        }
    }
}
