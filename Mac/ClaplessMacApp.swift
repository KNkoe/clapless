import AppKit
import SwiftUI
import UserNotifications

@main
struct ClaplessMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Clapless", id: "studio") {
            MainView(model: delegate.model, mic: delegate.model.mic, prompter: delegate.prompter)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(MainView.design)
        // Portrait, at the right-hand edge, where it can sit beside whatever is being shown.
        .defaultWindowPlacement { _, context in
            let screen = context.defaultDisplay.visibleRect
            let design = MainView.design
            let width = min(design.width, (screen.height - 24) * design.width / design.height)
            let size = CGSize(width: width, height: width * design.height / design.width)
            return WindowPlacement(CGPoint(x: screen.maxX - size.width - 12, y: screen.minY + 12), size: size)
        }
        .commands {
            CommandMenu("Take") {
                Button("Start or Stop Take") { delegate.model.toggle() }
                    .keyboardShortcut(.return, modifiers: .command)
                Button("Pause or Resume Recording") { delegate.model.toggleRecordingPause() }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                Button("Switch iPhone Camera") { delegate.model.switchLens() }
                Divider()
                Button("Show or Hide Teleprompter") { delegate.prompter.toggle() }
                    .keyboardShortcut("t", modifiers: .command)
                Button("Toggle Teleprompter Audio") { delegate.prompter.show(); delegate.prompter.setAudio(!delegate.prompter.audio.enabled) }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                Button("Open Script…") { delegate.prompter.chooseFile() }
                    .keyboardShortcut("o", modifiers: .command)
                Button("Paste Script") { delegate.prompter.show(); delegate.prompter.paste() }
                Divider()
                Button("Open Editor for Latest Take") {
                    if let take = delegate.model.takes.first { delegate.model.openEditor(take.take) }
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                Toggle("Open Editor After Each Take", isOn: Binding(
                    get: { delegate.model.editorAfterTake }, set: { delegate.model.editorAfterTake = $0 }))
                Divider()
                Button("Forget Paired iPhone") { delegate.model.forgetPhone() }
            }
        }

        // One editor for each take, opened when a take stops or from the Takes list.
        WindowGroup("Editor", id: "editor", for: String.self) { $take in
            if let take {
                EditorView(take: take, mac: delegate.model)
                    .preferredColorScheme(.dark)
                    .frame(minWidth: 1080, minHeight: 700)
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(EditorView.size)
        // Beside the main window, which floats at the right-hand edge, so it never covers the Edit button.
        .defaultWindowPlacement { _, context in
            let screen = context.defaultDisplay.visibleRect
            let width = min(EditorView.size.width, max(1080, screen.width - MainView.design.width - 36))
            let height = min(EditorView.size.height, screen.height - 24)
            let x = max(screen.minX + 12, screen.maxX - MainView.design.width - 24 - width)
            return WindowPlacement(CGPoint(x: x, y: screen.minY + 12), size: CGSize(width: width, height: height))
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let model = MacModel()
    lazy var prompter = Prompter(model: model)
    private let control = ControlSocket()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A second copy would fight over the microphone, the take folders and the command socket.
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0 != .current }
        if let other = others.first {
            other.activate()
            NSApp.terminate(nil)
            return
        }
        _ = prompter
        model.start()
        UNUserNotificationCenter.current().delegate = self
        _ = AgentCatalog.shared
        // Edits still running from before a quit, or waiting for their take, carry on.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [model] in EditorModel.resume(mac: model) }
        control.start { [model, prompter] command, argument, reply in
            MainActor.assumeIsolated {
                if command == "prompter" { prompter.command(argument, reply: reply) }
                else { model.command(command, argument, reply: reply) }
            }
        }
    }

    /// "Your video is ready" shows even while Clapless is in front.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    /// Clicking it opens that take's editor.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let take = response.notification.request.content.userInfo["take"] as? String
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                NSApp.activate()
                if let take { self.model.openEditor(take) }
            }
            completionHandler()
        }
    }

    /// Closing the main window quits (see `WindowShape`), whether or not the teleprompter is open.
    /// Closing the teleprompter alone never does.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Quitting during a take stops it properly first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        prompter.hide()
        guard model.phase != .idle else { return .terminateNow }
        model.stopTake(because: "Clapless was quit during the take") {
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
