import Foundation

enum SelfTestError: Error {
    case failed(String)
}

@main
struct SavePilotSelfTest {
    static func main() async throws {
        try testExistingFolderSuggestion()
        try testNewFolderSuggestion()
        try testResearchDestinations()
        try testGeographyDestinations()
        try testStableHistoryFolderSuggestion()
        try testPersonalMemoryAndNovelThemeThreshold()
        try testFolderThemeAudit()
        try testFolderAuditIncludesChildFolders()
        try testMoveCollisionAndUndo()
        try testUnknownFormatSuggestion()
        try testFilenameStopWordsDoNotRoute()
        try testSystemDataExclusions()
        try testMarkdownExportNormalization()
        try await ExtractionEvidenceSelfTest.run()
        try testEvidenceFusionAndAbstention()
        try testMemoryRejectsUnrelatedSameFormat()
        try testKeywordBoundaryMatching()
        try testAmbiguousTitleNeedsBodyEvidence()
        try testGenericTechnicalFolderNeedsProjectContext()
        try testMemoryKeepsSeparateTopicsAndHonorsRejection()
        try testNumberedSeriesConsensus()
        try testDocumentRelationshipConsensus()
        try testRelationshipPrepublishRecommendation()
        try testGenericBridgeCannotContaminateNamedProject()
        try testDocumentRelationshipHardNegative()
        try testFolderHierarchyRelationships()
        try testFolderRelocationPlanning()
        try testFolderRelocationDependencyTransitions()
        try testLowCoherenceProjectNeedsIdentityAnchor()
        try testPreparedFolderEligibility()
        try testEmbeddingCandidateShortlist()
        try testFolderRelocationAndUndo()
        try testFileNameSuggestionAndRename()
        try testSensitiveContentRedactionAndNaming()
        try testReleaseUpdateOrdering()
        try testStandaloneIEOProjectRouting()
        try testGeneralEvidenceArbitration()
        try testFolderPathAutocomplete()
        try testDeepSeekConnectionPayload()
        print("SavePilot self-test: 39/39 passed")
    }

    private static func testExistingFolderSuggestion() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let finance = root.appendingPathComponent("财务", isDirectory: true)
        try FileManager.default.createDirectory(at: finance, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("invoice-2026.pdf")
        let content = ExtractedContent(text: "Invoice total paid bank account", kind: "PDF", summary: "Invoice")
        let suggestion = SuggestionEngine().suggest(for: source, content: content, roots: [root])
        guard !suggestion.createsFolder,
              suggestion.finalDestinationFolder.standardizedFileURL == finance.standardizedFileURL
        else { throw SelfTestError.failed("existing folder suggestion") }
    }

    private static func testNewFolderSuggestion() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("medical-record.txt")
        let content = ExtractedContent(text: "Hospital medical diagnosis and prescription", kind: "文本", summary: "Hospital")
        let firstSuggestion = SuggestionEngine().suggest(for: source, content: content, roots: [root])
        let clusteredSuggestion = SuggestionEngine().suggest(
            for: source,
            content: content,
            roots: [root],
            allowCreatingFolder: true
        )
        guard !firstSuggestion.createsFolder,
              clusteredSuggestion.createsFolder,
              clusteredSuggestion.proposedFolderName == "医疗",
              clusteredSuggestion.finalDestinationFolder.deletingLastPathComponent().standardizedFileURL
                == root.standardizedFileURL
        else { throw SelfTestError.failed("new folder threshold") }
    }

    private static func testResearchDestinations() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("BirchAwardFinalBeamer.pdf")
        let content = ExtractedContent(text: "Credit in repeated games. Probability and distribution.", kind: "PDF", summary: "")
        let engine = SuggestionEngine()
        func suggest() -> String {
            engine.suggest(for: source, content: content, roots: [root], allowCreatingFolder: true).finalDestinationFolder.path
        }
        let project = root.appendingPathComponent("Birch Award", isDirectory: true)
        for label in ["Holly Award", "AP Statistics", "Team"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(label), withIntermediateDirectories: true)
        }
        guard suggest() == root.path else { throw SelfTestError.failed("unrelated contest or course") }
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        guard suggest() == project.path else { throw SelfTestError.failed("empty named research project") }
        let duplicate = root.appendingPathComponent("Projects/Birch Award", isDirectory: true)
        try FileManager.default.createDirectory(at: duplicate, withIntermediateDirectories: true)
        guard suggest() == root.path else { throw SelfTestError.failed("ambiguous project identity") }
        let controls = ["AP Statistics Lecture.pdf", "Mathematics Competition Paper.pdf", "Final.pdf"]
        for title in controls {
            guard ResearchSubmission(source: root.appendingPathComponent(title), text: "Problem 1. Find the distribution.") == nil else {
                throw SelfTestError.failed("course or neutral document acquired a project identity")
            }
        }
    }

    private static func testGeographyDestinations() throws {
        let cases: [(String, String, String?)] = [
            ("章节练习", "课程标准：结合图表解释水循环、水汽输送、地表径流和海水盐度。海洋生物受到生态变化影响。", "地理"),
            ("单元练习", "参考答案：描述喀斯特地貌，说明流水侵蚀及风沙堆积的过程。", "地理"),
            ("map-skills", "Worksheet on latitude, longitude and cartography.", "地理"),
            ("urban-regions", "Exam: explain urbanization and population density.", "地理"),
            ("地貌", "喀斯特、流水侵蚀及风沙堆积的工程影响。", nil),
            ("排水工程验收记录", "对照参考答案，现场复核水循环、水汽输送和地表径流。", nil),
            ("扫描", "施工监测记录：核查流域、地表径流、季风。", nil),
            ("biology", "Lesson on DNA, cell division and protein synthesis in organisms from a river basin.", "生物"),
            ("课程练习", "请在学习目标旁签字。", nil),
            ("地理位置", "仓库编号及交接人。", nil),
            ("biogeography-catalogue", "Shelf locations are listed on the first page.", nil)
        ]
        for (title, body, expected) in cases {
            guard AcademicSubjectClassifier.classify(title: title, body: body)?.folderName == expected else {
                throw SelfTestError.failed("geography subject evidence: " + title)
            }
        }
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let course = root.appendingPathComponent("IB Geography HL", isDirectory: true)
        let unrelated = root.appendingPathComponent("客户地理位置记录", isDirectory: true)
        for folder in [course, unrelated] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let engine = SuggestionEngine()
        let subject = "地理"
        guard engine.destination(course, matchesCategoryNamed: subject),
              !engine.destination(unrelated, matchesCategoryNamed: subject)
        else { throw SelfTestError.failed("geography folder labels") }
        let lesson = ExtractedContent(text: cases[0].1, kind: "text", summary: "")
        let source = root.appendingPathComponent("课后资料.pdf")
        guard engine.suggest(for: source, content: lesson, roots: [root], allowCreatingFolder: true)
                .finalDestinationFolder.standardizedFileURL == course.standardizedFileURL
        else { throw SelfTestError.failed("reuse existing geography course folder") }
        let service = root.appendingPathComponent("geography-maintenance.txt")
        let log = ExtractedContent(text: "Pump calibration and river basin inspection.", kind: "text", summary: "")
        guard engine.suggest(for: service, content: log, roots: [root])
                .finalDestinationFolder.standardizedFileURL != course.standardizedFileURL
        else { throw SelfTestError.failed("mapping service name is not a geography course") }
        try FileManager.default.removeItem(at: course)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("学习"), withIntermediateDirectories: true)
        let proposal = engine.suggest(for: root.appendingPathComponent("hw7.pdf"), content: lesson,
                                     roots: [root], allowCreatingFolder: true)
        guard proposal.createsFolder, proposal.proposedFolderName == subject else {
            throw SelfTestError.failed("prefer specific geography over generic study folder")
        }
        let physical = root.appendingPathComponent("Physical Geography", isDirectory: true)
        let human = root.appendingPathComponent("Human Geography", isDirectory: true)
        for folder in [human, physical] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let generic = root.appendingPathComponent("Geography notes.pdf")
        let provisional = ExtractedContent(text: "Geography notes.pdf Preview", kind: "保存面板预判", summary: "")
        let undecided = engine.suggest(for: generic, content: provisional, roots: [root])
        let broadProposal = engine.suggest(for: generic, content: lesson, roots: [root], allowCreatingFolder: true)
        guard undecided.finalDestinationFolder.standardizedFileURL == root.standardizedFileURL,
              broadProposal.createsFolder, broadProposal.proposedFolderName == subject else {
            throw SelfTestError.failed("two specialized geography folders need specific evidence")
        }
        let named = ExtractedContent(text: "自然地理课程：地貌、季风及水循环。", kind: "text", summary: "")
        guard engine.suggest(for: generic, content: named, roots: [root]).finalDestinationFolder.standardizedFileURL == physical.standardizedFileURL else {
            throw SelfTestError.failed("use an explicitly named geography course")
        }
        let general = root.appendingPathComponent("Geography", isDirectory: true)
        try FileManager.default.createDirectory(at: general, withIntermediateDirectories: true)
        guard engine.suggest(for: generic, content: lesson, roots: [root])
            .finalDestinationFolder.standardizedFileURL == general.standardizedFileURL else {
            throw SelfTestError.failed("prefer an existing general geography folder")
        }
    }

    private static func testStableHistoryFolderSuggestion() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("全球通史.docx")
        let content = ExtractedContent(
            text: "古代文明、帝国、地理与经济共同塑造世界历史的发展。",
            kind: "Office 文档",
            summary: "世界文明通史"
        )
        let engine = SuggestionEngine()
        guard engine.stableNewFolderName(for: source, content: content) == "历史" else {
            throw SelfTestError.failed("stable history category")
        }
        let suggestion = engine.suggest(
            for: source,
            content: content,
            roots: [root],
            allowCreatingFolder: true
        )
        guard suggestion.createsFolder,
              suggestion.proposedFolderName == "历史",
              suggestion.finalDestinationFolder.lastPathComponent == "历史"
        else { throw SelfTestError.failed("history folder creation suggestion") }
    }

    private static func testPersonalMemoryAndNovelThemeThreshold() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("Acme客户", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let suiteName = "SavePilotSelfTest.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            throw SelfTestError.failed("isolated defaults")
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let memory = LearningStore(defaults: defaults)
        let content = ExtractedContent(
            text: "Acme quarterly client project proposal",
            kind: "PDF",
            summary: "Acme client proposal"
        )
        let source1 = root.appendingPathComponent("acme-proposal-q1.pdf")
        memory.record(source: source1, summary: content.summary, destination: destination)
        let source2 = root.appendingPathComponent("acme-proposal-q2.pdf")
        guard memory.recommendation(for: source2, content: content, roots: [root])?.destination.standardizedFileURL == destination.standardizedFileURL
        else { throw SelfTestError.failed("personal retrieval memory") }

        let first = memory.observeNovelTheme(source: root.appendingPathComponent("trip-1.pdf"), content: content, topic: "旅行")
        let second = memory.observeNovelTheme(source: root.appendingPathComponent("trip-2.pdf"), content: content, topic: "旅行")
        let third = memory.observeNovelTheme(source: root.appendingPathComponent("trip-3.pdf"), content: content, topic: "旅行")
        guard !first, !second, third else { throw SelfTestError.failed("novel theme threshold") }
        try testLearnedProjectPurpose(root: root)
    }

    private static func testLearnedProjectPurpose(root: URL) throws {
        let suite = "SavePilotMemoryTest.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { throw SelfTestError.failed("isolated project history") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = root.appendingPathComponent("Portfolio B", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let summary = "We examine probability and distribution for tree canopy coverage along the estuary."
        let footer = "\n技术信号：32页、PDF、代表页分层抽样:18页"
        let expected = "Kestrel Prize Research Defense"
        func query(_ store: LearningStore, _ name: String, _ body: String) -> LearningStore.Recommendation? {
            store.recommendation(for: root.appendingPathComponent(name),
                                 content: ExtractedContent(text: body, kind: "PDF", summary: body), roots: [root])
        }
        let controls = [
            ("Final.pdf", "The final file is here for the team."),
            ("Statistics worksheet.pdf", "Practice probability and distribution. Compare the variance and solve question 1."),
            ("Wetland biology lecture.pdf", "Tree canopy coverage along the estuary changes as salinity rises. Review ecology."),
            ("Harbor Prize Research Defense v1.pdf", summary)
        ]
        for count in [1, 3] {
            // An unmodified .15 store wrote these keys, raw whitespace-normalized excerpts + footer, and tokens.
            let legacyText = summary + footer
            let raw = Array(Set((expected + " v1 " + legacyText).lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)))
            let events = (1...count).map { version in
                LearningStore.TrainingEvent(id: UUID(), fileName: "\(expected) v\(version).pdf", fileExtension: "pdf",
                    summary: legacyText, terms: raw, destinationPath: folder.path, outcome: "approved",
                    createdAt: Date(timeIntervalSince1970: Double(version)), proposedFileName: nil, approvedFileName: nil)
            }
            let rule = LearningStore.Rule(fileExtension: "pdf", terms: raw, destinationPath: folder.path,
                                          approvals: count, updatedAt: .now)
            let history = try JSONEncoder().encode(events)
            defaults.set(history, forKey: "personalTrainingEvents.v1")
            defaults.set(try JSONEncoder().encode([rule]), forKey: "learningRules.v2")
            let store = LearningStore(defaults: defaults)
            guard let learned = query(store, "\(expected) v4.pdf", "Our updated measurements are ready."),
                  learned.matchesResearchProject, learned.destination.path == folder.path,
                  learned.approvals == count,
                  controls.allSatisfy({ query(store, $0.0, $0.1) == nil }),
                  defaults.data(forKey: "personalTrainingEvents.v1") == history
            else { throw SelfTestError.failed("upgraded project memory must keep purpose and project identity") }

            store.record(source: root.appendingPathComponent("inventory-ledger.pdf"),
                         summary: "supplier inventory ledger and warehouse stock levels", destination: folder)
            guard query(store, "warehouse-ledger.pdf", "warehouse inventory ledger")?.destination.path == folder.path,
                  query(store, "Final.pdf", "The final file is here") == nil else {
                throw SelfTestError.failed("a destination can retain independent purposes")
            }
        }
        defaults.removeObject(forKey: "personalTrainingEvents.v1")
        let broadRule = LearningStore.Rule(fileExtension: "pdf", terms: ["final", "the", "and", "pdf", "32页", "page12", "kestrel"],
                                          destinationPath: folder.path, approvals: 3, updatedAt: .now)
        defaults.set(try JSONEncoder().encode([broadRule]), forKey: "learningRules.v2")
        guard query(LearningStore(defaults: defaults), "Final.pdf", "the PDF and page12 32页") == nil else {
            throw SelfTestError.failed("legacy rule-only formatting or function words are not memory evidence")
        }
    }

    private static func testFolderThemeAudit() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let financeText = "invoice budget account payment tax finance quarterly revenue"
        let documents = (1...5).map { index in
            FolderAuditDocument(
                url: root.appendingPathComponent("finance-\(index).txt"),
                content: ExtractedContent(text: financeText + " period \(index)", kind: "文本", summary: "finance")
            )
        } + [
            FolderAuditDocument(
                url: root.appendingPathComponent("vacation-itinerary.txt"),
                content: ExtractedContent(text: "flight hotel visa beach museum travel booking", kind: "文本", summary: "travel")
            )
        ]
        let outliers = FolderAuditEngine.findOutliers(in: documents)
        guard outliers.contains(where: { $0.document.url.lastPathComponent == "vacation-itinerary.txt" })
        else { throw SelfTestError.failed("folder theme outlier") }
    }

    private static func testFolderAuditIncludesChildFolders() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let nested = root.appendingPathComponent("ieo_research", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        for index in 1...5 {
            try Data("language grammar reading essay vocabulary".utf8).write(
                to: root.appendingPathComponent("language-\(index).txt")
            )
        }
        let entries = FolderAuditEngine.candidateEntries(in: root)
        guard entries.contains(where: { $0.standardizedFileURL == nested.standardizedFileURL }) else {
            throw SelfTestError.failed("folder audit must include child directories")
        }

        let language = (1...5).map { index in
            FolderAuditDocument(
                url: root.appendingPathComponent("language-\(index).txt"),
                content: ExtractedContent(
                    text: "language grammar reading essay vocabulary literature syntax",
                    kind: "文本", summary: "language"
                )
            )
        }
        let documents = language + [FolderAuditDocument(
            url: nested,
            content: ExtractedContent(
                text: "IEO economics olympiad microeconomics macroeconomics supply demand competition problem bank",
                kind: "文件夹主题样本", summary: "economics competition"
            )
        )]
        guard DocumentRelationshipEngine.specificTopicName(
            for: documents.last!.url, content: documents.last!.content
        ) == "IEO经济学竞赛" else { throw SelfTestError.failed("IEO project topic") }
        let sat = ExtractedContent(
            text: "SAT PSAT reading writing math question bank practice test answers and modules",
            kind: "文件夹主题样本", summary: "SAT research corpus"
        )
        guard DocumentRelationshipEngine.specificTopicName(
            for: root.appendingPathComponent("sat_research"), content: sat
        ) == "SAT备考研究" else { throw SelfTestError.failed("SAT project topic") }
        guard FolderAuditEngine.findOutliers(in: documents, parentFolder: root.appendingPathComponent("lang")).contains(where: {
            $0.document.url.standardizedFileURL == nested.standardizedFileURL
        }) else { throw SelfTestError.failed("misnested child-folder outlier") }
    }

    private static func testMoveCollisionAndUndo() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = root.appendingPathComponent("Inbox", isDirectory: true)
        let archive = root.appendingPathComponent("Archive", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
        let source = inbox.appendingPathComponent("note.txt")
        let occupied = archive.appendingPathComponent("note.txt")
        try Data("new".utf8).write(to: source)
        try Data("old".utf8).write(to: occupied)
        let record = try FileMover.move(source, to: archive)
        guard URL(fileURLWithPath: record.destinationPath).lastPathComponent == "note 2.txt",
              FileManager.default.fileExists(atPath: occupied.path)
        else { throw SelfTestError.failed("collision avoidance") }
        try FileMover.undo(record)
        guard FileManager.default.fileExists(atPath: source.path),
              !FileManager.default.fileExists(atPath: record.destinationPath)
        else { throw SelfTestError.failed("undo") }
    }

    private static func testUnknownFormatSuggestion() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("opaque-sample.custombin")
        let content = ExtractedContent(
            text: "opaque sample metadata without a registered decoder",
            kind: "未知格式",
            summary: "使用文件名、文件特征和元数据兜底"
        )
        let start = Date()
        let suggestion = SuggestionEngine().suggest(for: source, content: content, roots: [root])
        guard !suggestion.finalDestinationFolder.path.isEmpty,
              Date().timeIntervalSince(start) < 30
        else { throw SelfTestError.failed("unknown format fallback") }
    }

    private static func testFilenameStopWordsDoNotRoute() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let misleading = root.appendingPathComponent(
            "Template_of_A_Model_Driven_Article_for_School_Students",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: misleading, withIntermediateDirectories: true)
        let source = root.appendingPathComponent(
            "Physics_for_Scientists_and_Engineers_with_Modern_Physics_by_Tipler.pdf"
        )
        let content = ExtractedContent(
            text: "mass force energy field mechanics thermodynamics",
            kind: "PDF",
            summary: "physics textbook"
        )
        let suggestion = SuggestionEngine().suggest(for: source, content: content, roots: [root])
        guard suggestion.finalDestinationFolder.standardizedFileURL == root.standardizedFileURL
        else { throw SelfTestError.failed("filename stop-word false positive") }
    }

    private static func testSystemDataExclusions() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let libraryItem = home.appendingPathComponent("Library/Mail/example.emlx").path
        let normalDocument = home.appendingPathComponent("Documents/report.pdf").path
        let buildArtifact = home.appendingPathComponent("Documents/project/.build/output.o").path
        let browserJournal = home.appendingPathComponent("Documents/profile/Cookies-journal").path
        let browserCache = home.appendingPathComponent("Documents/tool-profile/Default/Cache/Cache_Data/index").path
        let browserProfilePreference = home.appendingPathComponent("Documents/tool-profile/Default/Preferences").path
        let codexWorkspace = home.appendingPathComponent("Documents/Codex/2026-10-14/task/work/output.dat").path
        let photosLibraryInternal = home.appendingPathComponent("Pictures/Photos Library.photoslibrary/resources/internal.plist").path
        let musicLibraryInternal = home.appendingPathComponent("Music/Music/Music Library.musiclibrary/Library.musicdb").path
        let tvLibraryInternal = home.appendingPathComponent("Movies/Videos/Videos Library.tvlibrary/Library.tvdb").path
        guard FolderMonitor.shouldIgnore(path: libraryItem),
              FolderMonitor.shouldIgnore(path: buildArtifact),
              FolderMonitor.shouldIgnore(path: browserJournal),
              FolderMonitor.shouldIgnore(path: browserCache),
              FolderMonitor.shouldIgnore(path: browserProfilePreference),
              FolderMonitor.shouldIgnore(path: codexWorkspace),
              FolderMonitor.shouldIgnore(path: photosLibraryInternal),
              FolderMonitor.shouldIgnore(path: musicLibraryInternal),
              FolderMonitor.shouldIgnore(path: tvLibraryInternal),
              !FolderMonitor.shouldIgnore(path: normalDocument)
        else { throw SelfTestError.failed("system data exclusion") }
    }

    private static func testMarkdownExportNormalization() throws {
        let hidden = String(repeating: "irrelevant hidden token ", count: 12_000)
        let markdown = """
        ---
        export: conversation
        ---
        # 金融数据问题讨论
        **User**
        请分析股票、债券与资产配置的风险收益关系。
        {"type":"think","think":"\(hidden)"}
        **Assistant**
        投资组合应关注分散化、波动率、回撤和长期收益。
        """
        let normalized = MarkdownContentNormalizer.normalize(markdown)
        guard normalized.contains("金融数据问题讨论"),
              normalized.contains("投资组合应关注分散化"),
              !normalized.contains("irrelevant hidden token"),
              !normalized.contains("export: conversation")
        else { throw SelfTestError.failed("markdown exported conversation normalization") }

        let longMarkdown = "# 题库\n" + String(repeating: "通用练习题与解答。", count: 18_000)
            + "\n## 宏观经济学\n市场 供给 需求 通货膨胀 GDP 弹性 均衡 微观经济 宏观经济"
        let sampled = ContentExtractor.representativeText(longMarkdown)
        let match = AcademicSubjectClassifier.classify(title: "questions", body: sampled)
        guard sampled.count <= 20_100,
              sampled.contains("宏观经济学"),
              match?.folderName == "经济学"
        else { throw SelfTestError.failed("long markdown stratified content classification") }
    }

    private static func testEvidenceFusionAndAbstention() throws {
        let strong = FolderEvidenceCandidate(
            identifier: "finance", semantic: 0.23, hypergraph: 0.12,
            pathMatch: 0.09, extensionMatch: 1, coherence: 0.82, evidenceTermCount: 7
        )
        let weak = FolderEvidenceCandidate(
            identifier: "travel", semantic: 0.07, hypergraph: 0,
            pathMatch: 0, extensionMatch: 1, coherence: 0.9, evidenceTermCount: 2
        )
        guard EvidenceRanker.rank([strong, weak])?.identifier == "finance" else {
            throw SelfTestError.failed("multi-evidence ranking")
        }

        let tiedA = FolderEvidenceCandidate(
            identifier: "a", semantic: 0.15, hypergraph: 0.07,
            pathMatch: 0, extensionMatch: 1, coherence: 0.8, evidenceTermCount: 4
        )
        let tiedB = FolderEvidenceCandidate(
            identifier: "b", semantic: 0.148, hypergraph: 0.069,
            pathMatch: 0, extensionMatch: 1, coherence: 0.8, evidenceTermCount: 4
        )
        guard EvidenceRanker.rank([tiedA, tiedB]) == nil else {
            throw SelfTestError.failed("ambiguous evidence abstention")
        }
        guard !EvidenceRanker.allowsTopicOnlyRouting(
            coherence: 0.08, sampledFiles: 11, pathMatch: 0
        ), EvidenceRanker.allowsTopicOnlyRouting(
            coherence: 0.08, sampledFiles: 11, pathMatch: 0.12
        ), EvidenceRanker.allowsTopicOnlyRouting(
            coherence: 0.40, sampledFiles: 18, pathMatch: 0
        ) else { throw SelfTestError.failed("mixed project folder intent gate") }
    }

    private static func testMemoryRejectsUnrelatedSameFormat() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("金融研究", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let suiteName = "SavePilotMemoryTest.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else { throw SelfTestError.failed("memory defaults") }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let memory = LearningStore(defaults: defaults)
        memory.record(
            source: root.appendingPathComponent("portfolio-analysis.pdf"),
            summary: "股票 债券 投资组合 风险 收益",
            destination: destination
        )
        let unrelated = ExtractedContent(
            text: "hotel flight museum beach",
            kind: "PDF",
            summary: "旅行 酒店 航班 博物馆"
        )
        guard memory.recommendation(
            for: root.appendingPathComponent("vacation-plan.pdf"),
            content: unrelated,
            roots: [root]
        ) == nil else { throw SelfTestError.failed("same-format memory false positive") }
    }

    private static func testKeywordBoundaryMatching() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let content = ExtractedContent(
            text: "A borderline discussion about coordination and ordinary language.",
            kind: "文本",
            summary: "linguistics discussion"
        )
        let source = root.appendingPathComponent("borderline-coordination.txt")
        let propaganda = ExtractedContent(
            text: "People may reach agreement about claims, persuasion, media and public opinion.",
            kind: "Office 文档",
            summary: "propaganda and misinformation"
        )
        let physics = ExtractedContent(
            text: "force mass energy mechanics thermodynamics project report",
            kind: "PDF",
            summary: "physics textbook for scientists and engineers"
        )
        let engine = SuggestionEngine()
        guard engine.stableNewFolderName(for: source, content: content) != "收据" else {
            throw SelfTestError.failed("keyword substring false positive")
        }
        guard engine.stableNewFolderName(
            for: root.appendingPathComponent("Propaganda.docx"), content: propaganda
        ) != "合同与法律" else { throw SelfTestError.failed("weak legal signal") }
        guard engine.stableNewFolderName(
            for: root.appendingPathComponent("Physics_for_Scientists_and_Engineers.pdf"), content: physics
        ) != "工作" else { throw SelfTestError.failed("physics routed to work") }
        guard engine.stableNewFolderName(
            for: root.appendingPathComponent("hw3.pdf"), content: physics
        ) == "物理" else { throw SelfTestError.failed("homework subject hierarchy") }
        guard engine.stableNewFolderName(
            for: root.appendingPathComponent("1014 面试问题.docx"), content: content
        ) == "工作" else { throw SelfTestError.failed("interview title pattern") }

        let financeModel = ExtractedContent(
            text: "investment return risk correlation historical data optimal portfolio bank stock",
            kind: "Office 文档",
            summary: "portfolio optimization with historical data"
        )
        guard engine.stableNewFolderName(
            for: root.appendingPathComponent("建模2.docx"), content: financeModel
        ) != "历史" else { throw SelfTestError.failed("incidental historical data is not history") }

        let explicitPhysicsHomework = ExtractedContent(
            text: "AP Physics C Mechanics Homework. Questions on force, motion, energy and momentum.",
            kind: "PDF",
            summary: "AP Physics C mechanics homework"
        )
        guard engine.stableNewFolderName(
            for: root.appendingPathComponent("hw3.pdf"), content: explicitPhysicsHomework
        ) == "物理" else { throw SelfTestError.failed("physics homework content") }

        let ambiguousHomework = ExtractedContent(
            text: "Complete questions 1 through 10 before next class.",
            kind: "PDF",
            summary: "Homework assignment"
        )
        let physicsHeavyProfile = UserProfileSnapshot(
            academicAffinity: ["物理": 100], observedLooseFiles: 20,
            profiledFolders: 8, sampledFiles: 80, updatedAt: Date()
        )
        guard engine.stableNewFolderName(
            for: root.appendingPathComponent("hw4.pdf"),
            content: ambiguousHomework,
            profile: physicsHeavyProfile
        ) == "学习" else { throw SelfTestError.failed("profile must not hallucinate subject") }
    }

    private static func testAmbiguousTitleNeedsBodyEvidence() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let content = ExtractedContent(
            text: "I affirm that this submission is my original academic work and follows the honor code.",
            kind: "PDF",
            summary: "academic integrity declaration"
        )
        let engine = SuggestionEngine()
        guard engine.stableNewFolderName(
            for: root.appendingPathComponent("integrity_statement.pdf"), content: content
        ) != "财务" else { throw SelfTestError.failed("ambiguous statement title") }
    }

    private static func testGenericTechnicalFolderNeedsProjectContext() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("unrelated-project", isDirectory: true)
        let images = project.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("family-photo-01.png")
        let content = ExtractedContent(text: "people outdoors", kind: "图片 / Vision", summary: "photo")
        let suggestion = SuggestionEngine().suggest(for: source, content: content, roots: [root])
        guard suggestion.finalDestinationFolder.standardizedFileURL != images.standardizedFileURL else {
            throw SelfTestError.failed("generic images folder hijack")
        }
    }

    private static func testMemoryKeepsSeparateTopicsAndHonorsRejection() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("参考资料", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let suiteName = "SavePilotMemoryClusterTest.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else { throw SelfTestError.failed("cluster defaults") }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let memory = LearningStore(defaults: defaults)
        memory.record(
            source: root.appendingPathComponent("portfolio-risk.pdf"),
            summary: "portfolio investment stocks bonds risk return",
            destination: destination
        )
        memory.record(
            source: root.appendingPathComponent("museum-itinerary.pdf"),
            summary: "travel flight hotel museum itinerary visa",
            destination: destination
        )
        memory.recordRejection(
            source: root.appendingPathComponent("portfolio-risk-update.pdf"),
            summary: "portfolio investment stocks bonds risk return",
            destination: destination
        )
        let finance = ExtractedContent(
            text: "portfolio investment stocks bonds risk return",
            kind: "PDF",
            summary: "portfolio investment risk return"
        )
        let travel = ExtractedContent(
            text: "travel flight hotel museum itinerary visa",
            kind: "PDF",
            summary: "travel flight hotel itinerary"
        )
        guard memory.recommendation(
            for: root.appendingPathComponent("portfolio-risk-new.pdf"), content: finance, roots: [root]
        ) == nil else { throw SelfTestError.failed("negative memory abstention") }
        guard memory.recommendation(
            for: root.appendingPathComponent("museum-trip-2.pdf"), content: travel, roots: [root]
        )?.destination.standardizedFileURL == destination.standardizedFileURL else {
            throw SelfTestError.failed("separate memory topics")
        }
    }

    private static func testNumberedSeriesConsensus() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("YEC", isDirectory: true)
        let platform = project.appendingPathComponent("平台文档", isDirectory: true)
        let website = project.appendingPathComponent("website", isDirectory: true)
        let other = root.appendingPathComponent("Other", isDirectory: true)
        for folder in [platform, website, other] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let destinations = [platform, website, platform, other, root.appendingPathComponent("images")]
        let suggestions = destinations.enumerated().map { index, destination in
            FileSuggestion(
                id: UUID(),
                source: root.appendingPathComponent("经济宣讲_\(index + 1).png"),
                destinationFolder: destination,
                proposedFolderName: "",
                reason: index < 4 ? "本地多证据 RAG：测试" : "普通回退",
                summary: "经济社团宣讲",
                confidence: 0.75,
                createsFolder: false,
                detectedAt: Date()
            )
        }
        let resolved = SeriesConsensus.consolidate(suggestions, roots: [root])
        guard resolved.allSatisfy({ $0.finalDestinationFolder.standardizedFileURL == project.standardizedFileURL }) else {
            throw SelfTestError.failed("numbered series consensus")
        }
        let revisited = SeriesConsensus.consolidate(resolved, roots: [root])
        guard revisited.map(\.reason) == resolved.map(\.reason) else {
            throw SelfTestError.failed("series reasons grew on a second pass")
        }
    }

    private static func testDocumentRelationshipConsensus() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let modeling = root.appendingPathComponent("建模2.docx")
        let discussion = root.appendingPathComponent("金融数据问题讨论.md")
        let firstContent = ExtractedContent(
            text: "投资组合模型在风险约束下优化股票资产配置，使预期收益最大，并讨论标准差。",
            kind: "Office 文档", summary: "投资组合风险收益优化模型"
        )
        let secondContent = ExtractedContent(
            text: "用 Markowitz portfolio optimization 分配股票和银行资产，权衡 expected return 与 volatility risk。",
            kind: "Markdown", summary: "金融资产配置建模讨论"
        )
        let suggestions = [
            FileSuggestion(id: UUID(), source: modeling, destinationFolder: root, proposedFolderName: "数学", reason: "旧判断", summary: firstContent.summary, confidence: 0.7, createsFolder: true, detectedAt: Date()),
            FileSuggestion(id: UUID(), source: discussion, destinationFolder: root, proposedFolderName: "财务", reason: "旧判断", summary: secondContent.summary, confidence: 0.7, createsFolder: true, detectedAt: Date())
        ]
        let resolved = RelatedFileConsensus.consolidate(
            suggestions,
            contents: [modeling.standardizedFileURL.path: firstContent, discussion.standardizedFileURL.path: secondContent],
            roots: [root]
        )
        guard resolved.allSatisfy({
            $0.finalDestinationFolder.lastPathComponent == "数学建模进阶课"
                && $0.reason.contains("文件关系图")
        }) else { throw SelfTestError.failed("cross-root document relationship consensus") }
    }

    private static func testDocumentRelationshipHardNegative() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let article = ExtractedContent(
            text: "Van der Linden studies misinformation repetition and perceived truth.",
            kind: "Office 文档", summary: "misinformation reader response"
        )
        let submission = ExtractedContent(
            text: "Van der Linden is cited once in a student submission bibliography for an unrelated geometry project.",
            kind: "PDF", summary: "student project bibliography"
        )
        guard DocumentRelationshipEngine.compare(
            lhsURL: root.appendingPathComponent("van Linden.docx"), lhs: article,
            rhsURL: root.appendingPathComponent("数学竞赛提交.pdf"), rhs: submission
        ) == nil else { throw SelfTestError.failed("author-only hard negative") }
    }

    private static func testRelationshipPrepublishRecommendation() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let modeling = root.appendingPathComponent("建模2.docx")
        let finance = root.appendingPathComponent("金融数据问题讨论.md")
        let modelingContent = ExtractedContent(
            text: "投资组合模型在风险约束下优化股票资产配置，使预期收益最大，并讨论标准差。",
            kind: "Office", summary: "投资组合风险收益优化模型"
        )
        let financeContent = ExtractedContent(
            text: "Markowitz portfolio optimization uses stock and bank asset constraints for expected return and volatility risk.",
            kind: "Markdown", summary: "portfolio model"
        )
        let corpus = [finance.standardizedFileURL.path: financeContent]
        let signatures = DocumentRelationshipEngine.SignatureCache()
        let result = DocumentRelationshipEngine.namedRecommendation(
            for: modeling, content: modelingContent, corpus: corpus, cache: signatures
        )
        guard result?.topicName == "数学建模进阶课",
              result?.peerNames == ["金融数据问题讨论"]
        else { throw SelfTestError.failed("relationship prepublish recommendation") }

        let unrelated = ExtractedContent(text: "Orchestra rehearsal", kind: "text", summary: "")
        guard DocumentRelationshipEngine.namedRecommendation(
            for: modeling, content: modelingContent, corpus: [finance.standardizedFileURL.path: unrelated], cache: signatures
        ) == nil else { throw SelfTestError.failed("a replaced peer retained its old topic") }

        let graph = RelationshipGraphCache()
        let other = root.appendingPathComponent("agenda.txt")
        let rows = [modeling, other, finance].map { url in
            FileSuggestion(id: UUID(), source: url, destinationFolder: root, proposedFolderName: "",
                           reason: "", summary: "", confidence: 0.5, createsFolder: false, detectedAt: Date())
        }
        let contents = [modeling.standardizedFileURL.path: modelingContent, finance.standardizedFileURL.path: financeContent,
                        other.standardizedFileURL.path: unrelated]
        _ = graph.update(rows, contents: contents)
        graph.discard(from: other)
        let remaining = graph.update([rows[0], rows[2]], contents: contents)
        guard remaining.count == 1, remaining[0].left == 0, remaining[0].right == 1,
              remaining[0].relation.topicName == result?.topicName, graph.comparisons == 3 else {
            throw SelfTestError.failed("reviewing the middle row should preserve and renumber the surviving edge")
        }
        graph.discard(from: modeling)
        guard graph.update([rows[2]], contents: contents).isEmpty else {
            throw SelfTestError.failed("retired relationship still affected a surviving row")
        }
    }

    private static func testFolderHierarchyRelationships() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let lang = root.appendingPathComponent("lang", isDirectory: true)
        let ieo = lang.appendingPathComponent("ieo_research", isDirectory: true)
        let english = lang.appendingPathComponent("english", isDirectory: true)
        let profiles = [
            FolderKnowledgeProfile(
                path: ieo.path,
                weights: ["economics": 0.22, "market": 0.18, "supply": 0.16, "demand": 0.14],
                extensions: ["pdf"], sampledFiles: 4, consideredFiles: 4,
                dominantFiles: 4, coherence: 0.8, hyperedges: [], updatedAt: Date()
            ),
            FolderKnowledgeProfile(
                path: english.path,
                weights: ["english": 0.22, "grammar": 0.18, "vocabulary": 0.16, "reading": 0.14],
                extensions: ["pdf"], sampledFiles: 4, consideredFiles: 4,
                dominantFiles: 4, coherence: 0.8, hyperedges: [], updatedAt: Date()
            )
        ]
        let prepared = FolderKnowledgeIndex.Prepared(profiles: profiles)
        let conflicts = prepared.conflicts
        guard conflicts.count == 1,
              conflicts[0].childPath == ieo.standardizedFileURL.path,
              conflicts[0].parentSubject == "语言",
              conflicts[0].childSubject == "经济学",
              FolderKnowledgeIndex.hierarchyConflict(
                containing: ieo.appendingPathComponent("archive"), prepared: prepared
              ) != nil,
              FolderKnowledgeIndex.hierarchyConflict(
                containing: english, profiles: profiles
              ) == nil
        else { throw SelfTestError.failed("folder parent-child relationship graph") }
    }

    private static func testEmbeddingCandidateShortlist() throws {
        func profile(_ path: String) -> FolderKnowledgeProfile {
            FolderKnowledgeProfile(
                path: path, weights: ["topic": 1], extensions: ["md"],
                sampledFiles: 4, consideredFiles: 4, dominantFiles: 4,
                coherence: 0.8, hyperedges: [], updatedAt: Date()
            )
        }
        let physics = profile("/tmp/物理")
        let history = profile("/tmp/历史")
        let finance = profile("/tmp/金融")
        let ranked = EmbeddingCandidateSelector.rank(
            query: [1, 0, 0],
            profiles: [history, finance, physics],
            vectors: [
                physics.path: [0.96, 0.20, 0],
                history.path: [0.10, 0.98, 0],
                finance.path: [0.40, 0.20, 0.89]
            ],
            limit: 2
        )
        guard ranked.map(\.profile.path) == [physics.path, finance.path],
              ranked[0].similarity > ranked[1].similarity
        else { throw SelfTestError.failed("embedding top-k shortlist") }
    }

    private static func testFolderRelocationPlanning() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let child = root.appendingPathComponent("lang/ieo_research", isDirectory: true)
        let conflict = FolderHierarchyConflict(
            childPath: child.path,
            parentPath: child.deletingLastPathComponent().path,
            childSubject: "经济学",
            parentSubject: "语言",
            confidence: 0.9
        )
        let independent = FolderKnowledgeIndex.relocationPlan(
            for: conflict,
            root: root,
            projectName: nil
        )
        guard independent.finalFolder.standardizedFileURL.path
                == root.appendingPathComponent("ieo_research").standardizedFileURL.path else {
            throw SelfTestError.failed("misplaced child relocation")
        }
        let course = root.appendingPathComponent("IEO经济学竞赛", isDirectory: true)
        try FileManager.default.createDirectory(at: course, withIntermediateDirectories: true)
        let nested = FolderKnowledgeIndex.relocationPlan(
            for: conflict,
            root: root,
            projectName: "IEO经济学竞赛"
        )
        guard nested.finalFolder.standardizedFileURL.path
                == course.appendingPathComponent("ieo_research").standardizedFileURL.path else {
            throw SelfTestError.failed("misplaced child existing-project relocation")
        }
    }

    private static func testLowCoherenceProjectNeedsIdentityAnchor() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let hill = root.appendingPathComponent("模型训练/丘", isDirectory: true)
        let physics = root.appendingPathComponent("物理", isDirectory: true)
        let profiles = [
            FolderKnowledgeProfile(
                path: hill.path,
                weights: ["收益": 0.22, "风险": 0.20, "投资": 0.16, "模型": 0.15],
                extensions: ["docx"], sampledFiles: 18, consideredFiles: 18,
                dominantFiles: 12, coherence: 0.39,
                hyperedges: [FolderKnowledgeHyperedge(
                    documentName: "有限记忆模型.docx",
                    members: ["收益", "风险", "投资", "模型", "决策"],
                    fileExtension: "docx"
                )], updatedAt: Date()
            ),
            FolderKnowledgeProfile(
                path: physics.path,
                weights: ["力学": 0.3, "动量": 0.2, "能量": 0.2],
                extensions: ["pdf"], sampledFiles: 5, consideredFiles: 5,
                dominantFiles: 5, coherence: 0.8, hyperedges: [], updatedAt: Date()
            )
        ]
        let source = root.appendingPathComponent("建模2.docx")
        let content = ExtractedContent(
            text: "马科维茨投资组合优化在风险约束下选择最大收益方案",
            kind: "Office", summary: "投资组合风险收益优化", entities: ["马科维茨"]
        )
        let recommendation = FolderKnowledgeIndex.recommend(
            source: source,
            content: content,
            profiles: profiles
        )
        guard recommendation?.destination.standardizedFileURL.path != hill.standardizedFileURL.path else {
            throw SelfTestError.failed("low-coherence project accepted without identity anchor")
        }
    }

    private static func testPreparedFolderEligibility() throws {
        func folder(_ name: String, _ weights: [String: Double]) -> FolderKnowledgeProfile {
            FolderKnowledgeProfile(
                path: "/Archive/" + name, weights: weights, extensions: ["pdf"],
                sampledFiles: 4, consideredFiles: 4, dominantFiles: 4, coherence: 0.8,
                hyperedges: [], updatedAt: .distantPast
            )
        }
        let profiles = [
            folder("Opal", ["opal": 1, "river": 8]), folder("Mango", ["opal": 1]),
            folder("Elder", ["fern": 1]), folder("Birch Award", ["cedar": 1]),
            folder("Birch Award/Pine", ["glacier": 1])
        ]
        let prepared = FolderKnowledgeIndex.Prepared(profiles: profiles)
        func route(_ path: String, body: String = "", excluding: Set<String> = []) -> FolderKnowledgeRecommendation? {
            FolderKnowledgeIndex.recommend(
                source: URL(fileURLWithPath: path),
                content: ExtractedContent(text: body, kind: "PDF", summary: ""),
                prepared: prepared, excludingFolders: excluding
            )
        }
        // Excluding a folder changes the prevalence of "opal" and therefore its
        // weight. An exclusion or project anchor must never affect later queries.
        guard let original = route("/Loose/opal.pdf"),
              original.destination.path == profiles[0].path,
              let filtered = route("/Loose/opal.pdf", excluding: [profiles[1].path]),
              filtered.score > original.score,
              route("/Archive/Mango/opal.pdf")?.score == filtered.score,
              route("/Archive/Opal/opal.pdf") == nil,
              route("/Loose/pine.pdf") == nil,
              route("/Loose/pine.pdf", body: "Birch")?.destination.path == profiles[4].path,
              route("/Loose/pine.pdf", body: "Birch", excluding: [profiles[3].path]) == nil,
              route("/Loose/pine.pdf") == nil,
              route("/Loose/opal.pdf")?.score == original.score
        else { throw SelfTestError.failed("prepared index reused evidence for a different set of eligible folders") }
    }

    private static func testFolderRelocationDependencyTransitions() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let child = root.appendingPathComponent("lang/ieo_research", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        let loose = root.appendingPathComponent("new-ieo-notes.pdf")
        try Data("economics".utf8).write(to: loose)
        let planned = root.appendingPathComponent("IEO经济学竞赛", isDirectory: true)
        let folderSuggestion = FileSuggestion(
            id: UUID(), source: child, destinationFolder: root,
            proposedFolderName: "", reason: "relocate", summary: "", confidence: 0.9,
            createsFolder: false, detectedAt: Date(), proposedFileName: planned.lastPathComponent
        )
        let fileSuggestion = FileSuggestion(
            id: UUID(), source: loose, destinationFolder: planned,
            proposedFolderName: "", reason: "dependent", summary: "", confidence: 0.8,
            createsFolder: false, detectedAt: Date()
        )
        let queue = [folderSuggestion, fileSuggestion]
        guard SuggestionDependencyResolver.relocationPrerequisite(
            for: fileSuggestion, in: queue
        )?.id == folderSuggestion.id else {
            throw SelfTestError.failed("folder relocation prerequisite detection")
        }
        let actual = root.appendingPathComponent("IEO经济学竞赛 2", isDirectory: true)
        let afterMove = SuggestionDependencyResolver.retargetDependents(
            in: queue, from: planned, to: actual, reasonSuffix: "; moved"
        )
        guard afterMove[1].finalDestinationFolder.standardizedFileURL.path == actual.standardizedFileURL.path else {
            throw SelfTestError.failed("dependent actual-path synchronization")
        }
        let afterRejection = SuggestionDependencyResolver.retargetDependents(
            in: queue, from: planned, to: child, reasonSuffix: "; rejected"
        )
        guard afterRejection[1].finalDestinationFolder.standardizedFileURL.path == child.standardizedFileURL.path else {
            throw SelfTestError.failed("dependent rejection fallback")
        }
    }

    private static func testFolderRelocationAndUndo() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let misplaced = root
            .appendingPathComponent("lang", isDirectory: true)
            .appendingPathComponent("ieo_research", isDirectory: true)
        try FileManager.default.createDirectory(at: misplaced, withIntermediateDirectories: true)
        let evidence = misplaced.appendingPathComponent("market-structure.md")
        try Data("supply demand market equilibrium".utf8).write(to: evidence)

        let record = try FileMover.move(
            misplaced,
            to: root,
            preferredFileName: "IEO经济学竞赛"
        )
        let relocated = URL(fileURLWithPath: record.destinationPath, isDirectory: true)
        guard relocated.lastPathComponent == "IEO经济学竞赛",
              FileManager.default.fileExists(
                atPath: relocated.appendingPathComponent("market-structure.md").path
              ),
              !FileManager.default.fileExists(atPath: misplaced.path)
        else { throw SelfTestError.failed("whole-folder relocation") }

        try FileMover.undo(record)
        guard FileManager.default.fileExists(atPath: evidence.path),
              !FileManager.default.fileExists(atPath: relocated.path)
        else { throw SelfTestError.failed("whole-folder relocation undo") }
    }

    private static func testGenericBridgeCannotContaminateNamedProject() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let modeling = root.appendingPathComponent("建模2.docx")
        let discussion = root.appendingPathComponent("金融数据问题讨论.md")
        let unrelated = root.appendingPathComponent("van Linden.docx")
        let first = ExtractedContent(
            text: "投资组合模型在风险约束下优化股票资产配置，使预期收益最大，并讨论标准差。",
            kind: "Office", summary: "投资组合风险收益优化模型"
        )
        let second = ExtractedContent(
            text: "Markowitz portfolio optimization uses stock and bank asset constraints for expected return and volatility risk.",
            kind: "Markdown", summary: "portfolio model"
        )
        // Deliberately shares broad finance words with the project but lacks
        // its optimization/model intent, simulating a graph bridge.
        let third = ExtractedContent(
            text: "A general discussion of risk, return, stock markets, assets and public information.",
            kind: "Office", summary: "general article"
        )
        let inputs = [modeling, discussion, unrelated]
        let suggestions = inputs.map {
            FileSuggestion(id: UUID(), source: $0, destinationFolder: root, proposedFolderName: "", reason: "保留", summary: "", confidence: 0.5, createsFolder: false, detectedAt: Date())
        }
        let resolved = RelatedFileConsensus.consolidate(
            suggestions,
            contents: [modeling.path: first, discussion.path: second, unrelated.path: third],
            roots: [root]
        )
        guard resolved[0].finalDestinationFolder.lastPathComponent == "数学建模进阶课",
              resolved[1].finalDestinationFolder.lastPathComponent == "数学建模进阶课",
              resolved[2].finalDestinationFolder.standardizedFileURL == root.standardizedFileURL
        else { throw SelfTestError.failed("generic graph bridge contamination") }
    }

    private static func testFileNameSuggestionAndRename() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("hw3.pdf")
        try Data("physics homework".utf8).write(to: source)
        let content = ExtractedContent(
            text: "AP Physics C: Mechanics Homework #3 force motion energy momentum",
            kind: "PDF",
            summary: "AP Physics C mechanics homework 3"
        )
        guard let academic = AcademicSubjectClassifier.classify(source: source, content: content),
              academic.folderName == "物理",
              let naming = FileNameSuggester.suggest(source: source, content: content, academic: academic),
              naming.fileName == "AP Physics C_Mechanics_Homework 3.pdf"
        else { throw SelfTestError.failed("content-aware filename suggestion") }
        let record = try FileMover.move(source, to: root, preferredFileName: naming.fileName)
        guard URL(fileURLWithPath: record.destinationPath).lastPathComponent == naming.fileName else {
            throw SelfTestError.failed("confirmed rename")
        }
        try FileMover.undo(record)
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw SelfTestError.failed("rename undo")
        }

        let cases: [(String, String, String?)] = [
            ("scan001.PDF", "Robotics Seminar: Speaker A. Venue: Lecture Hall. 2026-11-05.", "Seminar_2026-11-05.PDF"),
            ("未命名", "数学研讨会通知。主讲人将介绍最新的研究，议程见附件。", "研讨会"),
            ("未命名.pdf", "城市水文研讨会 主讲人介绍，随后交流。议程包括报告和提问。", "研讨会.pdf"),
            ("download.pdf", "Graduate Seminar Speaker: Dr. Rowan. Agenda: discussion of water quality.", "Seminar.pdf"),
            ("document2.pdf", "Seminar on Marine Ecology", "Seminar.pdf"),
            ("doc5.pdf", "Welcome to the annual review. We attended a seminar on Friday.", nil),
            ("scan4.pdf", "Statistics lecture notes. Today's sampling and regression problem cites a seminar by the speaker.", "Statistics_Lecture Notes.pdf"),
            ("scan6.pdf", "Receipt: registration fee paid for a seminar. Total due $40.", "Receipt.pdf"),
            ("file3.txt", "Meeting minutes: The team is considering seminar venues. Agenda: next actions.", "Meeting Minutes.txt"),
            ("文件3.txt", "会议纪要：本周讨论研讨会场地。参会人将核对待办事项。", "会议记录.txt"),
            ("scan.pdf", "发票号码和税额已核对。价税合计人民币四十元。", "发票.pdf"),
            ("hw3.pdf", "AP物理C 力学作业3。请说明动量守恒原理。", "AP物理C_力学_作业3.pdf"),
            ("DNA.pdf", "Seminar on heredity. Speaker: visiting fellow.", nil),
            ("春分.pdf", "本次研讨会的主讲人将介绍节气。", nil),
            ("Workshop schedule for the spring research series.pdf", "Seminar on marine ecology", nil)
        ]
        for (original, body, expected) in cases {
            let item = root.appendingPathComponent(original)
            let sample = ExtractedContent(text: body, kind: "text", summary: "")
            let subject = AcademicSubjectClassifier.classify(source: item, content: sample)
            let proposed = FileNameSuggester.suggest(source: item, content: sample, academic: subject)?.fileName
            guard proposed == expected else {
                throw SelfTestError.failed("document-language filename: " + original + " -> " + (proposed ?? "nil"))
            }
        }

        let scan = root.appendingPathComponent("scan001.pdf")
        let invoice = ExtractedContent(
            text: "Invoice number A-102. Amount due and tax. Date 2026-10-16.",
            kind: "PDF / OCR",
            summary: "invoice amount due tax"
        )
        guard FileNameSuggester.suggest(
            source: scan, content: invoice, academic: nil
        )?.fileName == "Invoice_2026-10-16.pdf" else {
            throw SelfTestError.failed("non-academic filename suggestion")
        }
    }

    private static func testSensitiveContentRedactionAndNaming() throws {
        let raw = #"{"accessToken":"eyJheader.payload.signature","sessionToken":"private-session-value-123456"}"#
        let result = SensitiveContentSanitizer.sanitize(raw)
        guard result.detected,
              !result.text.contains("private-session-value-123456"),
              !result.text.contains("eyJheader.payload.signature")
        else { throw SelfTestError.failed("sensitive credential redaction") }

        let content = ExtractedContent(
            text: result.text,
            kind: "Office 文档",
            summary: "检测到敏感账号凭证；具体值已隐藏。",
            signals: ["Office XML内容", "敏感凭证值已隐藏"]
        )
        guard FileNameSuggester.suggest(
            source: URL(fileURLWithPath: "/tmp/1009.docx"),
            content: content,
            academic: nil
        )?.fileName == "敏感账号凭证_请勿分享.docx"
        else { throw SelfTestError.failed("sensitive credential filename suggestion") }

        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("1009.docx")
        let wrongMemory = LearningStore.Recommendation(
            destination: root.appendingPathComponent("adv_econ", isDirectory: true),
            confidence: 0.99,
            evidence: "two confirmations",
            approvals: 2,
            rejections: 0
        )
        let engine = SuggestionEngine()
        guard let intent = engine.strongContentIntent(for: source, content: content),
              intent.folderName == "敏感资料",
              !engine.acceptsPersonalMemory(
                  wrongMemory, academicMatch: nil, contentIntent: intent
              )
        else { throw SelfTestError.failed("sensitive intent must outrank personal memory") }
        let suggestion = engine.suggest(
            for: source,
            content: content,
            roots: [root],
            allowCreatingFolder: true
        )
        guard suggestion.finalDestinationFolder.lastPathComponent == "敏感资料",
              suggestion.createsFolder,
              suggestion.confidence >= 0.99
        else { throw SelfTestError.failed("sensitive content routing") }
    }

    private static func testReleaseUpdateOrdering() throws {
        guard UpdateChecker.isNewer(candidate: "v1.2.0-preview.4", than: "v1.2.0-preview.3"),
              !UpdateChecker.isNewer(candidate: "v1.2.0-preview.4", than: "v1.2.0-preview.4"),
              UpdateChecker.isNewer(candidate: "v1.2.0-preview.4", than: "v1.2.0"),
              UpdateChecker.latestFromAtomDocument(
                  "<entry><link href=\"https://github.com/sambringsluck/SavePilot/releases/tag/v1.2.0-preview.8\"/></entry>",
                  currentTag: "v1.2.0-preview.7"
              )?.version == "1.2.0-preview.8"
        else { throw SelfTestError.failed("release update ordering") }
    }

    private static func testStandaloneIEOProjectRouting() throws {
        let plain = ExtractedContent(text: "Microeconomics problem set on demand elasticity and equilibrium.",
                                     kind: "text", summary: "Course worksheet")
        let unbranded = URL(fileURLWithPath: "/tmp/worksheet.pdf")
        guard DocumentRelationshipEngine.specificTopicName(for: unbranded, content: plain) == nil,
              DocumentRelationshipEngine.specificTopicName(for: URL(fileURLWithPath: "/tmp/AP Economics homework.pdf"),
                                                           content: plain) == nil,
              DocumentRelationshipEngine.compare(lhsURL: unbranded, lhs: plain,
                  rhsURL: URL(fileURLWithPath: "/tmp/IEO-paper.pdf"), rhs: plain)?.topicName == nil
        else { throw SelfTestError.failed("a named competition needs project identity") }
        let source = URL(fileURLWithPath: "/tmp/[Senior] IEO China 2026 Practice Chamber with Answers.pdf")
        let content = ExtractedContent(
            text: "Economics Principles opportunity cost market supply demand elasticity GDP",
            kind: "PDF / OCR",
            summary: "IEO China Senior Division economics practice questions"
        )
        guard DocumentRelationshipEngine.specificTopicName(for: source, content: content)
                == "IEO经济学竞赛",
              let academic = AcademicSubjectClassifier.classify(source: source, content: content),
              academic.folderName == "经济学",
              SuggestionEngine().destinationConflictsWithAcademicTopic(
                URL(fileURLWithPath: "/tmp/物理", isDirectory: true),
                match: academic
              ),
              !SuggestionEngine().destinationConflictsWithAcademicTopic(
                URL(fileURLWithPath: "/tmp/经济学", isDirectory: true),
                match: academic
              )
        else { throw SelfTestError.failed("standalone IEO project routing") }
    }

    private static func testGeneralEvidenceArbitration() throws {
        let engine = SuggestionEngine()
        let cases: [(String, String, String)] = [
            ("AMC Practice Problems.pdf", "mathematics algebra geometry theorem competition practice", "AMC数学竞赛"),
            ("BIOX Research Notes.docx", "biology cell genetics evolution protein research paper", "BIOX生物研究"),
            ("CSX Course Homework.pptx", "computer science algorithm programming database course homework", "CSX计算机课程")
        ]
        for (name, body, expected) in cases {
            let source = URL(fileURLWithPath: "/tmp/\(name)")
            let content = ExtractedContent(text: body, kind: "测试", summary: body)
            guard DocumentRelationshipEngine.specificTopicName(for: source, content: content) == expected else {
                throw SelfTestError.failed("generic project derivation: \(name)")
            }
        }

        let economics = AcademicSubjectClassifier.classify(
            title: "Practice", body: "economics market supply demand elasticity equilibrium GDP"
        )!
        let weakWrongMemory = LearningStore.Recommendation(
            destination: URL(fileURLWithPath: "/tmp/物理", isDirectory: true),
            confidence: 0.67,
            evidence: "one confirmation",
            approvals: 1,
            rejections: 0
        )
        let weakCompatibleMemory = LearningStore.Recommendation(
            destination: URL(fileURLWithPath: "/tmp/经济学", isDirectory: true),
            confidence: 0.67,
            evidence: "one confirmation",
            approvals: 1,
            rejections: 0
        )
        guard !engine.acceptsPersonalMemory(weakWrongMemory, academicMatch: economics),
              engine.acceptsPersonalMemory(weakCompatibleMemory, academicMatch: economics)
        else { throw SelfTestError.failed("general memory/content arbitration") }
    }

    private static func testFolderPathAutocomplete() throws {
        let candidates = [
            "/Users/test/Desktop/adv_econ",
            "/Users/test/Desktop/adv_econ/industrial organization",
            "/Users/test/Documents/经济学",
            "/Users/test/Documents/物理"
        ]
        let matches = FolderPathAutocomplete.matches(query: "adv_econ", candidates: candidates)
        guard matches == Array(candidates.prefix(2)) else {
            throw SelfTestError.failed("folder path autocomplete includes matching descendants")
        }

        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let nested = root
            .appendingPathComponent("adv_econ", isDirectory: true)
            .appendingPathComponent("industrial organization", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let discovered = FolderPathAutocomplete.discover(roots: [root], maximumDirectories: 20)
        let discoveredMatches = FolderPathAutocomplete.matches(
            query: "adv_econ", candidates: discovered
        )
        guard discoveredMatches.contains(nested.path) else {
            throw SelfTestError.failed("folder path autocomplete discovers empty nested folders")
        }

        let largeCandidates = (0..<12_000).map {
            "/Users/test/Documents/course-\($0 / 40)/topic-\($0)"
        } + ["/Users/test/Desktop/adv_econ/industrial organization"]
        let index = FolderPathAutocomplete.Index(paths: largeCandidates)
        for _ in 0..<20 {
            guard index.matches(query: "adv_econ").first == largeCandidates.last else {
                throw SelfTestError.failed("cached folder path index remains accurate at scale")
            }
        }
    }

    private static func testDeepSeekConnectionPayload() throws {
        let data = try DeepSeekRecommender.connectionTestPayload(model: "deepseek-flash")
        guard let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              payload["model"] as? String == "deepseek-flash",
              payload["reasoning_effort"] as? String == "none",
              (payload["thinking"] as? [String: String])?["type"] == "disabled",
              (payload["max_tokens"] as? Int ?? 0) >= 80
        else { throw SelfTestError.failed("DeepSeek connection test disables token-consuming reasoning") }
    }

    private static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("SavePilotTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
