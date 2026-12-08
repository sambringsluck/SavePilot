import Foundation

// Exercise the offline extraction, routing and naming paths with files on disk.
@main
struct FileFormatEval {
    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let engine = SuggestionEngine()
        for path in CommandLine.arguments.dropFirst(2) {
            let file = URL(fileURLWithPath: path)
            let start = ProcessInfo.processInfo.systemUptime
            let content = await ContentExtractor.extract(from: file)
            let create = engine.stableNewFolderName(for: file, content: content) != nil
            let result = engine.suggest(for: file, content: content, roots: [root], allowCreatingFolder: create)
            let name = FileNameSuggester.suggest(source: file, content: content,
                academic: AcademicSubjectClassifier.classify(source: file, content: content))?.fileName ?? file.lastPathComponent
            let seconds = ProcessInfo.processInfo.systemUptime - start
            let destination = result.finalDestinationFolder.standardizedFileURL
            let keep = destination.path == file.deletingLastPathComponent().standardizedFileURL.path
            let row = [file.lastPathComponent, keep ? "KEEP" : destination.lastPathComponent, name,
                       content.signals.joined(separator: ","), String(seconds), content.text]
            print(String(decoding: try JSONEncoder().encode(row), as: UTF8.self))
        }
    }
}
