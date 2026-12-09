import AppKit
import SwiftUI

@main
struct SavePilotApp: App {
    @StateObject private var model = AppModel()
    @NSApplicationDelegateAdaptor private var appDelegate: ReviewAppDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarView()
                .environmentObject(model)
        } label: {
            ReviewStatusItem(model: model, appDelegate: appDelegate)
        }
        .menuBarExtraStyle(.window)

        // Window launch suppression is available starting with macOS 15.
        // On macOS 14 the presenter creates a window on explicit demand.
        if #available(macOS 15, *) {
            Window("SavePilot", id: "review") {
                ReviewWindowContent(model: model)
            }
            .defaultSize(width: 920, height: 620)
            .restorationBehavior(.disabled)
            .defaultLaunchBehavior(.suppressed)
        }

        Settings {
            SettingsView()
                .environmentObject(model)
        }
        .commands {
            CommandGroup(after: .windowArrangement) {
                OpenReviewButton(model: model)
                    .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
    }
}

@MainActor
private final class ReviewAppDelegate: NSObject, NSApplicationDelegate {
    var showReview: (() -> Void)?

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showReview?()
        return false
    }
}

private struct ReviewStatusItem: View {
    @ObservedObject var model: AppModel
    let appDelegate: ReviewAppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if model.pendingCount > 0 {
                Text("\(Image(systemName: "tray.full.fill")) \(model.pendingCount)")
            } else {
                Image(systemName: "tray")
            }
        }
        .accessibilityLabel("SavePilot，\(model.pendingCount) 项待审核")
        .onAppear {
            let initialAppearance = appDelegate.showReview == nil
            appDelegate.showReview = { ReviewWindowPresenter.show(model: model, openWindow: openWindow) }
            if initialAppearance, model.showWelcome { appDelegate.showReview?() }
        }
    }
}

struct OpenReviewButton: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("打开审核窗口") { ReviewWindowPresenter.show(model: model, openWindow: openWindow) }
            .help("打开审核窗口（⇧⌘R）")
    }
}

private struct ReviewWindowContent: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ReviewView()
            .environmentObject(model)
            .onAppear { model.refreshPermissions() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                model.refreshPermissions()
            }
    }
}

@MainActor
enum ReviewWindowPresenter {
    private static var legacyWindow: NSWindow?

    static func show(model: AppModel, openWindow: OpenWindowAction) {
        if #available(macOS 15, *) {
            openWindow(id: "review")
        } else {
            if legacyWindow == nil {
                let controller = NSHostingController(rootView: ReviewWindowContent(model: model))
                let window = NSWindow(contentViewController: controller)
                window.title = "SavePilot"
                window.setContentSize(NSSize(width: 920, height: 620))
                window.styleMask.insert([.resizable, .miniaturizable])
                window.isReleasedWhenClosed = false
                window.center()
                legacyWindow = window
            }
            legacyWindow?.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }
}
