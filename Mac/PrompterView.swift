import AppKit
import SwiftUI

/// Holds the teleprompter's drawing. It takes the first click without Clapless being in front, and
/// notices the pointer even then.
final class PrompterHost: NSHostingView<PrompterView> {
    private final class Watcher: NSResponder {
        var changed: ((Bool) -> Void)?
        override func mouseEntered(with event: NSEvent) { changed?(true) }
        override func mouseExited(with event: NSEvent) { changed?(false) }
    }

    private let watcher = Watcher()

    @MainActor init(prompter: Prompter) {
        super.init(rootView: PrompterView(prompter: prompter))
        sizingOptions = []                       // the window sets the size, not the words
        watcher.changed = { [weak prompter] inside in MainActor.assumeIsolated { prompter?.pointerInside = inside } }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: watcher))
    }

    @MainActor required init(rootView: PrompterView) { super.init(rootView: rootView) }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// One window, one script, with either scrolling text or spoken cues.
struct PrompterView: View {
    @ObservedObject var prompter: Prompter
    @State private var settings = false
    @State private var draft = ""
    @State private var saveName = ""

    private var audio: AudioPrompter { prompter.audio }
    private var quiet: Bool { !audio.enabled && prompter.playing && !prompter.pointerInside && !settings }

    var body: some View {
        VStack(spacing: 0) {
            header.frame(height: 34).opacity(quiet ? 0.15 : 1)
            Rule()
            if prompter.editing {
                editor
            } else {
                ZStack {
                    if audio.enabled { cues }
                    else {
                        Words(view: prompter.text).opacity(prompter.script == nil ? 0 : 1)
                        if prompter.script == nil { empty }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .overlay(alignment: .bottom) { message }
                Rule()
                controls.frame(height: 40).opacity(quiet ? 0.15 : 1)
                if audio.enabled { audioStatus; Rule() }
            }
        }
        .foregroundStyle(Brand.bone)
        .background(Brand.ink)
        .ignoresSafeArea()
        .environment(\.controlActiveState, .key)
        .animation(.easeOut(duration: 0.2), value: quiet)
        .onChange(of: prompter.editing) { _, editing in
            if editing { draft = prompter.source }
        }
        .onChange(of: prompter.taking) { _, taking in
            if taking { settings = false }
        }
    }

    private var header: some View {
        HStack(spacing: 5) {
            Caption(text: prompter.editing ? "Edit script" : prompter.name ?? "Teleprompter", size: 9.5)
                .truncationMode(.middle).padding(.leading, 30)
            Spacer(minLength: 4)
            if prompter.editing {
                Button("Cancel") { prompter.cancelEditing() }.buttonStyle(.plain).font(Brand.font(11))
                Button("Done") { prompter.finishEditing(draft) }.buttonStyle(.borderedProminent)
                    .tint(Brand.bone).foregroundStyle(Brand.ink).controlSize(.small)
            } else {
                if prompter.script?.cueCard != nil {
                    Menu(prompter.showingCueCard ? "Cue card" : "Script") {
                        Button("Full script") { prompter.choose(cueCard: false) }
                        Button("Cue card") { prompter.choose(cueCard: true) }
                    }.menuStyle(.borderlessButton).fixedSize()
                }
                if !prompter.taking {
                    tool("square.and.pencil", "Edit script") { draft = prompter.source; prompter.beginEditing() }
                    Menu {
                        Button("Open file…") { prompter.chooseFile() }
                        Button("Paste script") { prompter.paste() }
                        if !prompter.savedScripts.isEmpty {
                            Section("Saved scripts") {
                                ForEach(prompter.savedScripts.keys.sorted(), id: \.self) { name in
                                    Button(name) { prompter.loadSaved(name) }
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "folder").font(.system(size: 12, weight: .semibold))
                    }.menuStyle(.borderlessButton).fixedSize().help("Open, paste or load a saved script")
                }
                Button { settings.toggle() } label: {
                    Image(systemName: "gearshape").font(.system(size: 13, weight: .semibold))
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle()).help("Teleprompter settings")
                .accessibilityLabel("Teleprompter settings")
                .popover(isPresented: $settings, arrowEdge: .bottom) { preferences }
            }
        }
        .padding(.trailing, 8)
    }

    private var editor: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                if draft.isEmpty {
                    Text("Paste or type your script…")
                        .font(Brand.font(15)).foregroundStyle(Brand.grey)
                        .padding(13).allowsHitTesting(false)
                }
                TextEditor(text: $draft)
                    .font(Brand.font(max(14, min(prompter.size, 24))))
                    .scrollContentBackground(.hidden).padding(8)
            }
            Rule()
            HStack(spacing: 8) {
                TextField("Script name", text: $saveName).textFieldStyle(.plain)
                    .font(Brand.font(12))
                Button("Save to library") { prompter.saveScript(named: saveName, source: draft) }
                    .disabled(saveName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.isEmpty)
                Button("Split into cues") { draft = AudioPromptScript.split(draft).joined(separator: "\n") }
                    .help("Convert plain text into short spoken cues")
            }.padding(8).font(Brand.font(11))
        }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Text("No script yet").font(Brand.font(16, 700))
            Button("Write or paste a script") { draft = prompter.source; prompter.beginEditing() }
                .buttonStyle(.plain).foregroundStyle(Brand.grey).font(Brand.font(12))
                .disabled(prompter.taking)
        }
    }

    private var cues: some View {
        Group {
            if audio.lines.isEmpty { empty }
            else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(audio.current ?? "").font(Brand.font(prompter.size, 700))
                            .fixedSize(horizontal: false, vertical: true)
                        if let next = audio.nextLine {
                            Text(next).font(Brand.font(max(12, prompter.size * 0.65)))
                                .foregroundStyle(Brand.grey)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }.defaultScrollAnchor(.top).id(audio.index)
            }
        }
    }

    @ViewBuilder private var message: some View {
        if let note = prompter.hint ?? prompter.note {
            Text(note).font(Brand.font(11.5, 600))
                .padding(7).background(Brand.ink.opacity(0.94))
                .foregroundStyle(Brand.amber).padding(6).allowsHitTesting(false)
        }
    }

    private var controls: some View {
        HStack(spacing: 4) {
            if audio.enabled {
                tool("backward.end.fill", "Previous cue", action: audio.previous)
                tool("arrow.counterclockwise", "Repeat cue", action: audio.repeatLine)
            } else {
                tool("backward.end.fill", "Back to top", action: prompter.top)
            }
            Button { prompter.playPause() } label: {
                Image(systemName: prompter.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Brand.ink)
                    .frame(width: 48, height: 29).background(Brand.bone)
            }
            .buttonStyle(PressStyle())
            .disabled(prompter.script == nil || (audio.enabled && (audio.route == nil || audio.transitioning || audio.lines.isEmpty)))
            .help(prompter.isPlaying ? "Pause" : "Play")
            .accessibilityLabel(prompter.isPlaying ? "Pause" : "Play")
            if audio.enabled {
                tool("forward.end.fill", "Next cue", action: audio.next)
            } else {
                tool("minus", "Slower") { prompter.change(speed: -1) }
                Text("\(prompter.speed)").font(Brand.digits(13)).foregroundStyle(Brand.grey).help("Words per minute")
                tool("plus", "Faster") { prompter.change(speed: 1) }
            }
            Spacer(minLength: 0)
            tool("textformat.size.smaller", "Smaller text") { prompter.change(size: -1) }
            tool("textformat.size.larger", "Larger text") { prompter.change(size: 1) }
        }.padding(.horizontal, 8)
    }

    private var audioStatus: some View {
        HStack(spacing: 6) {
            Image(systemName: audio.route == nil ? "exclamationmark.triangle" : "headphones")
                .foregroundStyle(audio.route == nil ? Brand.amber : Brand.green)
            Text(audio.note ?? audio.route?.name ?? "Connect headphones in Mac Sound settings")
                .foregroundStyle(audio.note != nil || audio.route == nil ? Brand.amber : Brand.grey)
                .lineLimit(1)
            Spacer(minLength: 0)
            Caption(text: audio.state.rawValue, size: 9, colour: audio.state == .waiting ? Brand.green : Brand.grey)
            Text(audio.lines.isEmpty ? "0/0" : "\(audio.index + 1)/\(audio.lines.count)")
                .font(Brand.digits(10)).foregroundStyle(Brand.grey)
        }.font(Brand.font(11)).padding(.horizontal, 10).frame(height: 26)
    }

    private var preferences: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Audio", isOn: Binding(get: { audio.enabled }, set: { prompter.setAudio($0) }))
                .toggleStyle(.switch)
            if audio.enabled {
                Caption(text: "Headphone playback")
                Picker("Mode", selection: Binding(get: { audio.mode }, set: { audio.mode = $0 })) {
                    ForEach(AudioPrompter.Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                Picker("Voice", selection: Binding(get: { audio.voice }, set: { audio.voice = $0 })) {
                    Text("System default").tag("")
                    ForEach(audio.voices, id: \.identifier) { voice in
                        Text("\(voice.name) · \(voice.language)").tag(voice.identifier)
                    }
                    if !audio.voice.isEmpty && !audio.voices.contains(where: { $0.identifier == audio.voice }) {
                        Text("Unavailable voice").tag(audio.voice)
                    }
                }
                HStack {
                    Text("Speed")
                    Slider(value: Binding(get: { audio.speed }, set: { audio.speed = $0 }), in: 0.65...1.35, step: 0.05)
                    Text(String(format: "%.2f×", audio.speed)).font(Brand.digits(11))
                }
                if audio.mode == .auto {
                    HStack {
                        Text("Pause")
                        Slider(value: Binding(get: { audio.gap }, set: { audio.gap = $0 }), in: 0.5...2.5, step: 0.1)
                        Text(String(format: "%.1f×", audio.gap)).font(Brand.digits(11))
                    }
                }
                Toggle("Start with recording", isOn: Binding(get: { audio.autoStart }, set: { audio.autoStart = $0 }))
                    .disabled(prompter.taking)
            } else {
                HStack {
                    Text("Scroll speed")
                    Spacer()
                    Text("\(prompter.speed) words/min").font(Brand.digits(11))
                }
                Slider(value: Binding(get: { Double(prompter.speed) }, set: { prompter.setScrollSpeed(Int($0)) }),
                       in: 60...300, step: 10)
            }
        }.font(Brand.font(12)).padding(16).frame(width: 290)
    }

    private func tool(_ name: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 13, weight: .semibold))
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }.buttonStyle(PressStyle()).help(help).accessibilityLabel(help)
    }

    private struct Words: NSViewRepresentable {
        let view: PrompterText
        func makeNSView(context: Context) -> PrompterText { view }
        func updateNSView(_ view: PrompterText, context: Context) {}
    }
}
