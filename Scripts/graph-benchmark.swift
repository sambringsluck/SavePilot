import Foundation

// Compiled against both revisions by benchmark-relationship-graph.py.
@main
struct GraphBenchmark {
    static func main() throws {
        let count = Int(CommandLine.arguments[1])!
        precondition(count >= 8)
        let root = URL(fileURLWithPath: "/savepilot-synthetic-fixture/archive", isDirectory: true)
        let input = URL(fileURLWithPath: "/savepilot-synthetic-fixture/inbox", isDirectory: true)
        var contents: [String: ExtractedContent] = [:]
        let suggestions = (0..<count).map { index in
            let body: String
            let proposed: String
            switch index % 8 {
            case 0, 1:
                body = "Markowitz portfolio optimization evaluates risk and expected return for stock assets."
                proposed = "Finance"
            case 2, 3:
                body = "International economics olympiad microeconomics competition on supply and demand."
                proposed = "Competition"
            case 4...6:
                body = "光谱仪 spectroscopy stellar absorption wavelength calibration."
                proposed = "Spectroscopy"
            default:
                body = (0..<10).map { "unique\(index)word\($0)" }.joined(separator: " ")
                proposed = "Miscellaneous"
            }
            let url = input.appendingPathComponent("item-\(index).txt")
            contents[url.path] = ExtractedContent(text: body, kind: "text", summary: "")
            return FileSuggestion(id: UUID(), source: url, destinationFolder: root, proposedFolderName: proposed,
                                  reason: "fixture", summary: "", confidence: 0.5, createsFolder: true,
                                  detectedAt: Date(timeIntervalSince1970: 0))
        }
        let prefix = Array(suggestions.dropLast())
        var timings: [String: Double] = [:]
        var work: [String: Int] = [:]
        var outcomes: [String: [String]] = [:]
        #if GRAPH_CACHE
        let cache = RelationshipGraphCache()
        #endif

        func record(_ stage: String, _ queue: [FileSuggestion]) {
            let start = DispatchTime.now().uptimeNanoseconds
            #if GRAPH_CACHE
            let before = cache.comparisons
            let result = RelatedFileConsensus.consolidate(queue, contents: contents, roots: [root], cache: cache)
            #else
            let result = RelatedFileConsensus.consolidate(queue, contents: contents, roots: [root])
            #endif
            timings[stage] = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            #if GRAPH_CACHE
            work[stage] = cache.comparisons - before
            #else
            // The baseline loop compares every pair for which both inputs exist.
            let eligible = queue.filter { contents[$0.source.path] != nil }.count
            work[stage] = eligible * (eligible - 1) / 2
            #endif
            outcomes[stage] = result.map {
                [$0.source.lastPathComponent, $0.finalDestinationFolder.lastPathComponent,
                 $0.proposedFileName, String($0.confidence), String($0.createsFolder)].joined(separator: "|")
            }
        }

        record("cold", prefix)
        record("append", suggestions)
        if !CommandLine.arguments.contains("--append-only") {
            record("unchanged", suggestions)
            let changed = suggestions[count - 1].source
            contents[changed.path] = ExtractedContent(text: "portfolio asset risk optimization expected return",
                                                      kind: "text", summary: "")
            record("edit", suggestions)
            contents[suggestions[0].source.path] = nil
            record("missing-and-reordered", Array(suggestions.reversed().dropFirst()))
        }
        let output: [String: Any] = ["ms": timings, "pairs": work, "outcomes": outcomes]
        print(String(decoding: try JSONSerialization.data(withJSONObject: output), as: UTF8.self))
    }
}
