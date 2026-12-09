import Foundation

// Evaluates the native fallback with already-extracted text and empty canonical
// folders, without user history, a model service, or a file-to-file corpus.
@main
struct DestinationEvaluation {
    static func main() throws {
        let cases = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
        let split = CommandLine.arguments[2]
        let store = FileManager.default
        let temp = store.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = temp.appendingPathComponent("ArchiveRoot", isDirectory: true)
        let inbox = temp.appendingPathComponent("LooseFiles", isDirectory: true)
        defer { try? store.removeItem(at: temp) }
        // Use the same candidate directories even when testing older classifiers.
        let folders = ["合同与法律", "医疗", "收据", "旅行", "学习", "个人", "工作", "财务"]
            + ["物理", "数学", "统计", "经济学", "计算机", "化学", "生物", "历史", "语言", "地理"]
        for folder in folders {
            try store.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try store.createDirectory(at: inbox, withIntermediateDirectories: true)
        let engine = SuggestionEngine()
        print("split\tgroup\tfilename\texpected\tactual")
        for line in cases.split(separator: "\n").dropFirst() {
            let item = line.split(separator: "\t").map(String.init)
            precondition(item.count == 5)
            guard item[0] == split else { continue }
            let source = inbox.appendingPathComponent(item[2])
            let content = ExtractedContent(text: item[4], kind: "text", summary: item[4])
            let mayCreate = engine.stableNewFolderName(for: source, content: content) != nil
            let decision = engine.suggest(for: source, content: content, roots: [root], allowCreatingFolder: mayCreate)
            let destination = decision.finalDestinationFolder.standardizedFileURL
            let actual = destination.path == inbox.path ? "KEEP" : destination.lastPathComponent
            print((Array(item.prefix(4)) + [actual]).joined(separator: "\t"))
        }
    }
}
