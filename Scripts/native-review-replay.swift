import Foundation

// Test-only settings store shared by AppModel and LearningStore in this process.
final class ReplayDefaults {
    static let standard = ReplayDefaults()
    private var values: [String: Any] = [:]
    func data(forKey key: String) -> Data? { values[key] as? Data }
    func string(forKey key: String) -> String? { values[key] as? String }
    func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    func object(forKey key: String) -> Any? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
    func removeObject(forKey key: String) { values.removeValue(forKey: key) }
}

enum Replay {
    static let home = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    @MainActor static var events: [UInt64] = []

    @MainActor static func wait(for count: Int) async throws {
        let start = DispatchTime.now().uptimeNanoseconds
        while events.count < count {
            guard DispatchTime.now().uptimeNanoseconds - start < 90_000_000_000 else {
                throw NSError(domain: "SavePilotReplay", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for review availability"])
            }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
    }
}

@main
struct ReviewReplay {
    @MainActor static func main() async throws {
        let scenario = CommandLine.arguments[2]
        let inbox = Replay.home.appendingPathComponent("Inbox", isDirectory: true)
        let model = AppModel()
        #if REVIEW_ACTIONS
        if scenario == "review-actions" {
            try testReviewActions(model: model, inbox: inbox)
            return
        }
        #endif
        #if SESSION_CREDENTIALS
        if scenario == "credential" {
            precondition(!model.hasDeepSeekSessionKey)
            model.deepSeekAPIKeyDraft = "  fixture-value-for-offline-test  "
            model.useDeepSeekKeyForSession()
            precondition(model.hasDeepSeekSessionKey && model.deepSeekAPIKeyDraft.isEmpty)
            let fresh = AppModel()
            precondition(!fresh.hasDeepSeekSessionKey && fresh.deepSeekAPIKeyDraft.isEmpty)
            model.deepSeekAPIKeyDraft = "another-offline-fixture"
            model.clearDeepSeekSessionKey()
            precondition(!model.hasDeepSeekSessionKey && model.deepSeekAPIKeyDraft.isEmpty)
            model.deepSeekAPIKeyDraft = "    "
            model.useDeepSeekKeyForSession()
            precondition(!model.hasDeepSeekSessionKey)
            print("Passed session key enable, draft removal, instance isolation, explicit clear and blank rejection.")
            return
        }
        #endif
        guard scenario == "cold" || scenario == "warm" else {
            throw NSError(domain: "UnsupportedReplayScenario", code: 3)
        }
        let start: UInt64
        if scenario == "cold" {
            start = DispatchTime.now().uptimeNanoseconds
            await model.startInitialAnalysis()
            try await Replay.wait(for: 4)
        } else {
            await model.refreshFolderKnowledge()
            model.enqueueFile(inbox.appendingPathComponent("primer.txt"))
            try await Replay.wait(for: 1)
            Replay.events.removeAll()
            start = DispatchTime.now().uptimeNanoseconds
            model.enqueueFile(inbox.appendingPathComponent("hw3.txt"))
            try await Replay.wait(for: 1)
        }
        let homePrefix = Replay.home.standardizedFileURL.path + "/"
        let rows: [[String: String]] = try model.suggestions.map { item in
            let destination = item.finalDestinationFolder.standardizedFileURL.path
            guard model.relocationPrerequisite(for: item) == nil,
                  destination.hasPrefix(homePrefix) else {
                throw NSError(domain: "SavePilotReplay", code: 2)
            }
            return ["file": item.source.lastPathComponent,
                    "destination": String(destination.dropFirst(homePrefix.count)),
                    "filename": item.proposedFileName]
        }
        let result: [String: Any] = [
            "review_ms": Replay.events.map { Double($0 - start) / 1e6 },
            "decisions": rows
        ]
        let data = try JSONSerialization.data(withJSONObject: result)
        print(String(decoding: data, as: UTF8.self))
    }
    #if REVIEW_ACTIONS
    @MainActor private static func testReviewActions(model: AppModel, inbox: URL) throws {
        let fm = FileManager.default
        let archive = Replay.home.appendingPathComponent("Archive", isDirectory: true)
        for folder in [inbox, archive] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        let source = inbox.appendingPathComponent("notes.txt")
        try Data("fixture".utf8).write(to: source)
        func row(_ source: URL, _ folder: URL, _ name: String? = nil) -> FileSuggestion {
            FileSuggestion(id: UUID(), source: source, destinationFolder: folder, proposedFolderName: "",
                reason: "fixture", summary: "", confidence: 0.9, createsFolder: false,
                detectedAt: Date(), proposedFileName: name)
        }
        let keep = row(source, inbox)
        precondition(keep.reviewAction == .keep && keep.reviewSummary == "建议保留原位")
        model.suggestions = [keep]
        model.confirmEditedPath(inbox.path, for: keep)
        precondition(model.suggestions.isEmpty && model.moveHistory.isEmpty && fm.fileExists(atPath: source.path))

        let rename = row(source, inbox, "review.txt")
        precondition(rename.reviewAction == .rename && rename.action(for: inbox, name: "notes.pdf") == .keep)
        model.suggestions = [rename]
        model.confirmEditedPath(inbox.path, fileName: "edited.pdf", for: rename)
        precondition(fm.fileExists(atPath: inbox.appendingPathComponent("edited.txt").path))
        model.undoLastMove()
        precondition(fm.fileExists(atPath: source.path))

        let move = row(source, archive)
        precondition(move.reviewAction == .move && move.action(for: archive, name: "edited.txt") == .moveAndRename)
        model.suggestions = [move]
        model.confirmEditedPath(archive.path, fileName: "edited.txt", for: move)
        precondition(fm.fileExists(atPath: archive.appendingPathComponent("edited.txt").path))
        model.undoLastMove()

        let originalFolder = inbox.appendingPathComponent("Project", isDirectory: true)
        try fm.createDirectory(at: originalFolder, withIntermediateDirectories: true)
        let relocation = row(originalFolder, archive, "Project")
        let dependent = row(source, relocation.finalDestinationURL)
        model.suggestions = [relocation, dependent]
        precondition(model.relocationPrerequisite(for: dependent)?.id == relocation.id)
        model.confirmEditedPath(inbox.path, fileName: "Project", for: relocation)
        precondition(model.suggestions.count == 1 && model.suggestions[0].finalDestinationFolder.path == originalFolder.path)
        print("Passed keep, rename, extension preservation, move, edited name, undo and folder dependency retargeting.")
    }
    #endif

}
