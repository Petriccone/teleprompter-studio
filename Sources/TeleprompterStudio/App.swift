import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var store: Store?
    /// Opens the main window again (set from SwiftUI, which owns the window).
    var reopenWindow: (() -> Void)?

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            if let w = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isVisible && $0.isMiniaturized }) {
                w.deminiaturize(nil)
            } else {
                reopenWindow?()
            }
        }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // finish an open recording so the end of the file isn't lost
        let waiting = MainActor.assumeIsolated { CameraController.active?.finishBeforeQuit() ?? false }
        return waiting ? .terminateLater : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { store?.saveNow() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    // like Apple's apps: closing the window keeps the app in the Dock; clicking the icon reopens it
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct TeleprompterStudioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var store = Store()
    @StateObject private var nav = Navigator()

    var body: some Scene {
        Window("Teleprompter Studio", id: "main") {
            RootView()
                .environmentObject(store)
                .environmentObject(nav)
                .frame(minWidth: 980, minHeight: 640)
                .preferredColorScheme(.dark)
                .background(ReopenHook(delegate: delegate))
                .onAppear { delegate.store = store }
                .onDisappear {
                    // window closed: save now and come back to the library (camera and mic are off)
                    store.saveNow()
                    nav.route = .library
                }
        }
        .defaultSize(width: 1280, height: 820)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Novo roteiro") {
                    let s = store.newScript()
                    nav.route = .library
                    nav.section = .scripts
                    nav.editingID = s.id
                }
                .keyboardShortcut("n")
            }
            CommandMenu("Roteiro") {
                Button("Ler no teleprompter") { if let id = nav.editingID { nav.route = .reader(id) } }
                    .keyboardShortcut("l", modifiers: [.command])
                    .disabled(nav.editingID == nil || nav.route != .library)
                Button("Gravar com a câmera") { if let id = nav.editingID { nav.route = .recorder(id) } }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(nav.editingID == nil || nav.route != .library)
                Divider()
                Button("Voltar para a biblioteca") { nav.route = .library }
                    .disabled(nav.route == .library)
            }
        }
    }
}

/// Hands SwiftUI's openWindow action to the app delegate, for the Dock icon click.
private struct ReopenHook: View {
    let delegate: AppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Color.clear.onAppear {
            delegate.reopenWindow = { openWindow(id: "main") }
        }
    }
}
