import Foundation

// Compile both versions with -O. The fixture lives under the system temporary directory.
@main
struct IndexRefreshEval {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let topics = ["mechanics energy force momentum", "inflation demand trade elasticity",
                      "organisms ecology biosphere genetics", "calculus derivative integral theorem"]
        for n in 0..<12 {
            let folder = root.appendingPathComponent("course-\(n)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for i in 0..<8 {
                let body = String(repeating: topics[n % topics.count] + " lesson \(i). ", count: 40)
                try body.write(to: folder.appendingPathComponent("unit-\(i).txt"), atomically: true, encoding: .utf8)
            }
        }
        let start = ProcessInfo.processInfo.systemUptime
        let first = await FolderKnowledgeIndex.build(roots: [root])
        let coldTime = ProcessInfo.processInfo.systemUptime - start
        precondition(first.count == 12)
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
        let persisted = try decoder.decode([FolderKnowledgeProfile].self, from: encoder.encode(first))

        func refresh(_ previous: [FolderKnowledgeProfile]) async -> [FolderKnowledgeProfile] {
            #if BASELINE
            return await FolderKnowledgeIndex.build(roots: [root])
            #else
            return await FolderKnowledgeIndex.build(roots: [root], reusing: previous)
            #endif
        }
        let warmStart = ProcessInfo.processInfo.systemUptime
        let warm = await refresh(persisted)
        let warmTime = ProcessInfo.processInfo.systemUptime - warmStart
        let folder = root.appendingPathComponent("course-0")
        for i in 0..<8 {
            let file = folder.appendingPathComponent("unit-\(i).txt")
            let oldDate = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate!
            var bytes = try Data(contentsOf: file)
            // Same path, size and mtime. Update in place to exercise ctime invalidation.
            let prefix = Data(String(repeating: "cartography latitude longitude maps ", count: 30).utf8)
            bytes.replaceSubrange(0..<prefix.count, with: prefix)
            try bytes.write(to: file)
            try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: file.path)
        }
        let editStart = ProcessInfo.processInfo.systemUptime
        let edited = await refresh(warm)
        let editTime = ProcessInfo.processInfo.systemUptime - editStart
        precondition(warm.count == 12 && edited.count == 12)
        precondition(edited.first { $0.path == folder.path }?.weights["cartography"] != nil)
        #if !BASELINE
        let original = Dictionary(uniqueKeysWithValues: persisted.map { ($0.path, $0.updatedAt) })
        precondition(warm.allSatisfy { original[$0.path] == $0.updatedAt })
        precondition(edited.filter { original[$0.path] != $0.updatedAt }.count == 1)
        let untouched = warm.first { $0.path != folder.path }!
        var legacy = untouched
        legacy.sampleRevision = nil
        let rebuilt = await FolderKnowledgeIndex.buildProfile(folder: URL(fileURLWithPath: legacy.path), previous: legacy)
        precondition(rebuilt?.sampleRevision != nil && rebuilt?.updatedAt != legacy.updatedAt)
        try FileManager.default.removeItem(at: folder)
        let removed = await refresh(edited)
        precondition(removed.count == 11 && !removed.contains { $0.path == folder.path })
        #endif
        print("\(coldTime) \(warmTime) \(editTime)")
    }
}
