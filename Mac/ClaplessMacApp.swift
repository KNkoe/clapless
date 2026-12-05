import AppKit
import SwiftUI

@main
struct ClaplessMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Clapless", id: "studio") {
            MainView(model: delegate.model, mic: delegate.model.mic, prompter: delegate.prompter,
                     guide: delegate.model.guide)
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
                Button("Show or Hide Position Guide") { delegate.model.guide.toggle() }
                    .keyboardShortcut("g", modifiers: .command)
                Divider()
                Button("Show or Hide Teleprompter") { delegate.prompter.toggle() }
                    .keyboardShortcut("t", modifiers: .command)
                Button("Toggle Teleprompter Audio") { delegate.prompter.show(); delegate.prompter.setAudio(!delegate.prompter.audio.enabled) }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                Button("Open Script…") { delegate.prompter.chooseFile() }
                    .keyboardShortcut("o", modifiers: .command)
                Button("Paste Script") { delegate.prompter.show(); delegate.prompter.paste() }
                Divider()
                Button("Forget Paired iPhone") { delegate.model.forgetPhone() }
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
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
        control.start { [model, prompter] command, argument, reply in
            MainActor.assumeIsolated {
                if command == "prompter" { prompter.command(argument, reply: reply) }
                else { model.command(command, argument, reply: reply) }
            }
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
