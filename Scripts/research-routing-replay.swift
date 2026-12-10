import Foundation

private struct Fixture: Decodable {
    let key: String
    let name: String
}

@main
struct ResearchRoutingReplay {
    private static let preferenceKeys = [
        "learningRules.v2", "learningRules.v1", "novelThemeClusters.v3", "personalTrainingEvents.v1"
    ]

    @MainActor static func main() async throws {
        let home = Replay.home
        let args = CommandLine.arguments
        let fixtures = URL(fileURLWithPath: args[2], isDirectory: true)
        let layout = args[3]
        let trainingCount = Int(args[4])!
        let testCase = args[5]
        let memoryOnly = args[6] == "memory"
        let mode = args[7]
        let preferences = home.appendingPathComponent("prior-preferences.json")
        let manager = FileManager.default
        let inbox = home.appendingPathComponent("Inbox", isDirectory: true)
        let archive = home.appendingPathComponent("Archive", isDirectory: true)
        let trainingFolder = archive.appendingPathComponent(memoryOnly ? "Cedar Folio" : "Aster Award", isDirectory: true)
        let entries = try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: fixtures.appendingPathComponent("manifest.json")))
        let names = Dictionary(uniqueKeysWithValues: entries.map { ($0.key, $0.name) })
        try manager.createDirectory(at: inbox, withIntermediateDirectories: true)
        func seed(_ folder: String, _ references: [String]) throws {
            let path = archive.appendingPathComponent(folder, isDirectory: true)
            try manager.createDirectory(at: path, withIntermediateDirectories: true)
            for (index, reference) in references.enumerated() {
                try Data(reference.utf8).write(to: path.appendingPathComponent("reference-\(index).txt"))
            }
        }
        try seed("AP统计", [
            "AP Statistics course worksheet. Sampling distributions, regression, variance, probability, hypothesis tests and confidence intervals.",
            "AP Statistics class problems: data analysis, inference, random variables, variance and normal probability."
        ])
        try seed("AP Biology", [
            "Biology class exercise on cell membranes, enzymes, DNA and genetics.",
            "Biology course study guide on protein and genetics."
        ])
        try seed("Cobalt Robotics Award", [
            "Cobalt team actuator calibration log; robot sensor topology and motor gearing.",
            "Cobalt robotics event map, motor torque, team roster."
        ])
        if layout == "project" {
            try seed("Aster Award", [
                "Aster Award. Team registration deadline, judging panel schedule and poster dimensions.",
                "Aster Award participant briefing with finalist registration details and panel logistics."
            ])
        }
        if mode == "import" {
            let saved = try JSONDecoder().decode([String: Data].self, from: Data(contentsOf: preferences))
            for (key, value) in saved { ReplayDefaults.standard.set(value, forKey: key) }
        }
        var model = AppModel()
        await model.refreshFolderKnowledge()

        func enqueue(_ key: String) async throws -> FileSuggestion {
            let filename = names[key]!
            let source = inbox.appendingPathComponent(filename)
            try manager.copyItem(at: fixtures.appendingPathComponent(filename), to: source)
            let next = Replay.events.count + 1
            model.enqueueFile(source, allowExisting: true)
            try await Replay.wait(for: next)
            guard let suggestion = model.suggestions.first(where: { $0.source == source }) else {
                throw NSError(domain: "ResearchRoutingReplay", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "No review decision for \(key)"])
            }
            return suggestion
        }

        if mode != "import" {
            for key in ["research-a", "research-b", "research-c"].prefix(trainingCount) {
                let suggestion = try await enqueue(key)
                let filename = suggestion.source.lastPathComponent
                model.confirmEditedPath(trainingFolder.path, fileName: filename, for: suggestion)
                let target = trainingFolder.appendingPathComponent(filename)
                guard !manager.fileExists(atPath: suggestion.source.path),
                      manager.fileExists(atPath: target.path),
                      !model.suggestions.contains(where: { $0.id == suggestion.id }) else {
                    throw NSError(domain: "ResearchRoutingReplay", code: 2,
                                  userInfo: [NSLocalizedDescriptionKey: "Review correction did not commit"])
                }
                await model.refreshFolderKnowledge()
            }
        }
        if mode == "export" {
            var values: [String: Data] = [:]
            for key in preferenceKeys { values[key] = ReplayDefaults.standard.data(forKey: key) }
            try JSONEncoder().encode(values).write(to: preferences, options: .atomic)
            return
        }
        if memoryOnly {
            // Keep the learned rules. Remove the recent relationship corpus and indexed examples.
            model = AppModel()
            model.folderKnowledgeProfiles = []
        }

        let decision = try await enqueue(testCase)
        let content = await ContentExtractor.extract(from: decision.source)
        // A macOS temporary directory can be reached through both /var and /private/var.
        let selected = decision.finalDestinationFolder.resolvingSymlinksInPath().standardizedFileURL.path
        let archivePrefix = archive.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        let folder: String
        if selected == inbox.resolvingSymlinksInPath().standardizedFileURL.path {
            folder = "KEEP"
        } else if selected.hasPrefix(archivePrefix) {
            folder = String(selected.dropFirst(archivePrefix.count))
        } else {
            folder = "OUTSIDE"
        }
        let reason = decision.reason.replacingOccurrences(of: home.path, with: "<fixture>")
        let result: [String: Any] = ["target": folder, "reason": reason, "signals": content.signals]
        print(String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self))
    }
}
