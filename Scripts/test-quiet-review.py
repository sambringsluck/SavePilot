"""macOS GUI smoke test for quiet background discovery and explicit review.

Requires a logged-in GUI session. Launches a temporary SavePilot bundle in the
background, briefly opens its review window, then quits the fixture app.
"""
from pathlib import Path
import argparse
import plistlib
import runpy
import subprocess
import tempfile
import time
import uuid

ROOT = Path(__file__).resolve().parents[1]
replay = runpy.run_path(str(ROOT / "Scripts/benchmark-native-review.py"))

PROBE = r'''
@MainActor
enum QuietReviewProbe {
    static func run(model: AppModel) async {
        let began = DispatchTime.now().uptimeNanoseconds
        func wait(_ stage: String, _ condition: () -> Bool) async throws {
            while !condition() {
                if DispatchTime.now().uptimeNanoseconds - began > 30_000_000_000 {
                    throw NSError(domain: stage, code: 1, userInfo: [NSLocalizedDescriptionKey: "pending=\(model.pendingCount), active=\(NSApp.isActive), windows=\(NSApp.windows.map { ($0.title, $0.isVisible) })"])
                }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        let result = Replay.home.appendingPathComponent("result")
        do {
            // Give SwiftUI time to present any window created at launch.
            try await Task.sleep(nanoseconds: 750_000_000)
            var focusEvents = 0
            let observed = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                object: NSApp, queue: .main) { _ in focusEvents += 1 }
            defer { NotificationCenter.default.removeObserver(observed) }
            let reviewVisible = { NSApp.windows.contains { $0.title == "SavePilot" && $0.isVisible } }
            if model.showWelcome {
                try await wait("first-run welcome sheet") {
                    NSApp.windows.contains { $0.title == "SavePilot" && $0.isVisible && $0.attachedSheet != nil }
                }
                try "PASS: first launch presented setup.".write(to: result, atomically: true, encoding: .utf8)
                exit(0)
            }
            guard !reviewVisible() else { throw NSError(domain: "UnexpectedLaunchWindow", code: 2) }
            await model.startInitialAnalysis()
            try await wait("initial backlog") { model.pendingCount == 2 }
            model.analyzeExistingFiles()
            let next = Replay.home.appendingPathComponent("Inbox/third.txt")
            try Data("Physics worksheet on momentum and force.".utf8).write(to: next)
            model.enqueueFile(next)
            try await wait("file discovery") { model.pendingCount == 3 }
            let launchedInForeground = CommandLine.arguments.contains("--foreground-test")
            // LaunchServices may deliver activation for the user's foreground
            // launch after startup. Window visibility is the invariant then.
            guard !reviewVisible(), launchedInForeground || focusEvents == 0 else {
                throw NSError(domain: "UnexpectedScanFocus", code: 3,
                    userInfo: [NSLocalizedDescriptionKey: "activations=\(focusEvents), review=\(reviewVisible())"])
            }
            // The test driver issues a real LaunchServices reopen, as Finder
            // does, so macOS can transfer activation to the target app.
            try Data().write(to: Replay.home.appendingPathComponent("ready"))
            try await wait("explicit reopen") { reviewVisible() && NSApp.isActive }
            // Look up and invoke the installed menu command via AppKit. This
            // also verifies that the shortcut is discoverable in the real menu.
            func reviewShortcut(in menu: NSMenu?) -> NSMenuItem? {
                for item in menu?.items ?? [] {
                    if item.title == "打开审核窗口", item.keyEquivalent.lowercased() == "r",
                       item.keyEquivalentModifierMask.contains([.command, .shift]) { return item }
                    if let found = reviewShortcut(in: item.submenu) { return found }
                }
                return nil
            }
            guard let shortcut = reviewShortcut(in: NSApp.mainMenu), let menu = shortcut.menu else {
                throw NSError(domain: "MissingReviewShortcut", code: 4)
            }
            NSApp.windows.first { $0.title == "SavePilot" && $0.isVisible }?.close()
            try await wait("close before shortcut") { !reviewVisible() }
            menu.performActionForItem(at: menu.index(of: shortcut))
            try await wait("shortcut review") { reviewVisible() }
            guard model.pendingCount == 3 else { throw NSError(domain: "LostPendingDecisions", code: 5) }
            let detail = launchedInForeground ? "without opening review" : "with zero activations and no review window"
            try "PASS: startup, rescan, and discovery queued three decisions \(detail); Finder reopen and the ⇧⌘R command displayed review.".write(to: result, atomically: true, encoding: .utf8)
        } catch {
            try? "FAIL: \(error)".write(to: result, atomically: true, encoding: .utf8)
        }
        exit(0)
    }
}
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--legacy", action="store_true", help="Exercise the macOS 14 presenter on a newer host.")
    parser.add_argument("--first-run", action="store_true", help="Verify onboarding presents the welcome sheet.")
    parser.add_argument("--foreground", action="store_true", help="Launch from Finder in the foreground.")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        app = work / "SavePilotQuietTest.app"
        binary = app / "Contents/MacOS/SavePilotQuietTest"
        binary.parent.mkdir(parents=True)
        info = dict(CFBundleExecutable=binary.name, CFBundleName="SavePilotQuietTest",
                    CFBundleIdentifier="test.savepilot.quiet." + uuid.uuid4().hex,
                    CFBundlePackageType="APPL", LSUIElement=False)
        (app / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
        for folder in ("Inbox", "Archive"):
            (work / folder).mkdir()
        for name in ("first", "second"):
            (work / f"Inbox/{name}.txt").write_text("Geography worksheet on landforms, karst and erosion.")
        sources = []
        for source in sorted((ROOT / "Sources/SavePilot").glob("*.swift")):
            value = replay["isolated_source"](source.stem, source.read_text(), keep_activation=True)
            if args.legacy and source.stem == "SavePilotApp":
                value = value.replace("#available(macOS 15,", "#available(macOS 99,")
            if source.stem == "AppModel":
                welcome = "true" if args.first_run else "false"
                value = value.replace("        aiBackend = .builtIn\n    }",
                    f"        aiBackend = .builtIn\n        showWelcome = {welcome}\n"
                    "        Task { await QuietReviewProbe.run(model: self) }\n    }", 1)
            path = work / source.name
            path.write_text(value)
            sources.append(path)
        # Reuse the same isolated preferences, home directory and readiness
        # clock as the AppModel benchmark. This probe uses the real GUI scenes.
        support = (ROOT / "Scripts/native-review-replay.swift").read_text().split("@main")[0]
        path = work / "QuietReviewProbe.swift"
        path.write_text("import AppKit\n" + support + PROBE)
        subprocess.run(["swiftc", "-Onone", *sources, path, "-o", binary], check=True)
        subprocess.run(["codesign", "--force", "--sign", "-", app], check=True)
        launch_options = [] if args.foreground or args.first_run else ["-g"]
        extras = ["--foreground-test"] if args.foreground else []
        subprocess.run(["open", *launch_options, "-n", app, "--args", work, *extras], check=True)
        requested = False
        deadline = time.monotonic() + 55
        while not (work / "result").exists():
            if time.monotonic() > deadline:
                raise TimeoutError("Isolated review app did not finish")
            if not requested and (work / "ready").exists():
                subprocess.run(["open", "-a", app], check=True)
                requested = True
            time.sleep(0.1)
        result = (work / "result").read_text()
        print(result)
        if not result.startswith("PASS:"):
            raise SystemExit(1)


if __name__ == "__main__":
    main()
