import Foundation

// Fixed, synthetic profile snapshots isolate scoring from extraction. An edge
// lists terms that appeared together in one resident document. All variants
// have identical profile weights, extensions, folder order and input text.
@main
struct HypergraphAblation {
    static func main() throws {
        func rows(_ file: String) throws -> [[String]] {
            let text = try String(contentsOfFile: file, encoding: .utf8)
            return text.split(separator: "\n").dropFirst().map {
                $0.split(separator: "\t").map(String.init)
            }
        }
        let split = CommandLine.arguments[1]
        let folderRows: [[String]]
        let queries: [[String]]
        if split == "mechanism" {
            // Each pair has identical term counts, format and coherence. Only
            // the grouping of words into resident files differs. Swap folder
            // order to test whether incidental tie-breaking explains a result.
            let paired = [
                ["First", "cobalt orbit xenon|saffron weld beryl"],
                ["Second", "cobalt weld beryl|saffron orbit xenon"],
                ["Other", "glacier firn moraine|alpine snowpack ice"]
            ]
            folderRows = ["forward", "reverse"].flatMap { order in
                let ordered = order == "forward" ? paired : Array(paired.reversed())
                return ordered.map { [split, order, $0[0], "0.80", $0[1]] }
            }
            let terms = [
                ["First", "cobalt orbit xenon"], ["Second", "cobalt weld beryl"],
                ["First", "saffron weld beryl"], ["Second", "saffron orbit xenon"],
                ["KEEP", "saffron cobalt"], ["KEEP", "xenon beryl"]
            ]
            queries = ["forward", "reverse"].flatMap { order in
                terms.map { [split, order, "equal-marginals", $0[0], $0[1]] }
            }
        } else {
            folderRows = try rows("Scripts/hypergraph-profiles.tsv")
            queries = try rows("Scripts/hypergraph-cases.tsv")
        }
        print("split\tcorpus\tregime\tquery\texpected\tvariant\tactual\tconfidence")
        for q in queries where q[0] == split {
            for useEdges in [false, true] {
                let profiles = folderRows.filter { $0[0] == split && $0[1] == q[1] }.map { row in
                    let docs = row[4].split(separator: "|").map { $0.split(separator: " ").map(String.init) }
                    let counts = Dictionary(grouping: docs.flatMap { $0 }, by: { $0 }).mapValues { 1 + log(Double($0.count)) }
                    let edges = docs.enumerated().map {
                        FolderKnowledgeHyperedge(documentName: "resident_\($0.offset)", members: $0.element, fileExtension: "txt")
                    }
                    return FolderKnowledgeProfile(path: "/Archive/" + row[2], weights: counts, extensions: ["txt"],
                        sampledFiles: docs.count, consideredFiles: docs.count, dominantFiles: 2,
                        coherence: Double(row[3])!, hyperedges: useEdges ? edges : [], updatedAt: .distantPast)
                }
                let suggestion = FolderKnowledgeIndex.recommend(source: URL(fileURLWithPath: "/Loose/untitled.txt"),
                    content: ExtractedContent(text: q[4], kind: "text", summary: q[4]), profiles: profiles)
                print(([q[0], q[1], q[2], q[4], q[3], useEdges ? "edges" : "no-edges",
                    suggestion?.destination.lastPathComponent ?? "KEEP", String(suggestion?.confidence ?? 0)]).joined(separator: "\t"))
            }
        }
    }
}
