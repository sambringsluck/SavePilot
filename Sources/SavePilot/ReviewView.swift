import SwiftUI

struct ReviewView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showingUpdate = false

    var body: some View {
        NavigationSplitView {
            List(selection: $model.selectedSuggestionID) {
                Section("待审核（\(model.suggestions.count)）") {
                    ForEach(model.suggestions) { suggestion in
                        SuggestionRow(suggestion: suggestion)
                            .tag(suggestion.id)
                    }
                }

                if !model.moveHistory.isEmpty {
                    Section("最近移动") {
                        ForEach(model.moveHistory.prefix(10)) { record in
                            let destination = URL(fileURLWithPath: record.destinationPath)
                            HStack(spacing: 10) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .foregroundStyle(.secondary)
                                    .frame(width: 26)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(destination.lastPathComponent)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text(destination.deletingLastPathComponent().lastPathComponent)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .padding(.vertical, 3)
                            .help(destination.path)
                        }
                    }
                }
            }
            .navigationTitle("SavePilot")
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 244, max: 320)
        } detail: {
            if let suggestion = selectedSuggestion {
                SuggestionDetail(suggestion: suggestion)
                    .id(suggestion.id)
            } else if let hint = model.preSaveHint, let context = model.activeSavePanel {
                PreSaveHintView(suggestion: hint, context: context)
            } else {
                EmptyReviewView()
            }
        }
        .frame(minWidth: 820, minHeight: 520)
        .sheet(isPresented: $model.showWelcome) {
            WelcomeView()
                .environmentObject(model)
                .interactiveDismissDisabled()
        }
        .sheet(isPresented: $showingUpdate) {
            if let update = model.availableUpdate {
                UpdateView(update: update)
                    .environmentObject(model)
            }
        }
        .onAppear { selectFirstIfNeeded() }
        .onChange(of: model.suggestions.map(\.id)) { _, _ in
            selectFirstIfNeeded()
        }
        .toolbar {
            ToolbarItemGroup {
                if let update = model.availableUpdate {
                    Button {
                        showingUpdate = true
                    } label: {
                        Label("新版本", systemImage: "arrow.down.circle.fill")
                    }
                    .help("下载 SavePilot \(update.version)")
                }
                Button {
                    model.analyzeExistingFiles()
                } label: {
                    Label("扫描现有文件", systemImage: "arrow.clockwise")
                }
                .help("重新扫描桌面、下载与监听目录")
                Button {
                    model.chooseAndAuditFolder()
                } label: {
                    Label("检查文件夹归类", systemImage: "magnifyingglass")
                }
                .disabled(model.folderAuditRunning)
                .help("检查文件夹中可能放错的文件和子文件夹")
                Button {
                    model.undoLastMove()
                } label: {
                    Label("撤销上次移动", systemImage: "arrow.uturn.backward")
                }
                .disabled(model.moveHistory.isEmpty)
                .help("撤销最近一次由 SavePilot 完成的移动")
                SettingsLink {
                    Label("设置", systemImage: "gearshape")
                }
                .help("打开 SavePilot 设置（⌘,）")
            }
        }
    }

    private var selectedSuggestion: FileSuggestion? {
        if let selectedSuggestionID = model.selectedSuggestionID,
           let selected = model.suggestions.first(where: { $0.id == selectedSuggestionID }) {
            return selected
        }
        return model.suggestions.first
    }

    private func selectFirstIfNeeded() {
        guard !model.suggestions.isEmpty else {
            model.selectedSuggestionID = nil
            return
        }
        if !model.suggestions.contains(where: { $0.id == model.selectedSuggestionID }) {
            model.selectedSuggestionID = model.suggestions.first?.id
        }
    }
}

private struct UpdateView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let update: AppUpdateInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 3) {
                    Text("发现新版本 \(update.version)")
                        .font(.title2.bold())
                    Text(update.title)
                        .foregroundStyle(.secondary)
                }
            }
            ScrollView {
                Text(update.notes.isEmpty ? "包含最新的功能改进和问题修复。" : update.notes)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .padding(12)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            HStack {
                Button("查看发布页") { model.openUpdateReleasePage() }
                Spacer()
                Button("稍后") { dismiss() }
                Button("下载更新") { model.downloadAvailableUpdate() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 520, height: 360)
    }
}

private struct WelcomeView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 20) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 76, height: 76)
            Text("欢迎使用 SavePilot")
                .font(.title2.bold())
            VStack(alignment: .leading, spacing: 12) {
                Label("监听桌面与下载", systemImage: "tray.and.arrow.down")
                Label("默认归档到文稿，可在设置中更改", systemImage: "folder")
                Label("任何移动都需要你确认", systemImage: "hand.raised")
                HStack {
                    Label("可选：Ollama 提升语义匹配", systemImage: "sparkles")
                    Spacer()
                    Link("下载…", destination: URL(string: "https://ollama.com/download")!)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)

            HStack {
                Button(model.accessibilityGranted ? "辅助功能已开启" : "开启辅助功能") {
                    if model.accessibilityGranted {
                        model.refreshPermissions()
                    } else {
                        model.requestAccessibility()
                    }
                }
                .disabled(model.accessibilityGranted)
                Spacer()
                Button("开始使用") { model.completeWelcome() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(28)
        .frame(width: 460)
    }
}

private struct PreSaveHintView: View {
    @EnvironmentObject private var model: AppModel
    let suggestion: FileSuggestion
    let context: SavePanelContext

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "square.and.arrow.down.on.square.fill")
                .font(.system(size: 54))
                .foregroundStyle(.blue)
            Text("检测到 \(context.applicationName) 正在保存")
                .font(.title2.bold())
            Text(context.proposedFilename ?? "未命名文件")
                .font(.headline)
            GroupBox("落盘前初步建议") {
                VStack(alignment: .leading, spacing: 8) {
                    Text(suggestion.reviewAction.moves ? suggestion.finalDestinationFolder.path : "等待文件内容")
                        .font(.headline)
                        .textSelection(.enabled)
                    Text(suggestion.reviewAction.moves
                         ? "初步路径来自文件名和来源应用，保存后会根据内容复核。"
                         : "当前文件名和来源应用不足以确定存放位置。保存后会根据文件内容给出建议。")
                        .foregroundStyle(.secondary)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if suggestion.reviewAction.moves {
                Button("复制推荐路径") { model.copyPreSaveDestination() }
                    .buttonStyle(.borderedProminent)
                Text("可在系统保存面板按 ⌘⇧G，然后粘贴路径快速跳转。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(36)
        .frame(maxWidth: 620)
    }
}

private struct ReviewFileIcon: View {
    let source: URL
    var large = false

    private var style: (symbol: String, color: Color) {
        if source.hasDirectoryPath || (try? source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            return ("folder", .blue)
        }
        switch source.pathExtension.lowercased() {
        case "pdf": return ("doc.richtext", .red)
        case "png", "jpg", "jpeg", "heic", "webp": return ("photo", .purple)
        case "zip", "rar", "7z", "tar", "gz": return ("archivebox", .brown)
        case "xlsx", "xls", "csv", "numbers": return ("tablecells", .green)
        case "md", "txt", "rtf": return ("text.alignleft", .teal)
        default: return ("doc.text", .blue)
        }
    }

    var body: some View {
        let type = style
        Image(systemName: type.symbol)
            .font(.system(size: large ? 24 : 14, weight: .medium))
            .foregroundStyle(type.color)
            .frame(width: large ? 52 : 28, height: large ? 56 : 30)
            .background(type.color.opacity(0.10), in: RoundedRectangle(cornerRadius: large ? 12 : 6))
            .accessibilityHidden(true)
    }
}

private struct SuggestionRow: View {
    let suggestion: FileSuggestion

    var body: some View {
        HStack(spacing: 10) {
            ReviewFileIcon(source: suggestion.source)
            VStack(alignment: .leading, spacing: 4) {
                Text(suggestion.source.lastPathComponent)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(suggestion.reviewSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
        .help("\(suggestion.source.lastPathComponent) · \(suggestion.reviewSummary)")
    }
}

private struct SuggestionDetail: View {
    @EnvironmentObject private var model: AppModel
    let suggestion: FileSuggestion
    @State private var editedPath: String
    @State private var editedFileName: String
    @State private var editingPlan = false
    @State private var displayedRevision: ContentRevision?
    @State private var showingShareError = false
    @State private var displayedPathSuggestions: [String] = []
    @State private var pathSearchTask: Task<Void, Never>?
    @FocusState private var pathFieldFocused: Bool

    init(suggestion: FileSuggestion) {
        self.suggestion = suggestion
        _editedPath = State(initialValue: suggestion.finalDestinationFolder.path)
        _editedFileName = State(initialValue: suggestion.proposedFileName)
    }

    var body: some View {
        let displayed = editedChoice
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    fileHeader
                    plan
                    VStack(alignment: .leading, spacing: 9) {
                        Text("文件摘要")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        Text(suggestion.summary.isEmpty ? "没有可显示的摘要" : suggestion.summary)
                            .foregroundStyle(suggestion.summary.isEmpty ? Color.secondary : .primary)
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    evidence
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(28)
            }
            Divider()
            actionBar(for: displayed)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .onChange(of: suggestion.finalDestinationFolder.path) { old, new in
            if editedPath == old { editedPath = new }
        }
        .onChange(of: suggestion.proposedFileName) { old, new in
            if editedFileName == old { editedFileName = new }
        }
        .onSubmit { confirmCurrentChoice(expecting: displayed) }
        .onAppear { displayedRevision = ContentRevision(suggestion.source) }
        .alert("无法分享", isPresented: $showingShareError) {
            Button("好", role: .cancel) {}
        } message: {
            Text("原文件已更改或无法读取。请检查来源目录，再重新扫描。")
        }
        .onDisappear { pathSearchTask?.cancel() }
    }

    private var fileHeader: some View {
        HStack(alignment: .center, spacing: 14) {
            ReviewFileIcon(source: suggestion.source, large: true)
            VStack(alignment: .leading, spacing: 6) {
                Text(suggestion.source.lastPathComponent)
                    .font(.system(size: 23, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                let sourceFolder = suggestion.source.deletingLastPathComponent().path
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text("来源目录")
                        .fixedSize()
                    Text(displayPath(sourceFolder))
                        .truncationMode(.middle)
                        .lineLimit(2)
                        .help(sourceFolder)
                        .textSelection(.enabled)
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var plan: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("整理方案")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    if editingPlan { pathFieldFocused = false }
                    editingPlan.toggle()
                } label: {
                    Label(editingPlan ? "收起编辑" : "编辑方案", systemImage: editingPlan ? "chevron.up" : "pencil")
                }
                .buttonStyle(.borderless)
                .keyboardShortcut("e", modifiers: .command)
                .help("编辑目标目录和名称（⌘E）")
            }
            VStack(alignment: .leading, spacing: 0) {
                if editingPlan {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("目标目录").font(.subheadline.weight(.semibold))
                        pathEditor
                        Text(pathStatus)
                            .font(.caption)
                            .foregroundStyle(pathIsUsable ? Color.secondary : .red)
                    }
                    .padding(14)
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(isDirectory ? "文件夹名称" : "文件名")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Button("使用原名") { editedFileName = suggestion.source.lastPathComponent }
                                .buttonStyle(.borderless)
                                .disabled(editedFileName == suggestion.source.lastPathComponent)
                        }
                        TextField(isDirectory ? "文件夹名称" : "文件名", text: $editedFileName)
                            .textFieldStyle(.roundedBorder)
                        if nameIsEmpty {
                            Text("请输入名称").font(.caption).foregroundStyle(.red)
                        } else {
                            let name = suggestion.normalizedFileName(editedFileName)
                            Text(name != editedFileName ? "确认后使用“\(name)”" : isDirectory ? "变更将应用于整个文件夹。" : "改名时保留原扩展名。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(14)
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "folder")
                            .foregroundStyle(Color.accentColor)
                            .font(.system(size: 18, weight: .medium))
                            .frame(width: 23)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("目标目录")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            Text(destinationTitle)
                                .font(.title3.weight(.semibold))
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                            if editedAction?.moves == true {
                                Text(displayPath(reviewFolder.path))
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .truncationMode(.middle)
                                    .help(reviewFolder.path)
                                    .textSelection(.enabled)
                                Text(pathStatus)
                                    .font(.caption)
                                    .foregroundStyle(pathIsUsable ? Color.secondary : .red)
                            } else if !pathIsUsable {
                                Text(pathStatus).font(.caption).foregroundStyle(.red)
                            }
                        }
                    }
                    .padding(14)
                    Divider()
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(isDirectory ? "文件夹名称" : "文件名")
                            .foregroundStyle(.secondary)
                            .fixedSize()
                        Text(nameIsEmpty ? "需要输入名称" : suggestion.normalizedFileName(editedFileName))
                            .foregroundStyle(nameIsEmpty ? Color.red : .primary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                    .font(.callout)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 11)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary))
            if let prerequisite = editedRelocationPrerequisite {
                Label("请先在左侧确认或拒绝“\(prerequisite.source.lastPathComponent)”的文件夹迁移建议",
                      systemImage: "arrow.triangle.branch")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var destinationTitle: String {
        guard let action = editedAction else { return "需要有效的目标目录" }
        return action.moves ? reviewFolder.lastPathComponent : "保留在来源目录"
    }

    private func displayPath(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }

    @ViewBuilder private var pathEditor: some View {
        TextField("~/Documents/目标文件夹", text: $editedPath)
            .accessibilityLabel("目标目录")
            .textFieldStyle(.roundedBorder)
            .focused($pathFieldFocused)
            .onChange(of: editedPath) { _, value in schedulePathSearch(value) }
            .onChange(of: pathFieldFocused) { _, focused in
                if focused { schedulePathSearch(editedPath) }
                else {
                    pathSearchTask?.cancel()
                    displayedPathSuggestions = []
                }
            }
        if pathFieldFocused, !displayedPathSuggestions.isEmpty {
            VStack(spacing: 0) {
                ForEach(displayedPathSuggestions, id: \.self) { path in
                    Button {
                        editedPath = path
                        pathFieldFocused = false
                        displayedPathSuggestions = []
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "folder")
                            Text(displayPath(path))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 0)
                        }
                        .font(.callout)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(path)
                    if path != displayedPathSuggestions.last { Divider() }
                }
            }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
        }
    }

    private var evidence: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                if suggestion.reviewAction.moves,
                   editedSuggestion?.finalDestinationFolder.standardizedFileURL.path == suggestion.finalDestinationFolder.standardizedFileURL.path {
                    Text(suggestion.confidence >= 0.8 ? "推荐信号较强" : suggestion.confidence >= 0.65 ? "推荐信号中等" : "推荐信号有限")
                        .font(.callout.weight(.medium))
                }
                Text(suggestion.reason)
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                let signals = model.extractionSignals(for: suggestion)
                if !signals.isEmpty {
                    Text("提取记录：\(signals.joined(separator: "、"))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
        } label: {
            Text("推荐依据")
                .font(.callout.weight(.medium))
        }
    }

    private func actionBar(for displayed: FileSuggestion.ReviewChoice?) -> some View {
        HStack(spacing: 10) {
            Menu("其他操作") {
                Button("在 Finder 中查看") { model.reveal(suggestion.source) }
                Button("选择位置并确认…") { model.chooseAndConfirm(suggestion, fileName: editedFileName) }
            }
            .fixedSize()
            ReviewShareButton {
                let source = model.sourceForSharing(suggestion, asSeen: displayedRevision)
                if source == nil { showingShareError = true }
                return source
            }
            .fixedSize()
            Spacer(minLength: 4)
            if suggestion.reviewAction != .keep {
                Button("拒绝建议") { model.dismiss(suggestion) }
                    .help("保留当前位置与名称，并记录对这条建议的反馈")
            }
            Button(displayed?.action.confirmationLabel ?? "确认") { confirmCurrentChoice(expecting: displayed) }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canConfirmCurrentChoice)
        }
        .controlSize(.large)
        .padding(.horizontal, 24)
        .padding(.vertical, 13)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var expandedEditedPath: String {
        (editedPath.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
    }

    private func schedulePathSearch(_ query: String) {
        pathSearchTask?.cancel()
        guard pathFieldFocused else { return }
        pathSearchTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, pathFieldFocused, editedPath == query else { return }
            displayedPathSuggestions = model.pathSuggestions(for: query)
                .filter { $0 != expandedEditedPath }
        }
    }

    private var reviewFolder: URL {
        FileSuggestion.resolvedReviewFolder(URL(fileURLWithPath: expandedEditedPath, isDirectory: true))
    }

    private var editedPathIsValid: Bool {
        expandedEditedPath.hasPrefix("/") && reviewFolder.path != "/"
    }

    private var pathStatus: String {
        if !editedPathIsValid { return "请输入有效的绝对目录路径" }
        if editedFolderExists { return "目录已存在" }
        if FileManager.default.fileExists(atPath: reviewFolder.path) { return "此路径指向文件，请选择目录" }
        return "确认后新建目录"
    }

    private var editedFolderExists: Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: reviewFolder.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private var editedSuggestion: FileSuggestion? {
        guard editedPathIsValid else { return nil }
        return FileSuggestion(
            id: suggestion.id,
            source: suggestion.source,
            destinationFolder: reviewFolder,
            proposedFolderName: "",
            reason: suggestion.reason,
            summary: suggestion.summary,
            confidence: suggestion.confidence,
            createsFolder: false,
            detectedAt: suggestion.detectedAt,
            proposedFileName: editedFileName
        )
    }

    private var editedRelocationPrerequisite: FileSuggestion? {
        editedSuggestion.flatMap { model.relocationPrerequisite(for: $0) }
    }

    private var pathIsUsable: Bool {
        editedPathIsValid && (editedFolderExists || !FileManager.default.fileExists(atPath: reviewFolder.path))
    }

    private var nameIsEmpty: Bool {
        editedFileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canConfirmCurrentChoice: Bool {
        pathIsUsable && editedRelocationPrerequisite == nil && !nameIsEmpty
    }

    private func confirmCurrentChoice(expecting displayed: FileSuggestion.ReviewChoice?) {
        guard let displayed, canConfirmCurrentChoice else { return }
        model.confirmEditedPath(editedPath, fileName: editedFileName, for: suggestion, expecting: displayed)
    }

    private var editedChoice: FileSuggestion.ReviewChoice? {
        editedSuggestion.map { $0.reviewChoice(for: $0.finalDestinationFolder, name: editedFileName) }
    }

    private var editedAction: FileSuggestion.ReviewAction? { editedChoice?.action }

    private var isDirectory: Bool {
        (try? suggestion.source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }
}

/// Resolve the original file at button press, before handing it to the system picker.
private struct ReviewShareButton: NSViewRepresentable {
    let sourceForSharing: () -> URL?

    func makeCoordinator() -> Coordinator { Coordinator(sourceForSharing) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "分享…", target: context.coordinator, action: #selector(Coordinator.share(_:)))
        button.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.bezelStyle = .rounded
        button.controlSize = .large
        button.toolTip = "通过隔空投送或其他系统服务分享原文件"
        button.sendAction(on: .leftMouseDown)
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.sourceForSharing = sourceForSharing
    }

    static func dismantleNSView(_ button: NSButton, coordinator: Coordinator) {
        coordinator.picker?.close()
    }

    @MainActor final class Coordinator: NSObject {
        var sourceForSharing: () -> URL?
        var picker: NSSharingServicePicker?

        init(_ sourceForSharing: @escaping () -> URL?) {
            self.sourceForSharing = sourceForSharing
        }

        @objc func share(_ sender: NSButton) {
            guard let source = sourceForSharing() else { return }
            let picker = NSSharingServicePicker(items: [source])
            self.picker = picker
            picker.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
        }
    }
}

private struct EmptyReviewView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ContentUnavailableView {
            Label("正在守候新文件", systemImage: "tray.and.arrow.down")
        } description: {
            VStack(spacing: 5) {
                Text("保存到监听目录后，建议会出现在这里。")
                if !model.existingScanStatus.isEmpty {
                    Text(model.existingScanStatus)
                        .font(.caption)
                }
                if !model.folderAuditStatus.isEmpty {
                    Text(model.folderAuditStatus)
                        .font(.caption)
                }
            }
        } actions: {
            VStack(spacing: 12) {
                HStack(spacing: 16) {
                    Label(
                        model.accessibilityGranted ? "保存面板识别已开启" : "保存面板识别未授权",
                        systemImage: model.accessibilityGranted ? "checkmark.shield.fill" : "exclamationmark.shield"
                    )
                    Label(
                        model.watchedFoldersReadable ? "监听目录可读取" : "监听目录权限不足",
                        systemImage: model.watchedFoldersReadable ? "checkmark.circle.fill" : "exclamationmark.triangle"
                    )
                }
                .font(.caption)
                Button("扫描现有文件") {
                    model.analyzeExistingFiles(limit: 100)
                }
                .buttonStyle(.borderedProminent)
                SettingsLink { Text("设置") }
                Button(model.folderAuditRunning ? "正在检查…" : "检查文件夹归类") {
                    model.chooseAndAuditFolder()
                }
                .disabled(model.folderAuditRunning)
            }
        }
    }
}
