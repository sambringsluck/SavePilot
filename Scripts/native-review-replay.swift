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
        #if REVIEW_RECEIPTS
        if scenario.hasPrefix("receipt-") {
            try await testReceipts(model, inbox: inbox, scenario: scenario)
            return
        }
        #endif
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
        #if REVIEW_SHARING
        let stamp = ContentRevision(source)
        precondition(model.sourceForSharing(keep, asSeen: stamp) == source)
        precondition(model.sourceForSharing(row(source, archive), asSeen: stamp) == nil)
        precondition(model.suggestions.map(\.id) == [keep.id] && model.moveHistory.isEmpty)
        #endif
        model.confirmEditedPath(inbox.path, for: keep)
        precondition(model.suggestions.isEmpty && model.moveHistory.isEmpty && fm.fileExists(atPath: source.path))

        let alias = archive.appendingPathComponent("source-link", isDirectory: true)
        try fm.createSymbolicLink(at: alias, withDestinationURL: inbox)
        let aliasKeep = row(source, alias)
        model.suggestions = [aliasKeep]
        model.confirmEditedPath(alias.path, for: aliasKeep)
        precondition(aliasKeep.reviewAction == .keep && model.moveHistory.isEmpty
                     && fm.fileExists(atPath: source.path), "A folder alias must keep the original file in place")

        #if REVIEW_CHOICE_PATHS
        let displayedKeep = aliasKeep.reviewChoice(for: alias, name: source.lastPathComponent)
        try fm.removeItem(at: alias)
        try fm.createSymbolicLink(at: alias, withDestinationURL: archive)
        model.suggestions = [aliasKeep]
        model.confirmEditedPath(alias.path, for: aliasKeep, expecting: displayedKeep)
        precondition(model.suggestions.count == 1 && model.moveHistory.isEmpty && fm.fileExists(atPath: source.path),
                     "A stale keep button must never move a file after a link changes")
        let displayedMove = aliasKeep.reviewChoice(for: alias, name: source.lastPathComponent)
        let other = archive.appendingPathComponent("Nested", isDirectory: true)
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        try fm.removeItem(at: alias)
        try fm.createSymbolicLink(at: alias, withDestinationURL: other)
        model.confirmEditedPath(alias.path, for: aliasKeep, expecting: displayedMove)
        precondition(model.suggestions.count == 1 && model.moveHistory.isEmpty && fm.fileExists(atPath: source.path),
                     "A stale move button must not silently switch destination folders")

        let bridge = inbox.appendingPathComponent("bridge", isDirectory: true)
        try fm.createSymbolicLink(at: bridge, withDestinationURL: other)
        let missingPath = bridge.path + "/../New/Unit"
        let target = URL(fileURLWithPath: missingPath, isDirectory: true)
        let nested = row(source, target)
        let physicalTarget = archive.appendingPathComponent("New/Unit", isDirectory: true)
        let displayedNested = nested.reviewChoice(for: target, name: source.lastPathComponent)
        precondition(displayedNested.action == .move && displayedNested.folder.path == physicalTarget.standardizedFileURL.path)
        let viaMissing = inbox.path + "/unused/../bridge/../New/Unit"
        precondition(FileSuggestion.resolvedReviewFolder(URL(fileURLWithPath: viaMissing)).path == displayedNested.folder.path)
        model.suggestions = [nested]
        model.confirmEditedPath(missingPath, for: nested, expecting: displayedNested)
        precondition(fm.fileExists(atPath: physicalTarget.appendingPathComponent("notes.txt").path))
        precondition(!fm.fileExists(atPath: inbox.appendingPathComponent("New").path))
        model.undoLastMove()
        precondition(fm.fileExists(atPath: source.path))

        try fm.removeItem(at: alias)
        try fm.createSymbolicLink(at: alias, withDestinationURL: inbox)
        let aliasRename = row(source, alias, "alias-edited.txt")
        let displayRename = aliasRename.reviewChoice(for: alias, name: aliasRename.proposedFileName)
        precondition(displayRename.action == .rename)
        model.suggestions = [aliasRename]
        model.confirmEditedPath(alias.path, for: aliasRename, expecting: displayRename)
        precondition(fm.fileExists(atPath: inbox.appendingPathComponent("alias-edited.txt").path))
        model.undoLastMove()
        precondition(fm.fileExists(atPath: source.path))
        print("Passed physical folder aliases, in-place rename, linked parent traversal, new directories and stale keep/move confirmations.")
        #endif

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
        #if REVIEW_CHOICE_PATHS
        try fm.removeItem(at: alias)
        try fm.createSymbolicLink(at: alias, withDestinationURL: archive)
        let viaAlias = row(source, alias.appendingPathComponent("Project", isDirectory: true))
        model.suggestions = [relocation, viaAlias]
        precondition(model.relocationPrerequisite(for: viaAlias)?.id == relocation.id)
        model.confirmEditedPath(viaAlias.finalDestinationFolder.path, for: viaAlias)
        precondition(model.suggestions.count == 2 && fm.fileExists(atPath: source.path))
        #endif
        model.confirmEditedPath(inbox.path, fileName: "Project", for: relocation)
        precondition(model.suggestions.count == 1 && model.suggestions[0].finalDestinationFolder.path == originalFolder.path)
        print("Passed keep, rename, extension preservation, move, edited name, undo and folder dependency retargeting.")
    }
    #endif

    #if REVIEW_RECEIPTS
    @MainActor private static func testReceipts(_ model: AppModel, inbox: URL, scenario: String) async throws {
        let fm = FileManager.default
        let archive = Replay.home.appendingPathComponent("Archive")
        for dir in [inbox, archive] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        let keep = inbox.appendingPathComponent("keep.txt")
        let rejected = inbox.appendingPathComponent("rejected.txt")
        let renamed = inbox.appendingPathComponent("renamed.txt")
        let replacement = inbox.appendingPathComponent("new-at-same-path.txt")
        let unconfirmed = inbox.appendingPathComponent("pending.txt")
        let original = inbox.appendingPathComponent("moved.txt")
        let occupied = archive.appendingPathComponent("moved.txt")
        let actual = archive.appendingPathComponent("moved 2.txt")
        let history = Replay.home.appendingPathComponent("move-history.json")
        let store = ReviewedFileStore()
        func row(_ url: URL, _ folder: URL, _ name: String? = nil) -> FileSuggestion {
            FileSuggestion(id: UUID(), source: url, destinationFolder: folder,
                proposedFolderName: "", reason: "test", summary: "", confidence: 0.6,
                createsFolder: false, detectedAt: Date(), proposedFileName: name)
        }
        func settle() async throws {
            await model.relationshipScanTask?.value
            let until = Date().addingTimeInterval(30)
            while model.processingQueue {
                guard Date() < until else { throw NSError(domain: "ReviewQueueTimedOut", code: 1) }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
        }
        if scenario == "receipt-seed" {
            for file in [keep, rejected, replacement, unconfirmed, original, occupied] {
                try Data("fixture".utf8).write(to: file)
            }
            for file in [keep, replacement] {
                let item = row(file, inbox)
                model.suggestions = [item]
                model.confirm(item)
            }
            let declined = row(rejected, archive)
            model.suggestions = [declined]
            model.dismiss(declined)
            let renameSource = inbox.appendingPathComponent("rename-me.txt")
            try Data("rename".utf8).write(to: renameSource)
            let rename = row(renameSource, inbox, renamed.lastPathComponent)
            model.suggestions = [rename]
            model.confirm(rename)
            let move = row(original, archive)
            model.suggestions = [move]
            model.confirm(move)
            precondition(model.moveHistory.first?.destinationPath == actual.path)
            try JSONEncoder().encode(model.moveHistory).write(to: history)
            for url in [keep, rejected, renamed, actual, replacement] { precondition(store.contains(url)) }
            precondition(!store.contains(occupied) && !store.contains(unconfirmed))
            model.suggestions = [row(unconfirmed, archive)] // Simulate closing the review window.
            print("Persisted keep, rejection-as-keep, rename and collision-resolved move; pending row stays unreviewed.")
            return
        }
        if scenario == "receipt-startup" {
            await model.startInitialAnalysis()
            try await settle()
            precondition(model.suggestions.map(\.source.standardizedFileURL.path) == [unconfirmed.standardizedFileURL.path])
            #if REVIEW_SHARING
            let queued = model.suggestions[0]
            guard let shareSource = model.sourceForSharing(queued, asSeen: nil) else {
                preconditionFailure("An unchanged queued source must be readable for sharing")
            }
            precondition(shareSource.standardizedFileURL.path == unconfirmed.standardizedFileURL.path,
                         "Sharing must select the queued file")
            let originalBytes = try Data(contentsOf: shareSource)
            precondition(originalBytes == Data("fixture".utf8))
            try Data("replacement at same path".utf8).write(to: unconfirmed, options: .atomic)
            precondition(model.sourceForSharing(queued, asSeen: ContentRevision(unconfirmed)) == nil)
            precondition(model.suggestions.map(\.id) == [queued.id] && !store.contains(unconfirmed))
            #endif
            print("Cold startup recovered only the outstanding file.")
            return
        }
        for url in [keep, rejected, renamed, actual, replacement] {
            precondition(store.contains(url))
            model.enqueueFile(url)              // Live monitor path
            model.enqueueFile(url, allowExisting: true)
        }
        try await settle()
        precondition(model.suggestions.isEmpty && Replay.events.isEmpty)
        // The outstanding file is deliberately older than all completed files.
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: unconfirmed.path)
        model.analyzeExistingFiles(limit: 1)
        try await settle()
        precondition(model.suggestions.map(\.source.standardizedFileURL.path) == [unconfirmed.standardizedFileURL.path], "Expected pending file, got \(model.suggestions.map(\.source.path)); status=\(model.existingScanStatus)")
        model.confirm(rowForKeep(model.suggestions[0], in: inbox))
        let oldDate = try fm.attributesOfItem(atPath: keep.path)[.modificationDate] as! Date
        try Data("changed".utf8).write(to: keep)
        try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: keep.path)
        try Data("fixture".utf8).write(to: replacement, options: .atomic)
        for file in [keep, replacement] {
            precondition(!store.contains(file))
            model.enqueueFile(file, allowExisting: true)
        }
        try await settle()
        precondition(Set(model.suggestions.map(\.source.path)) == [keep.path, replacement.path])
        model.moveHistory = try JSONDecoder().decode([MoveRecord].self, from: Data(contentsOf: history))
        model.undoLastMove()
        precondition(fm.fileExists(atPath: original.path) && !store.contains(original) && !store.contains(actual))
        model.enqueueFile(original, allowExisting: true)
        try await settle()
        precondition(model.suggestions.contains { $0.source.path == original.path })
        let legacy = Replay.home.appendingPathComponent("legacy.txt")
        try Data("legacy".utf8).write(to: legacy)
        let oldMove = try FileMover.move(legacy, to: archive)
        let target = URL(fileURLWithPath: oldMove.destinationPath)
        precondition(!store.contains(target))
        store.importLegacyMoves([oldMove])
        precondition(store.contains(target), "A recent unchanged historical move should be recognized")
        try await Task.sleep(nanoseconds: 20_000_000)
        try Data("legacy".utf8).write(to: target, options: .atomic)
        store.importLegacyMoves([oldMove])
        precondition(!store.contains(target), "Historical paths must not mark replacement files reviewed")
        // A failed operation must not generate a receipt.
        let failed = row(keep, target)
        model.suggestions = [failed]
        model.confirm(failed)
        precondition(!store.contains(keep) && model.suggestions.contains(where: { $0.id == failed.id }))

        let project = inbox.appendingPathComponent("Project")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        let done = project.appendingPathComponent("done.txt")
        let unseen = project.appendingPathComponent("unseen.txt")
        for file in [done, unseen] { try Data("fixture".utf8).write(to: file) }
        let decided = row(done, project)
        model.suggestions = [decided]
        model.confirm(decided)
        let relocation = row(project, archive)
        model.suggestions = [relocation]
        model.confirm(relocation)
        let relocated = archive.appendingPathComponent("Project")
        precondition(store.contains(relocated.appendingPathComponent("done.txt")))
        precondition(!store.contains(relocated.appendingPathComponent("unseen.txt")))
        model.undoLastMove()
        precondition(store.contains(done) && !store.contains(unseen) && !store.contains(project))
        print("Legacy unchanged destinations migrated conservatively; failed moves and untouched children remain eligible.")
        print("Fresh process suppressed completed versions, filled a one-file quota, and re-reviewed edited, replaced and undone files.")
    }

    private static func rowForKeep(_ item: FileSuggestion, in folder: URL) -> FileSuggestion {
        FileSuggestion(id: item.id, source: item.source, destinationFolder: folder, proposedFolderName: "",
            reason: item.reason, summary: item.summary, confidence: item.confidence,
            createsFolder: false, detectedAt: item.detectedAt, proposedFileName: item.source.lastPathComponent)
    }
    #endif

}
