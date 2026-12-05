import AppKit
import SwiftUI

/// A narrow window drawn like a schematic: the picture fills its whole width, and everything else
/// sits quietly in ruled rows beneath it. The window keeps the shape that makes that fit.
struct MainView: View {
    /// The layout at its usual size. The window scales all of it together.
    static let design = CGSize(width: 400, height: 34 + 400 * 16 / 9 + 160)
    static let narrowest: CGFloat = 360

    @ObservedObject var model: MacModel
    @ObservedObject var mic: MicMonitor
    @ObservedObject var prompter: Prompter
    @ObservedObject var guide: PositionGuide
    @AppStorage("floatOnTop") private var floating = true
    @State private var showTakes = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        GeometryReader { window in
            let u = window.size.width / Self.design.width
            VStack(spacing: 0) {
                header(u).frame(height: 34 * u - 1)
                Rule()
                viewfinder(u).frame(width: window.size.width, height: window.size.width * 16 / 9)
                deck(u).frame(maxHeight: .infinity)
            }
        }
        .background(Brand.ink)
        .overlay { if model.choosing { RecordChooser(model: model, audio: prompter.audio).transition(.opacity) } }
        .overlay { PairingView(model: model) }
        .background(WindowShape(floating: floating, hidden: model.mode == .edit, closed: { prompter.hide() }))
        .ignoresSafeArea()
        .animation(.easeOut(duration: 0.18), value: model.choosing)
        // Edit mode: the recorder and teleprompter step aside for the editor.
        .onChange(of: model.editorRequest) { _, _ in
            prompter.hide()
            openWindow(id: "editor")
        }
    }

    private var recording: Bool { model.phase == .recording || model.phase == .stopping }

    /// Whether the guide is on the picture. Asked of the phase here too, so it goes the moment a take starts.
    private var guiding: Bool { guide.showing && model.phase == .idle && !showTakes }

    // MARK: - Title strip

    private func header(_ u: CGFloat) -> some View {
        ZStack {
            ModeSwitch(model: model, scale: u)
            HStack(spacing: 0) {
                connectionButton(u)
                Spacer()
                Button { prompter.toggle() } label: {
                    Image(systemName: "text.alignleft")
                        .font(.system(size: 11 * u, weight: .semibold))
                        .foregroundStyle(prompter.shown ? Brand.bone : Brand.grey)
                        .frame(width: 30 * u, height: 32 * u)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .help(prompter.shown ? "Close the teleprompter (⌘T)" : "Open the teleprompter (⌘T)")
                .accessibilityLabel("Teleprompter")
                .accessibilityAddTraits(prompter.shown ? .isSelected : [])
                Button { floating.toggle() } label: {
                    Image(systemName: floating ? "pin.fill" : "pin")
                        .font(.system(size: 11 * u, weight: .semibold))
                        .foregroundStyle(floating ? Brand.bone : Brand.grey)
                        .frame(width: 30 * u, height: 32 * u)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .help(floating ? "Stays above other windows" : "Keep above other windows")
                .accessibilityLabel("Keep above other windows")
                .accessibilityAddTraits(floating ? .isSelected : [])
                RecorderSettings(guide: guide, guidesOn: guide.enabled, u: u).equatable()
            }
        }
    }

    /// Disconnect when the filming is done, so the iPhone stops and closes; Connect to come back.
    @ViewBuilder private func connectionButton(_ u: CGFloat) -> some View {
        if model.disconnected || model.canDisconnect {
            Button { model.disconnected ? model.connect() : model.disconnect() } label: {
                Caption(text: model.disconnected ? "Connect" : model.leaving ? "Leave now" : "Disconnect",
                        size: 9.5 * u, colour: Brand.bone)
                    .padding(.horizontal, 8 * u)
                    .frame(height: 22 * u)
                    .overlay(Rectangle().strokeBorder(Brand.rule, lineWidth: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .padding(.leading, 10 * u)
            .help(model.disconnected ? "Link to the iPhone again. Open Clapless on it first."
                  : model.leaving ? "Disconnect now. The take finishes sending next time."
                  : "Stop the iPhone's camera and close Clapless on it")
        }
    }

    // MARK: - Camera

    private func viewfinder(_ u: CGFloat) -> some View {
        ZStack {
            Color.black
            if let image = model.preview {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    // Both cameras are shown like a mirror: move left and the picture moves left.
                    // Only what is shown is flipped; camera.mov is not, so writing reads correctly.
                    .scaleEffect(x: -1)
                    .accessibilityLabel("Live picture from the iPhone")
            } else {
                Placeholder(message: model.disconnected ? "Disconnected. To film again, open Clapless on your iPhone, then Connect."
                            : model.linked ? "Waiting for the picture"
                            : model.pairedName == nil ? "To pair, open Clapless on your iPhone"
                            : "Open Clapless on your iPhone")
            }
            if guiding {
                GuideOverlay(target: guide.target, level: guide.verdict == .tip(.leaning) ? guide.tilt : nil)
            }
            CornerMarks(length: 14 * u)
                .stroke(Brand.bone.opacity(0.55), lineWidth: 1)
                .padding(10 * u)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .topLeading) { stateTag(u).padding(18 * u) }
        .overlay(alignment: .topTrailing) {
            VStack(alignment: .trailing, spacing: 8 * u) {
                lensTag(u)
                torchTag(u)
            }
            .padding(18 * u)
        }
        .overlay(alignment: .bottom) {
            VStack(alignment: .trailing, spacing: 8 * u) {
                if guiding { GuideControls(guide: guide).environment(\.unit, u) }
                warnings(u).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(18 * u)
        }
        .overlay(alignment: .top) { extendingTag(u).padding(.top, 50 * u) }
        .overlay { if showTakes { TakesView(model: model) } }
        .overlay(Rectangle().strokeBorder(recording ? (model.recordingPaused ? Brand.amber : Brand.red) : .clear, lineWidth: 2))
        .overlay(alignment: .top) { Rule().opacity(recording ? 0 : 1) }
        .overlay(alignment: .bottom) { Rule().opacity(recording ? 0 : 1) }
        .clipped()
    }

    /// Back from the editor: the next take is added to that video, unless this is let go.
    @ViewBuilder private func extendingTag(_ u: CGFloat) -> some View {
        if let take = model.extending, let record = model.takes.first(where: { $0.take == take }) {
            HStack(spacing: 8 * u) {
                Caption(text: "Adds to " + record.created.formatted(.dateTime.day().month(.abbreviated).hour().minute()),
                        size: 9.5 * u, colour: Brand.bone)
                if model.phase == .idle {
                    Button { model.extending = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 8 * u, weight: .bold)).foregroundStyle(Brand.grey)
                            .frame(width: 16 * u, height: 16 * u).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .help("Record a new video instead")
                    .accessibilityLabel("Record a new video instead")
                }
            }
            .padding(.leading, 10 * u).padding(.trailing, 4 * u)
            .frame(height: 24 * u)
            .background(Brand.ink.opacity(0.8))
            .overlay(Rectangle().strokeBorder(Brand.amber.opacity(0.7), lineWidth: 1))
            .help("The next take joins this video, then the editor opens again")
        }
    }

    private func stateTag(_ u: CGFloat) -> some View {
        HStack(spacing: 7 * u) {
            Rectangle().fill(stateColour).frame(width: 7 * u, height: 7 * u)
            if recording {
                Text(model.phase == .stopping ? "SAVING" : model.pauseChanging ? (model.recordingPaused ? "RESUMING" : "PAUSING") : model.recordingPaused ? "PAUSED  " + timecode(model.elapsed) : timecode(model.elapsed)).font(Brand.digits(15 * u, 700))
            } else {
                Caption(text: model.phase == .starting ? "Starting"
                        : model.deviceBlocker == nil ? "Ready" : "Not ready", size: 10.5 * u, colour: Brand.bone)
            }
        }
        .foregroundStyle(recording ? Brand.ink : Brand.bone)
        .padding(.horizontal, 9 * u)
        .frame(height: 26 * u)
        .background(recording ? (model.recordingPaused ? Brand.amber : Brand.red) : Brand.ink.opacity(0.72))
        .overlay(Rectangle().strokeBorder(recording ? .clear : Brand.rule, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private var stateColour: Color {
        if recording { return Brand.ink }
        return model.phase == .idle && model.deviceBlocker == nil ? Brand.green : Brand.amber
    }

    @ViewBuilder private func lensTag(_ u: CGFloat) -> some View {
        if let status = model.status, !recording {
            Button { model.switchLens() } label: {
                HStack(spacing: 7 * u) {
                    Caption(text: "4K \(status.lens == .back ? "Back" : "Front")", size: 10.5 * u, colour: Brand.bone)
                    Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 10 * u, weight: .semibold))
                }
                .foregroundStyle(Brand.bone)
                .padding(.horizontal, 9 * u)
                .frame(height: 26 * u)
                .background(Brand.ink.opacity(0.72))
                .overlay(Rectangle().strokeBorder(Brand.rule, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .disabled(model.phase != .idle)
            .help("Switch between the back and front camera")
        }
    }

    /// The iPhone's flashlight: one button for on and off, and while it is on, one for brightness.
    @ViewBuilder private func torchTag(_ u: CGFloat) -> some View {
        if let torch = model.status?.torch, !recording {
            let on = torch != .off
            HStack(spacing: 0) {
                Button { model.toggleTorch() } label: {
                    HStack(spacing: 7 * u) {
                        Image(systemName: on ? "flashlight.on.fill" : "flashlight.off.fill")
                            .font(.system(size: 10 * u, weight: .semibold))
                        Caption(text: on ? "Light" : "Light Off", size: 10.5 * u, colour: on ? Brand.ink : Brand.bone)
                    }
                    .foregroundStyle(on ? Brand.ink : Brand.bone)
                    .padding(.horizontal, 9 * u)
                    .frame(height: 26 * u)
                    .background(on ? Brand.bone : .clear)
                    .contentShape(Rectangle())
                }
                .help(on ? "Turn the iPhone light off" : "Turn the iPhone light on")
                .accessibilityLabel("iPhone light")
                .accessibilityValue(on ? "On, \(torch.rawValue)" : "Off")
                if on {
                    Button { model.brightenTorch() } label: {
                        Caption(text: torch == .medium ? "Med" : torch.rawValue.capitalized, size: 10.5 * u,
                                colour: Brand.bone)
                            .frame(minWidth: 40 * u)
                            .frame(height: 26 * u)
                            .contentShape(Rectangle())
                    }
                    .help("Change brightness: low, medium, high")
                    .accessibilityLabel("Light brightness, \(torch.rawValue)")
                }
            }
            .background(Brand.ink.opacity(0.72))
            .overlay(Rectangle().strokeBorder(Brand.rule, lineWidth: 1))
            .buttonStyle(PressStyle())
            .disabled(model.phase != .idle)
        }
    }

    /// The only things allowed over the picture while it is being framed. The position has a row of
    /// its own at the bottom, so other warnings can never hide it.
    @ViewBuilder private func warnings(_ u: CGFloat) -> some View {
        let all = model.warnings
        let verdict = guiding ? guide.verdict : .waiting
        let tip: String? = if case .tip(let found) = verdict { found.text } else { nil }
        if !all.isEmpty || tip != nil {
            VStack(spacing: 0) {
                ForEach(Array(all.prefix(2).enumerated()), id: \.element) { index, text in
                    if index > 0 { Rule() }
                    warningRow(text, more: index == 1 ? all.count - 2 : 0, u)
                }
                if let tip {
                    if !all.isEmpty { Rule() }
                    warningRow(tip, more: 0, u)
                } else if verdict == .good {
                    Rule()
                    positionGood(u).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(Brand.ink.opacity(0.84))
            .overlay(Rectangle().strokeBorder(Brand.amber.opacity(0.7), lineWidth: 1))
            .help((all + [tip].compactMap { $0 }).joined(separator: "\n"))
        } else if verdict == .good {
            positionGood(u)
                .background(Brand.ink.opacity(0.72))
                .overlay(Rectangle().strokeBorder(Brand.rule, lineWidth: 1))
        }
    }

    private func warningRow(_ text: String, more: Int, _ u: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8 * u) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9 * u))
                .foregroundStyle(Brand.amber)
            Text(text).font(Brand.font(11.5 * u, 600)).foregroundStyle(Brand.bone)
            Spacer(minLength: 0)
            if more > 0 {
                Text("+\(more)").font(Brand.digits(11 * u, 600)).foregroundStyle(Brand.grey)
            }
        }
        .padding(.horizontal, 10 * u)
        .padding(.vertical, 6 * u)
    }

    private func positionGood(_ u: CGFloat) -> some View {
        HStack(spacing: 7 * u) {
            Rectangle().fill(Brand.green).frame(width: 7 * u, height: 7 * u)
            Caption(text: "Position good", size: 10.5 * u, colour: Brand.bone)
        }
        .padding(.horizontal, 10 * u)
        .padding(.vertical, 6 * u)
        .accessibilityElement(children: .combine)
    }

    // MARK: - The deck: inputs, record, and one line of news

    private func deck(_ u: CGFloat) -> some View {
        VStack(spacing: 0) {
            if recording {
                track("Face", model.faceHistory, u).frame(height: 48 * u)
                Rule()
                track("Mic", mic.history, u).frame(height: 34 * u)
            } else {
                AudioInView(mic: mic, locked: model.phase != .idle).frame(height: 48 * u)
                Rule()
                ScreenInView(model: model).frame(height: 34 * u)
            }
            Rule()
            transport(u).frame(maxHeight: .infinity)
            Rule()
            StatusLine(model: model, mic: mic).frame(height: 28 * u)
        }
        .environment(\.unit, u)
    }

    private func track(_ label: String, _ levels: [Double], _ u: CGFloat) -> some View {
        DeckRow(label: label) {
            Waveform(levels: levels).padding(.vertical, 6 * u).padding(.trailing, 12 * u)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) sound")
    }

    private func transport(_ u: CGFloat) -> some View {
        let idle = model.phase == .idle
        let blocker = idle ? model.deviceBlocker : nil
        let off = blocker != nil || model.phase == .stopping
        return HStack(spacing: 0) {
            Button { showTakes.toggle() } label: {
                VStack(spacing: 4 * u) {
                    Image(systemName: showTakes ? "xmark" : "square.stack").font(.system(size: 15 * u))
                    Caption(text: showTakes ? "Close" : "Takes", size: 9.5 * u, colour: Brand.bone)
                }
                .foregroundStyle(Brand.bone)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            Rule(vertical: true)
            Button { showTakes = false; model.toggle() } label: {
                ZStack {
                    Circle().strokeBorder(Brand.bone, lineWidth: 1.5)
                    RoundedRectangle(cornerRadius: (idle ? 18 : 3) * u, style: .continuous)
                        .fill(Brand.red)
                        .frame(width: (idle ? 36 : 18) * u, height: (idle ? 36 : 18) * u)
                }
                .frame(width: 46 * u, height: 46 * u)
                .frame(width: 112 * u)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .animation(.snappy(duration: 0.22), value: idle)
            }
            .buttonStyle(PressStyle())
            .disabled(off)
            .opacity(off ? 0.35 : 1)
            .help(blocker ?? (idle ? "Start take (⌘↩)" : "Stop take (⌘↩)"))
            .accessibilityLabel(idle ? "Start take" : "Stop take")
            Rule(vertical: true)
            if model.phase == .recording {
                Button { model.toggleRecordingPause() } label: {
                    VStack(spacing: 4 * u) {
                        Image(systemName: model.recordingPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 16 * u, weight: .semibold))
                        Caption(text: model.recordingPaused ? "Resume" : "Pause", size: 9.5 * u, colour: Brand.bone)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle()).disabled(!model.canPause)
                .opacity(model.canPause ? 1 : 0.4)
                .help(model.pauseUnavailable ?? (model.recordingPaused ? "Resume recording" : "Pause recording"))
                .accessibilityLabel(model.recordingPaused ? "Resume recording" : "Pause recording")
            } else {
                phoneInfo(u).frame(maxWidth: .infinity)
            }
        }
    }

    /// Battery, room left and the light on the face. They update several times a second.
    private func phoneInfo(_ u: CGFloat) -> some View {
        VStack(spacing: 3 * u) {
            if let status = model.status {
                HStack(spacing: 4 * u) {
                    if status.charging { Image(systemName: "bolt.fill").font(.system(size: 9 * u)) }
                    Text(status.battery >= 0 ? "\(Int(status.battery * 100))%" : "—").font(Brand.digits(13 * u, 700))
                    Text("· \(room(Int(status.minutesLeft)))").font(Brand.digits(11 * u, 500)).foregroundStyle(Brand.grey)
                }
                if let light = LightAdvice.reading(iso: status.iso, shutterSeconds: status.shutterSeconds),
                   light.level != .dark {
                    let colour = light.level == .good ? Brand.green : Brand.amber
                    HStack(spacing: 5 * u) {
                        Rectangle().fill(colour).frame(width: 5 * u, height: 5 * u)
                        Caption(text: light.level == .good ? "Light good" : "A bit dim", size: 9.5 * u)
                    }
                    .help("ISO \(light.iso). Lower means a cleaner picture; under 800 is good.")
                }
            } else {
                Image(systemName: "iphone.slash").font(.system(size: 14 * u))
                Caption(text: "No iPhone", size: 9.5 * u)
            }
        }
        .foregroundStyle(Brand.bone)
        .lineLimit(1)
        .help("iPhone battery and recording time left")
        .accessibilityElement(children: .combine)
    }

    private func room(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) m" : "\(minutes) m"
    }
}

/// The gear at the top. Its own view, so the window's redraws do not close it while it is open.
private struct RecorderSettings: View, Equatable {
    let guide: PositionGuide
    let guidesOn: Bool
    let u: CGFloat

    nonisolated static func == (a: RecorderSettings, b: RecorderSettings) -> Bool {
        a.guide === b.guide && a.guidesOn == b.guidesOn && a.u == b.u
    }

    var body: some View {
        Menu {
            // The grid, the target and the position tips.
            Toggle("Framing guides", isOn: Binding(
                get: { guidesOn },
                set: { on in if on != guide.enabled { guide.toggle() } }))
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 11 * u, weight: .semibold))
                .foregroundStyle(Brand.grey)
                .frame(width: 34 * u, height: 32 * u)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Settings (⌘G shows or hides the guides)")
        .accessibilityLabel("Settings")
    }
}

/// A row of the deck: its name in a ruled margin, then whatever it holds.
struct DeckRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content
    @Environment(\.unit) private var u

    var body: some View {
        HStack(spacing: 0) {
            Caption(text: label, size: 9.5 * u)
                .frame(width: 64 * u, alignment: .leading)
                .padding(.leading, 12 * u)
            Rule(vertical: true)
            content.padding(.leading, 12 * u).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// A track drawn the way the design shows it: a line that swings with how loud each moment was.
private struct Waveform: View {
    let levels: [Double]

    var body: some View {
        Canvas { context, size in
            let slots = 120
            let step = size.width / CGFloat(slots)
            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height / 2))
            let recent = levels.suffix(slots)
            for (i, db) in recent.enumerated() {
                let loud = max(0, min(1, (db - MicLevel.floorDB) / -MicLevel.floorDB))
                let swing = CGFloat(loud * loud) * size.height / 2 * (i % 2 == 0 ? -1 : 1)
                path.addLine(to: CGPoint(x: CGFloat(slots - recent.count + i) * step, y: size.height / 2 + swing))
            }
            path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            context.stroke(path, with: .color(Brand.bone), lineWidth: 1)
        }
    }
}

/// Keeps the window in the shape that fits the picture edge to edge, whatever its size. When pinned
/// it stays above other windows and comes along to other desktops, so the stop button stays in
/// reach when recording moves to an app elsewhere.
private struct WindowShape: NSViewRepresentable {
    let floating: Bool
    let hidden: Bool
    let closed: () -> Void

    final class Coordinator {
        var shaped = false
        var closing: NSObjectProtocol?
        var hidden = false
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let level: NSWindow.Level = floating ? .floating : .normal
        let behaviour: NSWindow.CollectionBehavior = floating ? [.canJoinAllSpaces, .fullScreenAuxiliary]
            : [.fullScreenNone]
        let coordinator = context.coordinator
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            // In edit mode the recorder is out of sight, not closed: closing it quits.
            if hidden != coordinator.hidden {
                coordinator.hidden = hidden
                if hidden { window.orderOut(nil) } else { window.makeKeyAndOrderFront(nil); NSApp.activate() }
            }
            window.level = level
            window.collectionBehavior = behaviour
            // Zooming or full screen would leave bare strips beside the picture.
            window.standardWindowButton(.zoomButton)?.isEnabled = false
            window.contentAspectRatio = MainView.design
            // Set on the window: a minimum on the view would have the title bar's height added to it.
            window.contentMinSize = NSSize(width: MainView.narrowest,
                                           height: (MainView.narrowest * MainView.design.height / MainView.design.width).rounded())
            if coordinator.closing == nil {
                // Closing this window quits Clapless, even with the teleprompter still up.
                coordinator.closing = NotificationCenter.default.addObserver(
                    forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
                    MainActor.assumeIsolated {
                        closed()
                        // From the run loop, not from inside this queue's block: while a take is being
                        // saved the quit waits, and saving needs the main queue to be free.
                        NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
                    }
                }
            }
            guard !coordinator.shaped else { return }
            coordinator.shaped = true
            Self.shape(window)
        }
    }

    /// Fit a remembered window to the shape, keeping its top right corner where it was.
    private static func shape(_ window: NSWindow) {
        let design = MainView.design
        let room = (window.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        // The first time this layout is seen it opens at its usual size, not the old narrow one.
        let seen = UserDefaults.standard.bool(forKey: "window.schematic")
        UserDefaults.standard.set(true, forKey: "window.schematic")
        let wanted = seen ? window.frame.width : design.width
        let tallest = (room.height - 16) * design.width / design.height
        let width = max(MainView.narrowest, min(wanted, tallest)).rounded()
        let height = (width * design.height / design.width).rounded()
        var frame = NSRect(x: window.frame.maxX - width, y: window.frame.maxY - height, width: width, height: height)
        frame.origin.x = min(max(frame.origin.x, room.minX), max(room.minX, room.maxX - width))
        frame.origin.y = max(room.minY, min(frame.origin.y, room.maxY - height))
        window.setFrame(frame, display: true)
    }
}

/// A button that gives a little when pressed.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct UnitKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    /// One point of the layout at its usual size.
    var unit: CGFloat {
        get { self[UnitKey.self] }
        set { self[UnitKey.self] = newValue }
    }
}
