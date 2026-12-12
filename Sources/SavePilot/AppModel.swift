import AppKit
import Darwin
import Foundation
import ServiceManagement

@MainActor
final class AppModel: ObservableObject {
    @Published var watchedFolders: [WatchedFolder] = []
    @Published var destinationRoots: [DestinationRoot] = []
    @Published var suggestions: [FileSuggestion] = []
    @Published var selectedSuggestionID: UUID?
    @Published var moveHistory: [MoveRecord] = []
    @Published var state: ReviewState = .waiting
    @Published var launchAtLogin = false
    @Published var aiBackend: AIBackend = .automatic { didSet { persistAISettings() } }
    @Published var ollamaModel = "qwen3:4b" {
        didSet { persistAISettings() }
    }
    @Published var ollamaEmbeddingModel = "qwen3-embedding:4b" {
        didSet { persistAISettings() }
    }
    @Published var embeddingStatus = ""
    @Published var ollamaSetupStatus = "尚未检测"
    @Published var deepSeekModel = "deepseek-flash" {
        didSet { persistAISettings() }
    }
    @Published var deepSeekSendDetailedContent = false {
        didSet { persistAISettings() }
    }
    @Published var deepSeekAPIKeyDraft = ""
    @Published private var deepSeekSessionKey: String?
    var hasDeepSeekSessionKey: Bool { deepSeekSessionKey != nil }
    @Published var deepSeekStatus = ""
    @Published var autoScanExisting = true {
        didSet { defaults.set(autoScanExisting, forKey: "autoScanExisting") }
    }
    @Published var existingScanStatus = ""
    @Published var folderAuditStatus = ""
    @Published var folderAuditRunning = false
    @Published var learningSummary = ""
    @Published var userProfileSummary = ""
    @Published var folderKnowledgeStatus = ""
    @Published var activeSavePanel: SavePanelContext?
    @Published var preSaveHint: FileSuggestion?
    @Published var accessibilityGranted = SavePanelObserver.accessibilityGranted
    @Published var fullDiskAccessGranted = false
    @Published var watchedFoldersReadable = false
    @Published var lastPermissionCheck: Date?
    @Published var showWelcome = false
    @Published var availableUpdate: AppUpdateInfo?
    @Published var updateCheckStatus = ""
    @Published var updateCheckRunning = false
    @Published private(set) var knownFolderPaths: [String] = []

    private var monitor: FolderMonitor?
    private var savePanelObserver: SavePanelObserver?
    private let engine = SuggestionEngine()
    private let learningStore = LearningStore()
    private let userProfileStore = UserProfileStore()
    private let defaults = UserDefaults.standard
    private var preparedKnowledge: FolderKnowledgeIndex.Prepared?
    private var profileGeneration = 0
    private var folderKnowledgeProfiles = FolderKnowledgeIndex.load() {
        didSet {
            preparedKnowledge = nil
            profileGeneration += 1
        }
    }
    private var pendingURLs: [(url: URL, allowExisting: Bool)] = []
    private var processingQueue = false
    private var recentContentByPath: [String: ExtractedContent] = [:]
    private let relationshipGraph = RelationshipGraphCache()
    private let signatureCache = DocumentRelationshipEngine.SignatureCache()
    private let reviewedFiles = ReviewedFileStore()
    private var contentRevisions: [String: ContentRevision] = [:]

    private var reviewExtractionSignals: [UUID: [String]] = [:]
    private var publishedRevisions: [UUID: ContentRevision] = [:]

    private var hasStartedInitialAnalysis = false
    private var relationshipScanTask: Task<Void, Never>?
    private var folderPathSearchIndex = FolderPathAutocomplete.Index(paths: [])

    init() {
        loadSettings()
        refreshPathAutocompleteIndex()
        showWelcome = !defaults.bool(forKey: "didCompleteWelcome")
        learningSummary = learningStore.summary
        userProfileSummary = userProfileStore.snapshot.summary
        launchAtLogin = SMAppService.mainApp.status == .enabled
        let monitor = FolderMonitor { [weak self] url in
            Task { @MainActor in self?.enqueueFile(url) }
        }
        self.monitor = monitor
        let observer = SavePanelObserver { [weak self] context in
            Task { @MainActor in await self?.handleSavePanel(context) }
        }
        self.savePanelObserver = observer
        observer.start()
        restartMonitoring()
        refreshPermissions()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard let self, !self.showWelcome else { return }
            await self.startInitialAnalysis()
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            await self?.checkForUpdates()
        }
    }

    func checkOllamaSetup() async {
        ollamaSetupStatus = "正在检测 Ollama 与高精度模型…"
        ollamaSetupStatus = await OllamaRecommender.setupStatus(
            requiredModels: [ollamaEmbeddingModel, ollamaModel]
        )
    }

    var pendingCount: Int { suggestions.count }

    func pathSuggestions(for query: String, limit: Int = 8) -> [String] {
        folderPathSearchIndex.matches(query: query, limit: limit)
    }

    func checkForUpdates(manual: Bool = false) async {
        guard !updateCheckRunning else { return }
        updateCheckRunning = true
        if manual { updateCheckStatus = "正在检查…" }
        defer { updateCheckRunning = false }
        do {
            availableUpdate = try await UpdateChecker.latest()
            if manual {
                updateCheckStatus = availableUpdate == nil ? "当前已经是最新版本" : "发现新版本 \(availableUpdate!.version)"
            }
        } catch {
            if manual { updateCheckStatus = "更新检查失败：\(error.localizedDescription)" }
        }
    }

    func downloadAvailableUpdate() {
        guard let url = availableUpdate?.downloadURL else { return }
        NSWorkspace.shared.open(url)
    }

    func openUpdateReleasePage() {
        guard let url = availableUpdate?.releaseURL else { return }
        NSWorkspace.shared.open(url)
    }

    func restartMonitoring() {
        monitor?.start(folders: watchedFolders.map(\.url))
        state = suggestions.isEmpty ? .waiting : .ready
    }

    func addWatchedFolder() {
        guard let url = chooseFolder(prompt: "选择要监听的新文件入口") else { return }
        guard !watchedFolders.contains(where: { $0.path == url.path }) else { return }
        watchedFolders.append(WatchedFolder(path: url.path))
        persistSettings()
        restartMonitoring()
        refreshPathAutocompleteIndex()
    }

    func addDestinationRoot() {
        guard let url = chooseFolder(prompt: "选择文件归档根目录") else { return }
        guard !destinationRoots.contains(where: { $0.path == url.path }) else { return }
        destinationRoots.append(DestinationRoot(path: url.path))
        persistSettings()
        refreshPathAutocompleteIndex()
    }

    func enableWholeHomeMonitoring() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        watchedFolders = [WatchedFolder(path: home.path)]
        persistSettings()
        restartMonitoring()
        refreshPathAutocompleteIndex()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = SMAppService.mainApp.status == .enabled
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            state = .error("无法更新登录启动设置：\(error.localizedDescription)")
        }
    }

    func requestAccessibility() {
        SavePanelObserver.requestAccessibility()
        SavePanelObserver.openAccessibilitySettings()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.refreshPermissions()
        }
    }

    func openFullDiskAccessSettings() {
        SavePanelObserver.openFullDiskAccessSettings()
    }

    func refreshPermissions() {
        accessibilityGranted = SavePanelObserver.accessibilityGranted
        fullDiskAccessGranted = SavePanelObserver.fullDiskAccessGranted()
        watchedFoldersReadable = SavePanelObserver.watchedFoldersReadable(watchedFolders.map(\.url))
        lastPermissionCheck = Date()
        SavePanelObserver.writeDiagnostics(SystemPermissionSnapshot(
            accessibility: accessibilityGranted,
            fullDiskAccess: fullDiskAccessGranted,
            watchedFoldersReadable: watchedFoldersReadable,
            checkedAt: lastPermissionCheck ?? Date(),
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版"
        ))
    }

    func completeWelcome() {
        defaults.set(true, forKey: "didCompleteWelcome")
        showWelcome = false
        Task { await startInitialAnalysis() }
    }

    private func startInitialAnalysis() async {
        guard !hasStartedInitialAnalysis else { return }
        hasStartedInitialAnalysis = true
        let hadCachedProfiles = !folderKnowledgeProfiles.isEmpty
        // A warm launch can classify immediately from the last good index while
        // a refreshed snapshot is built in the background for future files.
        if hadCachedProfiles, autoScanExisting { analyzeExistingFiles(limit: 12) }
        async let setup: Void = checkOllamaSetup()
        await refreshFolderKnowledge(reuseUnchanged: true)
        if !hadCachedProfiles, autoScanExisting { analyzeExistingFiles(limit: 12) }
        await setup
    }

    func copyPreSaveDestination() {
        guard let hint = preSaveHint, hint.reviewAction.moves else { return }
        let path = hint.finalDestinationFolder.path
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
    }

    func removeWatchedFolder(_ folder: WatchedFolder) {
        watchedFolders.removeAll { $0 == folder }
        persistSettings()
        restartMonitoring()
        refreshPathAutocompleteIndex()
    }

    func removeDestinationRoot(_ root: DestinationRoot) {
        guard destinationRoots.count > 1 else { return }
        destinationRoots.removeAll { $0 == root }
        persistSettings()
        refreshPathAutocompleteIndex()
    }

    func analyzeExistingFiles(limit: Int = 100) {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey]
        let scanFolders = effectiveExistingScanFolders()
        var groups: [[(url: URL, modified: Date)]] = []
        for folder in scanFolders {
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            var group: [(url: URL, modified: Date)] = []
            for file in files where !FolderMonitor.shouldIgnore(path: file.path) {
                let values = try? file.resourceValues(forKeys: keys)
                guard values?.isRegularFile == true else { continue }
                group.append((file, values?.contentModificationDate ?? .distantPast))
            }
            groups.append(group.sorted { $0.modified > $1.modified })
        }
        let totalCount = groups.reduce(0) { $0 + $1.count }
        // Keep reviewed documents as possible evidence for their peers while
        // allocating every review slot to a file version still awaiting a decision.
        let eligibleGroups = groups.map { $0.filter { !reviewedFiles.contains($0.url) } }
        let safeLimit = max(1, limit)
        let quota = max(1, safeLimit / max(1, groups.count))
        var selected: [(url: URL, modified: Date)] = []
        for group in eligibleGroups {
            selected.append(contentsOf: group.prefix(quota))
        }
        if selected.count < safeLimit {
            let alreadySelected = Set(selected.map { $0.url.standardizedFileURL.path })
            let remaining = eligibleGroups.flatMap { $0 }
                .filter { !alreadySelected.contains($0.url.standardizedFileURL.path) }
                .sorted { $0.modified > $1.modified }
            selected.append(contentsOf: remaining.prefix(safeLimit - selected.count))
        }
        let filesToQueue = Array(selected.prefix(safeLimit))
        guard !filesToQueue.isEmpty else {
            relationshipScanTask?.cancel()
            existingScanStatus = "没有发现需要分析的现有文件"
            return
        }
        // Relationship inference must not depend on queue order. Pre-read a
        // larger but bounded, root-balanced corpus before publishing the first
        // suggestion. Mix recent and evenly-spaced historical files so one
        // recent burst cannot redefine the user's whole relationship graph.
        let corpusLimit = min(totalCount, min(240, max(160, safeLimit * 2)))
        var corpus: [(url: URL, modified: Date)] = []
        var corpusPaths = Set<String>()
        let perGroupTarget = max(1, Int(ceil(Double(corpusLimit) / Double(max(1, groups.count)))))
        var balancedGroups: [[(url: URL, modified: Date)]] = []
        for group in groups where !group.isEmpty {
            let target = min(group.count, perGroupTarget)
            let recentCount = min(target, max(8, target / 2))
            var sampled: [(url: URL, modified: Date)] = []
            var sampledPaths = Set<String>()
            for candidate in group.prefix(recentCount) {
                if sampledPaths.insert(candidate.url.standardizedFileURL.path).inserted { sampled.append(candidate) }
            }
            let historicalSlots = target - recentCount
            if historicalSlots > 0 {
                for slot in 0..<historicalSlots {
                    let position = Int(
                        (Double(slot + 1) / Double(historicalSlots + 1)) * Double(group.count - 1)
                    )
                    let candidate = group[position]
                    if sampledPaths.insert(candidate.url.standardizedFileURL.path).inserted { sampled.append(candidate) }
                }
            }
            balancedGroups.append(sampled)
        }
        let maximumDepth = balancedGroups.map(\.count).max() ?? 0
        for depth in 0..<maximumDepth {
            for sampled in balancedGroups where sampled.indices.contains(depth) {
                let candidate = sampled[depth]
                if corpusPaths.insert(candidate.url.standardizedFileURL.path).inserted { corpus.append(candidate) }
            }
        }
        if corpus.count < corpusLimit {
            for candidate in groups.flatMap({ $0 }).sorted(by: { $0.modified > $1.modified }) {
                guard corpus.count < corpusLimit else { break }
                if corpusPaths.insert(candidate.url.standardizedFileURL.path).inserted { corpus.append(candidate) }
            }
        }
        let relationshipCorpus = Array(corpus.prefix(corpusLimit))
        let immediateCorpus = Array(relationshipCorpus.prefix(min(96, relationshipCorpus.count)))
        let enrichmentCorpus = Array(relationshipCorpus.dropFirst(immediateCorpus.count))
        existingScanStatus = "发现 \(totalCount) 个现有文件，正在预读 \(immediateCorpus.count) 个文件并建立关系图…"
        relationshipScanTask?.cancel()
        relationshipScanTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.preloadRelationshipContent(immediateCorpus)
            guard !Task.isCancelled else { return }
            self.trimRelationshipCorpus(keeping: Set(filesToQueue.map { $0.url.standardizedFileURL.path }))
            self.existingScanStatus = enrichmentCorpus.isEmpty
                ? "关系图已就绪；已从 \(groups.count) 个入口均衡加入 \(filesToQueue.count) 个到分析队列"
                : "核心关系图已就绪；正在后台扩充到 \(relationshipCorpus.count) 个文件"
            for candidate in filesToQueue { self.enqueueFile(candidate.url, allowExisting: true) }
            guard !enrichmentCorpus.isEmpty else { return }
            await self.preloadRelationshipContent(enrichmentCorpus)
            guard !Task.isCancelled else { return }
            self.trimRelationshipCorpus(keeping: Set(filesToQueue.map { $0.url.standardizedFileURL.path }))
            self.publishConsensus(roots: self.effectiveDestinationURLs(), includeSeries: false)
            self.existingScanStatus = "关系图已扩充到 \(relationshipCorpus.count) 个文件；当前建议已重新校准"
        }
    }

    @discardableResult
    func chooseAndAuditFolder() -> Bool {
        guard let folder = chooseFolder(prompt: "选择要检查主题一致性的文件夹") else { return false }
        Task { await auditFolder(folder) }
        return true
    }

    func rebuildFolderKnowledge() {
        Task { await refreshFolderKnowledge() }
    }

    func confirm(_ suggestion: FileSuggestion, fileName rawFileName: String? = nil,
                 expecting displayed: FileSuggestion.ReviewChoice? = nil) {
        guard canReview(suggestion) else { return }
        if let prerequisite = relocationPrerequisite(for: suggestion) {
            state = .error("请先处理文件夹“\(prerequisite.source.lastPathComponent)”的迁移建议；完成后本文件会自动使用其实际新路径。")
            return
        }
        state = .moving
        do {
            let originalQueuedSuggestion = suggestions.first { $0.id == suggestion.id }
            let plannedDirectoryPath = originalQueuedSuggestion.flatMap { queued -> URL? in
                (try? queued.source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                    ? queued.finalDestinationURL
                    : nil
            }
            let choice = suggestion.reviewChoice(for: suggestion.finalDestinationFolder, name: rawFileName ?? suggestion.proposedFileName)
            let approvedFileName = choice.fileName
            guard displayed == nil || displayed == choice else {
                state = .error("目标目录已改变，请重新核对整理方案。")
                return
            }
            guard choice.folder.path != "/" else {
                state = .error("请选择根目录以外的目标文件夹。")
                return
            }
            let saved: Bool
            if choice.action == .keep {
                if let plannedDirectoryPath {
                    suggestions = SuggestionDependencyResolver.retargetDependents(
                        in: suggestions, from: plannedDirectoryPath, to: suggestion.source,
                        reasonSuffix: "；已保留原文件夹，目标已同步为当前位置"
                    )
                }
                saved = reviewedFiles.record(suggestion.source)
            } else {
                let record = try FileMover.move(
                    suggestion.source, to: choice.folder, preferredFileName: approvedFileName
                )
                let actual = URL(fileURLWithPath: record.destinationPath)
                saved = reviewedFiles.record(actual)
                moveHistory.insert(record, at: 0)
                if let plannedDirectoryPath {
                    reviewedFiles.relocateChildren(from: suggestion.source, to: actual)
                    suggestions = SuggestionDependencyResolver.retargetDependents(
                        in: suggestions, from: plannedDirectoryPath, to: actual,
                        reasonSuffix: "；候选文件夹已迁移，目标已同步为实际落地路径"
                    )
                }
                persistHistory()
            }
            if let originalQueuedSuggestion,
               FileSuggestion.resolvedReviewFolder(originalQueuedSuggestion.finalDestinationFolder).path != choice.folder.path {
                learningStore.recordRejection(source: suggestion.source, summary: suggestion.summary,
                                              destination: originalQueuedSuggestion.finalDestinationFolder)
            }
            learningStore.record(
                source: suggestion.source,
                summary: suggestion.summary,
                destination: choice.folder,
                proposedFileName: suggestion.proposedFileName,
                approvedFileName: approvedFileName
            )
            learningSummary = learningStore.summary
            removeSuggestion(suggestion)
            finishReview(saved: saved)
            Task { await updateKnowledgeProfile(for: choice.folder) }
        } catch {
            state = .error(error.localizedDescription)
        }
    }

    func chooseAndConfirm(_ suggestion: FileSuggestion, fileName: String? = nil) {
        guard let folder = chooseFolder(prompt: "选择最终存放位置") else { return }
        confirmEditedPath(folder.path, fileName: fileName, for: suggestion)
    }

    func confirmEditedPath(_ rawPath: String, fileName: String? = nil, for suggestion: FileSuggestion,
                           expecting displayed: FileSuggestion.ReviewChoice? = nil) {
        guard canReview(suggestion) else { return }
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let expanded = (trimmed as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/"), expanded != "/" else {
            state = .error("请输入有效的绝对文件夹路径，例如 ~/Documents/项目资料。")
            return
        }
        let folder = FileSuggestion.resolvedReviewFolder(URL(fileURLWithPath: expanded, isDirectory: true))
        if folder.path == FileSuggestion.resolvedReviewFolder(suggestion.finalDestinationFolder).path {
            confirm(suggestion, fileName: fileName, expecting: displayed)
            return
        }
        let updated = FileSuggestion(
            id: suggestion.id,
            source: suggestion.source,
            destinationFolder: folder,
            proposedFolderName: "",
            reason: "由你直接修改路径；这次纠正会加入个人训练记忆",
            summary: suggestion.summary,
            confidence: 1,
            createsFolder: !FileManager.default.fileExists(atPath: folder.path),
            detectedAt: suggestion.detectedAt,
            proposedFileName: suggestion.proposedFileName
        )
        confirm(updated, fileName: fileName, expecting: displayed)
    }

    /// An action from an old review row must not move or teach from the file
    /// that subsequently replaced it at the same path.
    private func canReview(_ suggestion: FileSuggestion) -> Bool {
        guard suggestions.contains(where: { $0.id == suggestion.id && $0.source == suggestion.source }) else {
            return false
        }
        if let previous = publishedRevisions[suggestion.id], previous != ContentRevision(suggestion.source) {
            removeSuggestion(suggestion)
            state = .error("文件已修改或移除，请等待写入完成后重新分析，或扫描现有文件。")
            return false
        }
        return true
    }

    func extractionSignals(for suggestion: FileSuggestion) -> [String] {
        reviewExtractionSignals[suggestion.id] ?? []
    }

    private func appendReview(_ suggestion: FileSuggestion, signals: [String]) {
        reviewExtractionSignals[suggestion.id] = signals
        suggestions.append(suggestion)
    }

    private func removeSuggestion(_ suggestion: FileSuggestion) {
        suggestions.removeAll { $0.id == suggestion.id }
        publishedRevisions[suggestion.id] = nil
        reviewExtractionSignals[suggestion.id] = nil
        relationshipGraph.discard(from: suggestion.source)
    }

    func dismiss(_ suggestion: FileSuggestion) {
        guard canReview(suggestion) else { return }
        learningStore.recordRejection(
            source: suggestion.source,
            summary: suggestion.summary,
            destination: suggestion.finalDestinationFolder
        )
        learningSummary = learningStore.summary
        let saved = reviewedFiles.record(suggestion.source)
        if (try? suggestion.source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            suggestions = SuggestionDependencyResolver.retargetDependents(
                in: suggestions,
                from: suggestion.finalDestinationURL,
                to: suggestion.source,
                reasonSuffix: "；你已拒绝候选文件夹迁移，目标已回退到该文件夹当前位置"
            )
        }
        removeSuggestion(suggestion)
        finishReview(saved: saved)
    }

    private func finishReview(saved: Bool) {
        state = saved ? (suggestions.isEmpty ? .waiting : .ready)
                      : .error("已处理该项目，但无法保存审核记录，下次扫描时可能再次出现。")
    }

    func undoLastMove() {
        guard let record = moveHistory.first else { return }
        do {
            try FileMover.undo(record)
            let restored = URL(fileURLWithPath: record.sourcePath)
            let previous = URL(fileURLWithPath: record.destinationPath)
            if (try? restored.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                reviewedFiles.relocateChildren(from: previous, to: restored)
            }
            reviewedFiles.forget(restored)
            reviewedFiles.forget(previous)
            moveHistory.removeFirst()
            persistHistory()
        } catch {
            state = .error(error.localizedDescription)
        }
    }

    func relocationPrerequisite(for suggestion: FileSuggestion) -> FileSuggestion? {
        SuggestionDependencyResolver.relocationPrerequisite(for: suggestion, in: suggestions)
    }

    func resetLearning() {
        learningStore.reset()
        userProfileStore.resetObservations()
        learningSummary = learningStore.summary
        userProfileSummary = userProfileStore.snapshot.summary
    }


    func useDeepSeekKeyForSession() {
        let key = deepSeekAPIKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        deepSeekSessionKey = key
        deepSeekAPIKeyDraft = ""
        deepSeekStatus = "密钥已启用，退出 SavePilot 后自动清除"
    }

    func clearDeepSeekSessionKey() {
        deepSeekSessionKey = nil
        deepSeekAPIKeyDraft = ""
        deepSeekStatus = "已清除本次会话的密钥"
    }

    func testDeepSeekConnection() {
        guard let key = deepSeekSessionKey else {
            deepSeekStatus = "请先为本次会话输入 API Key"
            return
        }
        deepSeekStatus = "正在连接 DeepSeek…"
        Task { [weak self] in
            guard let self else { return }
            let result = await DeepSeekRecommender.test(apiKey: key, model: self.deepSeekModel)
            guard self.deepSeekSessionKey == key else { return }
            self.deepSeekStatus = result
        }
    }

    func sourceForSharing(_ suggestion: FileSuggestion, asSeen displayedRevision: ContentRevision?) -> URL? {
        guard suggestions.contains(where: { $0.id == suggestion.id && $0.source == suggestion.source }),
              let expected = publishedRevisions[suggestion.id] ?? displayedRevision,
              ContentRevision(suggestion.source) == expected,
              FileManager.default.isReadableFile(atPath: suggestion.source.path) else { return nil }
        return suggestion.source
    }

    func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func enqueueFile(_ url: URL, allowExisting: Bool = false) {
        let path = url.standardizedFileURL.path
        guard !reviewedFiles.contains(url), !pendingURLs.contains(where: { $0.url.standardizedFileURL.path == path }) else { return }
        if let suggestion = suggestions.first(where: { $0.source.standardizedFileURL.path == path }) {
            // A stable write can replace the file while its suggestion is still in review.
            // Folder relocation proposals and other rows without an extracted file are independent.
            guard let previous = publishedRevisions[suggestion.id], let current = ContentRevision(url),
                  previous != current else { return }
            removeSuggestion(suggestion)
        }
        pendingURLs.append((url, allowExisting))
        guard !processingQueue else { return }
        processingQueue = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            while !self.pendingURLs.isEmpty {
                let next = self.pendingURLs.removeFirst()
                await self.handleNewFile(next.url, allowExisting: next.allowExisting)
            }
            self.processingQueue = false
        }
    }

    private func handleNewFile(_ url: URL, allowExisting: Bool = false) async {
        let personalLibraryPrefix = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library", isDirectory: true).path + "/"
        guard !url.standardizedFileURL.path.hasPrefix(personalLibraryPrefix),
              !FolderMonitor.shouldIgnore(path: url.path),
              FileManager.default.fileExists(atPath: url.path),
              !reviewedFiles.contains(url),
              !suggestions.contains(where: { $0.source.path == url.path })
        else { return }

        if !allowExisting {
            let age = Date().timeIntervalSince((try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
            guard age < 120 else { return }
        }

        state = .analyzing(url.lastPathComponent)
        let roots = effectiveDestinationURLs()
        let path = url.standardizedFileURL.path
        let content: ExtractedContent
        let revision = ContentRevision(url)
        if let revision, revision == contentRevisions[path], let cached = recentContentByPath[path] {
            content = cached
        } else {
            content = await Task.detached(priority: .userInitiated) {
                await ContentExtractor.extract(from: url)
            }.value
        }
        guard ContentRevision(url) == revision else {
            // The stable-file monitor will enqueue the completed write.
            recentContentByPath[path] = nil
            contentRevisions[path] = nil
            state = .ready
            return
        }
        recentContentByPath[path] = content
        contentRevisions[path] = revision
        trimRelationshipCorpus(keeping: [url.standardizedFileURL.path])
        let suggestionEngine = engine
        let userProfile = userProfileStore.snapshot
        let profiles = folderKnowledgeProfiles
        let generation = profileGeneration
        let cached = preparedKnowledge
        let (analysis, prepared) = await Task.detached(priority: .userInitiated) {
            let analysis = suggestionEngine.analyze(source: url, content: content, profile: userProfile)
            return (analysis, cached ?? FolderKnowledgeIndex.Prepared(profiles: profiles))
        }.value
        // A refresh may have completed while this file was being analyzed.
        if generation == profileGeneration { preparedKnowledge = prepared }
        let academicTopic = analysis.academic
        let contentIntent = analysis.intent
        let isResearchSubmission = analysis.submission != nil
        let retrievedMemory = learningStore.recommendation(for: url, content: content, roots: roots)
        let learned = retrievedMemory.flatMap { memory -> LearningStore.Recommendation? in
            if isResearchSubmission { return memory.matchesResearchProject ? memory : nil }
            return suggestionEngine.acceptsPersonalMemory(
                memory, academicMatch: academicTopic, contentIntent: contentIntent
            ) ? memory : nil
        }
        var knowledgeCandidate = learned == nil && !isResearchSubmission ? await Task.detached(priority: .userInitiated) {
            FolderKnowledgeIndex.recommend(source: url, content: content, prepared: prepared)
        }.value : nil
        let clearLocal = aiBackend == .automatic && OllamaRecommender.canSkipModelReview(knowledgeCandidate)
        var embeddingShortlist: [FolderKnowledgeProfile] = []
        var rejectedModelPaths: Set<String> = []
        if !isResearchSubmission, learned == nil, !clearLocal,
           aiBackend == .ollama || aiBackend == .automatic {
            embeddingStatus = "Ollama embedding 正在检索最相关的本地目录…"
            if let shortlist = await OllamaEmbeddingRetriever.shared.shortlist(
                source: url,
                content: content,
                profiles: profiles,
                model: ollamaEmbeddingModel
            ) {
                embeddingShortlist = shortlist
                // Keep corpus-wide competition and purpose gates when a local
                // winner exists. Otherwise evaluate the retrieved neighborhood.
                if knowledgeCandidate == nil {
                    knowledgeCandidate = await Task.detached(priority: .userInitiated) {
                        FolderKnowledgeIndex.recommend(source: url, content: content, profiles: shortlist)
                    }.value
                }
                embeddingStatus = knowledgeCandidate == nil
                    ? "Embedding 已召回候选，但证据门控选择拒绝推荐。"
                    : "Embedding 已缩小到 \(shortlist.count) 个候选，并通过本地多证据复核。"
            } else {
                embeddingStatus = "Ollama embedding 不可用或没有拉开候选差距，已安全回退。"
            }
        }
        if learned == nil, !embeddingShortlist.isEmpty,
           aiBackend == .ollama || aiBackend == .automatic,
           let rerank = await OllamaRecommender.rerankFolders(
                source: url,
                content: content,
                profiles: embeddingShortlist,
                model: ollamaModel
           ) {
            knowledgeCandidate = OllamaRecommender.groundedRecommendation(decision: rerank, local: knowledgeCandidate)
            if knowledgeCandidate == nil {
                rejectedModelPaths = Set(embeddingShortlist.map { URL(fileURLWithPath: $0.path).standardizedFileURL.path })
                embeddingStatus = "模型与本地证据未共同支持候选目录。"
            } else {
                embeddingStatus = "本地模型与目录内容证据一致。"
            }
        }
        let strongTitleCategory = analysis.strongTitle
        let knowledge = knowledgeCandidate.flatMap { candidate in
            if let contentIntent {
                return suggestionEngine.destination(
                    candidate.destination,
                    matchesCategoryNamed: contentIntent.folderName
                ) ? candidate : nil
            }
            if let academicTopic {
                if suggestionEngine.destination(
                    candidate.destination,
                    matchesCategoryNamed: academicTopic.folderName
                ) || candidate.evidenceChannels.contains("文件名/专属目录名") {
                    return candidate
                }
                return nil
            }
            guard let strongTitleCategory else { return candidate }
            return suggestionEngine.destination(
                candidate.destination,
                matchesCategoryNamed: strongTitleCategory
            ) ? candidate : nil
        }
        let novelThemeReady = learned == nil && !isResearchSubmission
            ? learningStore.observeNovelTheme(source: url, content: content, topic: analysis.topic)
            : false
        // New folders are restricted to reusable, bounded topic categories.
        // A strong title/body signal may propose one immediately; weaker themes
        // must first recur across three distinct files. Creation still requires
        // an explicit user confirmation.
        let allowCreatingFolder = learned == nil && (analysis.stableFolder != nil || novelThemeReady)
        var contentFallback = await Task.detached(priority: .userInitiated) {
            suggestionEngine.suggest(
                for: url,
                content: content,
                roots: roots,
                allowCreatingFolder: allowCreatingFolder,
                profile: userProfile,
                analysis: analysis
            )
        }.value
        if rejectedModelPaths.contains(contentFallback.finalDestinationFolder.standardizedFileURL.path) {
            contentFallback = FileSuggestion(
                id: contentFallback.id, source: url, destinationFolder: url.deletingLastPathComponent(),
                proposedFolderName: "", reason: "候选目录缺少一致证据，建议保留原位。",
                summary: content.summary, confidence: 0.5, createsFolder: false,
                detectedAt: contentFallback.detectedAt, proposedFileName: contentFallback.proposedFileName
            )
        }
        var fallback = contentFallback
        if let learned {
            fallback = FileSuggestion(
                id: fallback.id,
                source: url,
                destinationFolder: learned.destination,
                proposedFolderName: "",
                reason: "个人记忆：\(learned.evidence)，并结合当前内容得出",
                summary: fallback.summary,
                confidence: learned.confidence,
                createsFolder: false,
                detectedAt: fallback.detectedAt
            )
        } else if let knowledge {
            let terms = knowledge.evidenceTerms.joined(separator: "、")
            let channels = knowledge.evidenceChannels.joined(separator: " + ")
            fallback = FileSuggestion(
                id: fallback.id,
                source: url,
                destinationFolder: knowledge.destination,
                proposedFolderName: "",
                reason: "本地多证据 RAG：\(channels) 一致指向该目录；关键证据“\(terms)”（领先第二候选 \(Int(knowledge.margin * 100)) 分）",
                summary: fallback.summary,
                confidence: knowledge.confidence,
                createsFolder: false,
                detectedAt: fallback.detectedAt
            )
        }
        var suggestion = fallback
        if !isResearchSubmission {
            let refined = await refineSuggestion(
                source: url,
                content: content,
                roots: roots,
                fallback: fallback,
                skipModelRefinement: learned != nil || knowledge != nil || !embeddingShortlist.isEmpty
            )
            suggestion = sanitizeFolderCreation(
                refined,
                fallback: fallback,
                allowCreatingFolder: allowCreatingFolder
            )
            if let group = DocumentRelationshipEngine.namedRecommendation(
                for: url,
                content: content,
                corpus: recentContentByPath,
                cache: signatureCache
            ), let root = roots.first?.standardizedFileURL {
                let target = root.appendingPathComponent(group.topicName, isDirectory: true)
                let exists = FileManager.default.fileExists(atPath: target.path)
                suggestion = FileSuggestion(
                    id: suggestion.id,
                    source: suggestion.source,
                    destinationFolder: exists ? target : root,
                    proposedFolderName: exists ? "" : group.topicName,
                    reason: "文件关系图（发布前校验）：与“\(group.peerNames.joined(separator: "、"))”具有同一结构化主题，直接归入“\(group.topicName)”，不发布较弱的目录近似结果。",
                    summary: suggestion.summary,
                    confidence: max(0.86, group.score),
                    createsFolder: !exists,
                    detectedAt: suggestion.detectedAt,
                    proposedFileName: suggestion.proposedFileName
                )
            }
            suggestion = sanitizeHierarchyConflict(
                suggestion,
                source: url,
                content: content,
                roots: roots,
                prepared: prepared
            )
            suggestion = enforceAcademicBoundary(
                suggestion,
                academicTopic: academicTopic,
                fallback: contentFallback
            )
            suggestion = enforceContentIntentBoundary(
                suggestion,
                contentIntent: contentIntent,
                fallback: contentFallback
            )
            if let directProjectTopic = DocumentRelationshipEngine.specificTopicName(for: url, content: content),
               let root = roots.first?.standardizedFileURL {
                let target = root.appendingPathComponent(directProjectTopic, isDirectory: true)
                let exists = FileManager.default.fileExists(atPath: target.path)
                suggestion = FileSuggestion(
                    id: suggestion.id,
                    source: suggestion.source,
                    destinationFolder: exists ? target : root,
                    proposedFolderName: exists ? "" : directProjectTopic,
                    reason: "专属项目识别：文件名中的项目标识与正文主题共同指向“\(directProjectTopic)”，优先于宽泛学科和目录近似结果。",
                    summary: suggestion.summary,
                    confidence: max(0.92, suggestion.confidence),
                    createsFolder: !exists,
                    detectedAt: suggestion.detectedAt,
                    proposedFileName: suggestion.proposedFileName
                )
            }
        }
        if let fileName = FileNameSuggester.suggest(
            source: url,
            content: content,
            academic: academicTopic,
            preferredSeparator: learningStore.preferredFileNameSeparator
        ) {
            suggestion = FileSuggestion(
                id: suggestion.id,
                source: suggestion.source,
                destinationFolder: suggestion.destinationFolder,
                proposedFolderName: suggestion.proposedFolderName,
                reason: suggestion.reason + "；命名建议：" + fileName.reason,
                summary: suggestion.summary,
                confidence: max(suggestion.confidence, fileName.confidence),
                createsFolder: suggestion.createsFolder,
                detectedAt: suggestion.detectedAt,
                proposedFileName: fileName.fileName
            )
        }
        guard ContentRevision(url) == revision else {
            state = .ready
            return
        }
        guard !suggestions.contains(where: { $0.source.standardizedFileURL.path == path }),
              !reviewedFiles.contains(url) else { return }
        learningSummary = learningStore.summary
        userProfileStore.observe(source: url, content: content)
        userProfileSummary = userProfileStore.snapshot.summary
        suggestion = enforceAcademicBoundary(suggestion, academicTopic: academicTopic, fallback: contentFallback)
        suggestion = enforceContentIntentBoundary(suggestion, contentIntent: contentIntent, fallback: contentFallback)
        appendReview(suggestion, signals: content.signals)
        publishedRevisions[suggestion.id] = revision
        publishConsensus(roots: roots, includeSeries: true)
        let emittedSuggestion = suggestions.first(where: { $0.source == url }) ?? suggestion
        state = .ready
        SavePanelObserver.writeRuntimeDiagnostics(RuntimeDiagnostics(
            lastAnalyzedFile: url.path,
            suggestedDestination: emittedSuggestion.finalDestinationFolder.path,
            pendingSuggestions: suggestions.count,
            processedAt: Date(),
            recentSuggestions: suggestions.suffix(30).map {
                RuntimeDiagnostics.SuggestionSnapshot(
                    file: $0.source.path,
                    destination: $0.finalDestinationFolder.path,
                    reason: $0.reason,
                    confidence: $0.confidence,
                    createsFolder: $0.createsFolder,
                    suggestedFileName: $0.proposedFileName
                )
            }
        ))
    }

    private func publishConsensus(roots: [URL], includeSeries: Bool) {
        let original = suggestions
        let series = includeSeries ? SeriesConsensus.consolidate(original, roots: roots) : original
        let revised = RelatedFileConsensus.consolidate(
            series, contents: recentContentByPath, roots: roots, cache: relationshipGraph
        )
        let profile = userProfileStore.snapshot
        suggestions = zip(original, revised).map { prior, candidate in
            guard prior.finalDestinationFolder.standardizedFileURL != candidate.finalDestinationFolder.standardizedFileURL
                else { return candidate }
            guard let content = recentContentByPath[prior.source.standardizedFileURL.path]
                else { return prior }
            // A peer arriving later can rewrite any earlier row. Validate the
            // proposed destination against that row's own document evidence.
            // A series can share methods or a file format without belonging to the same project.
            if ResearchSubmission(source: prior.source, text: content.text) != nil { return prior }
            let topic = engine.specificTopicMatch(for: prior.source, content: content, profile: profile)
            let intent = engine.strongContentIntent(for: prior.source, content: content)
            let subjectChecked = enforceAcademicBoundary(candidate, academicTopic: topic, fallback: prior)
            return enforceContentIntentBoundary(subjectChecked, contentIntent: intent, fallback: prior)
        }
    }

    private func trimRelationshipCorpus(keeping protectedPaths: Set<String>) {
        guard recentContentByPath.count > 360 else { return }
        let active = Set(suggestions.suffix(120).map { $0.source.standardizedFileURL.path })
            .union(protectedPaths)
        let retained = recentContentByPath.keys.sorted().filter { active.contains($0) }
        var result = Dictionary(uniqueKeysWithValues: retained.compactMap { path in
            recentContentByPath[path].map { (path, $0) }
        })
        for path in recentContentByPath.keys.sorted() where result.count < 320 {
            if let content = recentContentByPath[path] { result[path] = content }
        }
        recentContentByPath = result
        signatureCache.restrict(to: result)
        contentRevisions = contentRevisions.filter { result[$0.key] != nil }
    }

    private func preloadRelationshipContent(_ candidates: [(url: URL, modified: Date)]) async {
        // Keep six reads in flight. One scanned PDF must not stall every
        // subsequent group of text documents while it waits for OCR.
        await withTaskGroup(of: (URL, ContentRevision, ExtractedContent).self) { group in
            var pending = 0
            @MainActor func store(_ result: (URL, ContentRevision, ExtractedContent)) {
                let (url, revision, content) = result
                guard ContentRevision(url) == revision else { return }
                let path = url.standardizedFileURL.path
                recentContentByPath[path] = content
                contentRevisions[path] = revision
            }
            for candidate in candidates {
                guard !Task.isCancelled else { return }
                let url = candidate.url
                let path = url.standardizedFileURL.path
                guard let revision = ContentRevision(url) else {
                    recentContentByPath[path] = nil
                    contentRevisions[path] = nil
                    continue
                }
                if revision == contentRevisions[path], recentContentByPath[path] != nil { continue }
                recentContentByPath[path] = nil
                contentRevisions[path] = nil
                group.addTask { (url, revision, await ContentExtractor.extract(from: url)) }
                pending += 1
                if pending == 6, let result = await group.next() {
                    guard !Task.isCancelled else { return }
                    store(result)
                    pending -= 1
                }
            }
            for await result in group {
                guard !Task.isCancelled else { return }
                store(result)
            }
        }
    }

    private func sanitizeHierarchyConflict(
        _ suggestion: FileSuggestion,
        source: URL,
        content: ExtractedContent,
        roots: [URL],
        prepared: FolderKnowledgeIndex.Prepared
    ) -> FileSuggestion {
        guard let conflict = FolderKnowledgeIndex.hierarchyConflict(
            containing: suggestion.finalDestinationFolder,
            prepared: prepared
        ), let root = roots.first?.standardizedFileURL else { return suggestion }
        let project = DocumentRelationshipEngine.specificTopicName(for: source, content: content)
        let plannedFolder = ensureHierarchyRelocationSuggestion(
            conflict: conflict,
            projectName: project,
            root: root,
            profiles: prepared.profiles
        )
        let child = URL(fileURLWithPath: conflict.childPath, isDirectory: true).standardizedFileURL
        return FileSuggestion(
            id: suggestion.id,
            source: suggestion.source,
            destinationFolder: plannedFolder,
            proposedFolderName: "",
            reason: "目录层级图校验：文件内容适合候选目录“\(child.lastPathComponent)”，但该目录与上级“\(URL(fileURLWithPath: conflict.parentPath).lastPathComponent)”存在 \(conflict.parentSubject)→\(conflict.childSubject) 主题冲突。已先生成文件夹迁移建议；本文件的目标使用迁移后的正确路径“\(plannedFolder.path)”。",
            summary: suggestion.summary,
            confidence: max(0.78, min(suggestion.confidence, conflict.confidence)),
            createsFolder: false,
            detectedAt: suggestion.detectedAt,
            proposedFileName: suggestion.proposedFileName
        )
    }

    private func enforceAcademicBoundary(
        _ suggestion: FileSuggestion,
        academicTopic: AcademicSubjectMatch?,
        fallback: FileSuggestion
    ) -> FileSuggestion {
        guard let academicTopic,
              engine.destinationConflictsWithAcademicTopic(
                suggestion.finalDestinationFolder,
                match: academicTopic
              ),
              let destinationTopic = AcademicSubjectClassifier.classify(
                title: suggestion.finalDestinationFolder.lastPathComponent, body: ""
              )
        else { return suggestion }
        return FileSuggestion(
            id: suggestion.id,
            source: fallback.source,
            destinationFolder: fallback.destinationFolder,
            proposedFolderName: fallback.proposedFolderName,
            reason: "学科边界校验：正文匹配“\(academicTopic.folderName)”，已拒绝冲突的“\(destinationTopic.folderName)”目录候选。\(fallback.reason)",
            summary: fallback.summary,
            confidence: academicTopic.confidence,
            createsFolder: fallback.createsFolder,
            detectedAt: fallback.detectedAt,
            proposedFileName: suggestion.proposedFileName
        )
    }

    private func enforceContentIntentBoundary(
        _ suggestion: FileSuggestion,
        contentIntent: StrongContentIntent?,
        fallback: FileSuggestion
    ) -> FileSuggestion {
        guard let contentIntent,
              !engine.destination(
                  suggestion.finalDestinationFolder,
                  matchesCategoryNamed: contentIntent.folderName
              )
        else { return suggestion }
        return FileSuggestion(
            id: suggestion.id,
            source: fallback.source,
            destinationFolder: fallback.destinationFolder,
            proposedFolderName: fallback.proposedFolderName,
            reason: "内容用途边界：正文用途匹配“\(contentIntent.folderName)”（\(contentIntent.evidence.joined(separator: "、"))），已拒绝用途不兼容的目录候选。\(fallback.reason)",
            summary: fallback.summary,
            confidence: contentIntent.confidence,
            createsFolder: fallback.createsFolder,
            detectedAt: fallback.detectedAt,
            proposedFileName: suggestion.proposedFileName
        )
    }

    private func ensureHierarchyRelocationSuggestion(
        conflict: FolderHierarchyConflict,
        projectName: String?,
        root: URL,
        profiles: [FolderKnowledgeProfile]
    ) -> URL {
        let child = URL(fileURLWithPath: conflict.childPath, isDirectory: true).standardizedFileURL
        let plan = FolderKnowledgeIndex.relocationPlan(
            for: conflict,
            root: root,
            projectName: projectName
        )
        let plannedFolder = plan.finalFolder
        guard FileManager.default.fileExists(atPath: child.path),
              !suggestions.contains(where: { $0.source.standardizedFileURL == child })
        else { return plannedFolder }
        let profile = profiles.first { $0.path == conflict.childPath }
        appendReview(FileSuggestion(
            id: UUID(),
            source: child,
            destinationFolder: plan.destinationContainer,
            proposedFolderName: "",
            reason: "目录关系建议：该子文件夹的多数内容属于“\(conflict.childSubject)”，与上级“\(URL(fileURLWithPath: conflict.parentPath).lastPathComponent)”的“\(conflict.parentSubject)”用途冲突。建议将整个文件夹迁出；这是一条独立建议，可单独确认。",
            summary: "此文件夹的主要内容属于“\(conflict.childSubject)”。",
            confidence: conflict.confidence,
            createsFolder: false,
            detectedAt: Date(),
            proposedFileName: plan.finalFolderName
        ), signals: ["抽样 \(profile?.sampledFiles ?? 0) 个文件", "主题一致度 \(Int((profile?.coherence ?? 0) * 100))%"])
        return plannedFolder
    }

    private func refineSuggestion(
        source: URL,
        content: ExtractedContent,
        roots: [URL],
        fallback: FileSuggestion,
        skipModelRefinement: Bool
    ) async -> FileSuggestion {
        // Personal feedback and the local folder-content index are grounded in
        // this user's real files. A generative model that only sees a compact
        // prompt must never overwrite that stronger evidence.
        if skipModelRefinement { return fallback }
        let validate: (FileSuggestion?) -> FileSuggestion = { candidate in
            guard let candidate,
                  candidate.confidence >= 0.78,
                  self.engine.isPlausibleModelDestination(
                    source: source,
                    content: content,
                    destination: candidate.finalDestinationFolder
                  )
            else { return fallback }
            return candidate
        }
        switch aiBackend {
        case .automatic:
            return validate(await AppleFoundationRecommender.refine(
                source: source, content: content, roots: roots, fallback: fallback
            ))
        case .appleFoundation:
            return validate(await AppleFoundationRecommender.refine(
                source: source, content: content, roots: roots, fallback: fallback
            ))
        case .ollama:
            return validate(await OllamaRecommender.refine(
                source: source,
                content: content,
                roots: roots,
                fallback: fallback,
                model: ollamaModel
            ))
        case .deepseekCloud:
            if let apiKey = deepSeekSessionKey {
                return validate(await DeepSeekRecommender.refine(
                    source: source,
                    content: content,
                    roots: roots,
                    fallback: fallback,
                    apiKey: apiKey,
                    model: deepSeekModel,
                    sendDetailedContent: deepSeekSendDetailedContent
                ))
            } else {
                return fallback
            }
        case .builtIn:
            return fallback
        }
    }

    private func sanitizeFolderCreation(
        _ suggestion: FileSuggestion,
        fallback: FileSuggestion,
        allowCreatingFolder: Bool
    ) -> FileSuggestion {
        guard suggestion.createsFolder else { return suggestion }
        guard !allowCreatingFolder else {
            // A cloud/local model may refine the reasoning, but it cannot turn
            // one file into a bespoke directory. Only the bounded fallback
            // category is allowed to become a new folder.
            guard fallback.createsFolder,
                  suggestion.proposedFolderName == fallback.proposedFolderName
            else { return fallback }
            return suggestion
        }
        return FileSuggestion(
            id: fallback.id,
            source: fallback.source,
            destinationFolder: fallback.destinationFolder,
            proposedFolderName: "",
            reason: "已有目录优先：新主题尚未积累到 3 个不同文件，因此不新建文件夹。\(fallback.reason)",
            summary: fallback.summary,
            confidence: fallback.confidence,
            createsFolder: false,
            detectedAt: fallback.detectedAt
        )
    }

    private func auditFolder(_ folder: URL) async {
        guard !folderAuditRunning else { return }
        folderAuditRunning = true
        defer { folderAuditRunning = false }

        let files = FolderAuditEngine.candidateEntries(in: folder, limit: 160)
        guard files.count >= 5 else {
            folderAuditStatus = "“\(folder.lastPathComponent)”中可分析的顶层文件或子文件夹不足 5 个。"
            return
        }

        var documents: [FolderAuditDocument] = []
        for start in stride(from: 0, to: files.count, by: 4) {
            let end = min(start + 4, files.count)
            let chunk = Array(files[start..<end])
            folderAuditStatus = "正在分析“\(folder.lastPathComponent)”：\(documents.count)/\(files.count)"
            let extracted = await withTaskGroup(of: FolderAuditDocument.self) { group in
                for url in chunk {
                    group.addTask {
                        await FolderAuditEngine.auditDocument(for: url)
                    }
                }
                var values: [FolderAuditDocument] = []
                for await value in group { values.append(value) }
                return values
            }
            documents.append(contentsOf: extracted)
        }

        folderAuditStatus = "正在比较主题相似度…"
        let outliers = await Task.detached(priority: .userInitiated) {
            FolderAuditEngine.findOutliers(in: documents, parentFolder: folder)
        }.value
        guard !outliers.isEmpty else {
            folderAuditStatus = "审计完成：\(files.count) 个文件的主题没有发现明显离群项。"
            return
        }

        let auditedPath = folder.standardizedFileURL.path
        var roots = effectiveDestinationURLs().filter { $0.standardizedFileURL.path != auditedPath }
        if roots.isEmpty {
            let documentsRoot = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Documents", isDirectory: true)
            if documentsRoot.standardizedFileURL.path != auditedPath { roots = [documentsRoot] }
        }
        let suggestionEngine = engine
        let auditUserProfile = userProfileStore.snapshot
        var added = 0
        for outlier in outliers {
            let isDirectory = (try? outlier.document.url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                || outlier.document.content.signals.contains("子文件夹主题")
            if isDirectory,
               let projectTopic = DocumentRelationshipEngine.specificTopicName(
                for: outlier.document.url, content: outlier.document.content
               ),
               let root = roots.first?.standardizedFileURL {
                let target = root.appendingPathComponent(projectTopic, isDirectory: true)
                let exists = FileManager.default.fileExists(atPath: target.path)
                let suggestion = FileSuggestion(
                    id: UUID(),
                    source: outlier.document.url,
                    destinationFolder: exists ? target : root,
                    proposedFolderName: exists ? "" : projectTopic,
                    reason: "文件夹审计：子目录内容与父目录用途不一致；文件关系图识别为独立项目“\(projectTopic)”",
                    summary: outlier.document.content.summary,
                    confidence: 0.90,
                    createsFolder: !exists,
                    detectedAt: Date()
                )
                if !suggestions.contains(where: { $0.source.standardizedFileURL == suggestion.source.standardizedFileURL }) {
                    appendReview(suggestion, signals: outlier.document.content.signals)
                    added += 1
                }
                continue
            }
            if let learned = learningStore.recommendation(
                for: outlier.document.url,
                content: outlier.document.content,
                roots: roots
            ) {
                let themes = outlier.commonTerms.isEmpty ? "多数文件主题" : outlier.commonTerms.joined(separator: "、")
                let suggestion = FileSuggestion(
                    id: UUID(),
                    source: outlier.document.url,
                    destinationFolder: learned.destination,
                    proposedFolderName: "",
                    reason: "文件夹审计：与“\(themes)”明显不符；个人记忆检索：\(learned.evidence)",
                    summary: outlier.document.content.summary,
                    confidence: max(learned.confidence, min(0.98, 1 - outlier.similarity)),
                    createsFolder: false,
                    detectedAt: Date()
                )
                if !suggestions.contains(where: { $0.source.standardizedFileURL == suggestion.source.standardizedFileURL }) {
                    appendReview(suggestion, signals: outlier.document.content.signals)
                    added += 1
                }
                continue
            }
            let profiles = folderKnowledgeProfiles
            if let knowledge = await Task.detached(priority: .userInitiated, operation: {
                FolderKnowledgeIndex.recommend(
                    source: outlier.document.url,
                    content: outlier.document.content,
                    profiles: profiles,
                    excludingFolders: Set([auditedPath])
                )
            }).value {
                let themes = outlier.commonTerms.isEmpty ? "多数文件主题" : outlier.commonTerms.joined(separator: "、")
                let suggestion = FileSuggestion(
                    id: UUID(),
                    source: outlier.document.url,
                    destinationFolder: knowledge.destination,
                    proposedFolderName: "",
                    reason: "文件夹审计：与“\(themes)”明显不符；本地内容 RAG 在目标目录中找到了相似主题",
                    summary: outlier.document.content.summary,
                    confidence: min(0.97, max(1 - outlier.similarity, 0.68 + knowledge.score * 0.6)),
                    createsFolder: false,
                    detectedAt: Date()
                )
                if !suggestions.contains(where: { $0.source.standardizedFileURL == suggestion.source.standardizedFileURL }) {
                    appendReview(suggestion, signals: outlier.document.content.signals)
                    added += 1
                }
                continue
            }
            let topic = suggestionEngine.topicName(
                for: outlier.document.url,
                content: outlier.document.content,
                profile: auditUserProfile
            )
            let novelThemeReady = learningStore.observeNovelTheme(
                source: outlier.document.url,
                content: outlier.document.content,
                topic: topic
            )
            let allowCreatingFolder = suggestionEngine.stableNewFolderName(
                for: outlier.document.url,
                content: outlier.document.content,
                profile: auditUserProfile
            ) != nil || novelThemeReady
            let fallback = await Task.detached(priority: .userInitiated) {
                suggestionEngine.suggest(
                    for: outlier.document.url,
                    content: outlier.document.content,
                    roots: roots,
                    excludingFolders: Set([auditedPath]),
                    allowCreatingFolder: allowCreatingFolder,
                    profile: auditUserProfile
                )
            }.value
            let themes = outlier.commonTerms.isEmpty ? "多数文件主题" : outlier.commonTerms.joined(separator: "、")
            let reason = "文件夹审计：与“\(themes)”的相似度仅 \(Int(outlier.similarity * 100))%，低于本文件夹中位数 \(Int(outlier.medianSimilarity * 100))%；\(fallback.reason)"
            let suggestion = FileSuggestion(
                id: fallback.id,
                source: fallback.source,
                destinationFolder: fallback.destinationFolder,
                proposedFolderName: fallback.proposedFolderName,
                reason: reason,
                summary: fallback.summary,
                confidence: max(fallback.confidence, min(0.98, 1 - outlier.similarity)),
                createsFolder: fallback.createsFolder,
                detectedAt: fallback.detectedAt
            )
            if !suggestions.contains(where: { $0.source.standardizedFileURL == suggestion.source.standardizedFileURL }) {
                appendReview(suggestion, signals: outlier.document.content.signals)
                added += 1
            }
        }
        folderAuditStatus = "审计完成：分析 \(files.count) 个文件，发现 \(added) 个可能放错位置的文件。"
        learningSummary = learningStore.summary
        state = suggestions.isEmpty ? .waiting : .ready
    }

    private func handleSavePanel(_ context: SavePanelContext?) async {
        accessibilityGranted = SavePanelObserver.accessibilityGranted
        if activeSavePanel != context { preSaveHint = nil }
        activeSavePanel = context
        guard let context, let filename = context.proposedFilename, !filename.isEmpty else {
            preSaveHint = nil
            return
        }
        let source = watchedFolders.first?.url.appendingPathComponent(filename)
            ?? URL(fileURLWithPath: filename)
        let provisional = ExtractedContent(
            text: "\(filename) \(context.applicationName)",
            kind: "保存面板预判",
            summary: "文件尚未落盘；当前建议只根据文件名和来源应用生成，保存完成后会读取实际内容并复核。",
            signals: ["Accessibility保存面板"]
        )
        let roots = effectiveDestinationURLs()
        let suggestionEngine = engine
        let hint = await Task.detached(priority: .utility) {
            suggestionEngine.suggest(for: source, content: provisional, roots: roots)
        }.value
        if activeSavePanel == context { preSaveHint = hint }
    }

    private func chooseFolder(prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = prompt
        panel.prompt = "选择"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func effectiveExistingScanFolders() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        var result: [URL] = []
        for watched in watchedFolders.map(\.url) {
            if watched.standardizedFileURL == home {
                for name in ["Desktop", "Downloads"] {
                    let folder = home.appendingPathComponent(name, isDirectory: true)
                    if FileManager.default.fileExists(atPath: folder.path) { result.append(folder) }
                }
            } else {
                result.append(watched)
            }
        }
        var seen: Set<String> = []
        return result.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    private func effectiveDestinationURLs() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var urls = destinationRoots.map(\.url)
        // Personal-structure RAG: existing folders on Desktop and Downloads are
        // valid destinations even when the user has only configured Documents.
        // The generic roots themselves are fallbacks, never semantic matches.
        for name in ["Desktop", "Downloads"] {
            let url = home.appendingPathComponent(name, isDirectory: true)
            if FileManager.default.fileExists(atPath: url.path) { urls.append(url) }
        }
        var seen: Set<String> = []
        return urls.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    private func refreshFolderKnowledge(reuseUnchanged: Bool = false) async {
        folderKnowledgeStatus = folderKnowledgeProfiles.isEmpty
            ? "正在首次读取已有文件夹内容并建立本地 RAG 索引…"
            : "正在后台刷新本地文件夹内容索引…"
        let roots = effectiveDestinationURLs()
        let previous = reuseUnchanged ? folderKnowledgeProfiles : []
        let profiles = await Task.detached(priority: .utility) {
            await FolderKnowledgeIndex.build(roots: roots, reusing: previous)
        }.value
        guard !profiles.isEmpty else {
            folderKnowledgeStatus = "未找到可建立内容画像的已有文件夹；仍使用个人反馈记忆。"
            return
        }
        folderKnowledgeProfiles = profiles
        userProfileStore.rebuild(from: profiles)
        userProfileSummary = userProfileStore.snapshot.summary
        await Task.detached(priority: .utility) {
            FolderKnowledgeIndex.save(profiles)
        }.value
        let samples = profiles.reduce(0) { $0 + $1.sampledFiles }
        let adaptive = profiles.filter { $0.sampledFiles > 3 }.count
        let hierarchyConflicts = FolderKnowledgeIndex.hierarchyConflicts(in: profiles)
        let hierarchyNote = hierarchyConflicts.isEmpty
            ? "父子目录关系未发现明显冲突"
            : "发现 \(hierarchyConflicts.count) 个父子目录主题冲突，已阻止继续向错位子目录推荐"
        folderKnowledgeStatus = "本地内容 RAG 已就绪：\(profiles.count) 个文件夹、\(samples) 个抽样文件；\(adaptive) 个混合主题目录已自动扩大抽样；\(hierarchyNote)。"
        refreshPathAutocompleteIndex()
    }

    private func refreshPathAutocompleteIndex() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let standardFolders = ["Desktop", "Documents", "Downloads"].map {
            home.appendingPathComponent($0, isDirectory: true)
        }
        let roots = effectiveDestinationURLs() + watchedFolders.map(\.url) + standardFolders
        let known = folderKnowledgeProfiles.map(\.path)
        Task { @MainActor [weak self] in
            let paths = await Task.detached(priority: .utility) {
                FolderPathAutocomplete.discover(roots: roots, knownPaths: known)
            }.value
            self?.knownFolderPaths = paths
            self?.folderPathSearchIndex = FolderPathAutocomplete.Index(paths: paths)
        }
    }

    private func updateKnowledgeProfile(for folder: URL) async {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        let genericRoots = ["Desktop", "Documents", "Downloads"].map {
            home.appendingPathComponent($0, isDirectory: true).standardizedFileURL
        }
        guard !genericRoots.contains(folder.standardizedFileURL) else { return }
        folderKnowledgeStatus = "正在根据刚确认的文件微调“\(folder.lastPathComponent)”主题画像…"
        guard let profile = await Task.detached(priority: .utility, operation: {
            await FolderKnowledgeIndex.buildProfile(folder: folder)
        }).value else { return }
        folderKnowledgeProfiles.removeAll { $0.path == profile.path }
        folderKnowledgeProfiles.append(profile)
        userProfileStore.rebuild(from: folderKnowledgeProfiles)
        userProfileSummary = userProfileStore.snapshot.summary
        let profiles = folderKnowledgeProfiles
        await Task.detached(priority: .utility) { FolderKnowledgeIndex.save(profiles) }.value
        folderKnowledgeStatus = "已更新“\(folder.lastPathComponent)”：抽样 \(profile.sampledFiles) 个文件，主主题覆盖 \(profile.dominantFiles) 个，一致度 \(Int(profile.coherence * 100))%。"
    }

    private func loadSettings() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let defaultWatched = [
            home.appendingPathComponent("Downloads", isDirectory: true),
            home.appendingPathComponent("Desktop", isDirectory: true)
        ].filter { FileManager.default.fileExists(atPath: $0.path) }
        let defaultDestination = home.appendingPathComponent("Documents", isDirectory: true)

        if let data = defaults.data(forKey: "watchedFolders"),
           let decoded = try? JSONDecoder().decode([WatchedFolder].self, from: data) {
            watchedFolders = decoded
        } else {
            watchedFolders = defaultWatched.map { WatchedFolder(path: $0.path) }
        }

        if let data = defaults.data(forKey: "destinationRoots"),
           let decoded = try? JSONDecoder().decode([DestinationRoot].self, from: data),
           !decoded.isEmpty {
            destinationRoots = decoded
        } else {
            destinationRoots = [DestinationRoot(path: defaultDestination.path)]
        }

        if let data = defaults.data(forKey: "moveHistory"),
           let decoded = try? JSONDecoder().decode([MoveRecord].self, from: data) {
            moveHistory = decoded
            reviewedFiles.importLegacyMoves(decoded)
        }
        aiBackend = AIBackend(rawValue: defaults.string(forKey: "aiBackend") ?? "automatic") ?? .automatic
        ollamaModel = defaults.string(forKey: "ollamaModel") ?? "qwen3:4b"
        ollamaEmbeddingModel = defaults.string(forKey: "ollamaEmbeddingModel") ?? "qwen3-embedding:4b"
        deepSeekModel = defaults.string(forKey: "deepSeekModel") ?? "deepseek-flash"
        deepSeekSendDetailedContent = defaults.bool(forKey: "deepSeekSendDetailedContent")
        if defaults.object(forKey: "autoScanExisting") != nil {
            autoScanExisting = defaults.bool(forKey: "autoScanExisting")
        }
    }

    private func persistSettings() {
        defaults.set(try? JSONEncoder().encode(watchedFolders), forKey: "watchedFolders")
        defaults.set(try? JSONEncoder().encode(destinationRoots), forKey: "destinationRoots")
    }

    private func persistHistory() {
        let trimmed = Array(moveHistory.prefix(100))
        defaults.set(try? JSONEncoder().encode(trimmed), forKey: "moveHistory")
    }

    private func persistAISettings() {
        defaults.set(aiBackend.rawValue, forKey: "aiBackend")
        defaults.set(ollamaModel, forKey: "ollamaModel")
        defaults.set(ollamaEmbeddingModel, forKey: "ollamaEmbeddingModel")
        defaults.set(deepSeekModel, forKey: "deepSeekModel")
        defaults.set(deepSeekSendDetailedContent, forKey: "deepSeekSendDetailedContent")
    }
}
