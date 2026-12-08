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
}
