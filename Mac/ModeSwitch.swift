import SwiftUI

/// Record or Edit, at the top middle of both windows. Only one of them is ever on screen.
struct ModeSwitch: View {
    @ObservedObject var model: MacModel
    var scale: CGFloat = 1

    var body: some View {
        HStack(spacing: 0) {
            segment("Record", on: model.mode == .record, enabled: true,
                    help: model.mode == .edit ? "Record more for this video, or a new one (⌘1)" : "Recording") {
                model.showRecorder(extendingEditor: true)
            }
            .keyboardShortcut("1", modifiers: .command)
            Rectangle().fill(Brand.rule).frame(width: 1)
            segment("Edit", on: model.mode == .edit, enabled: editable,
                    help: model.phase != .idle ? "Stop the take first" : model.takes.isEmpty ? "Record a take first" : "Edit a take (⌘2)") {
                model.showEditor()
            }
            .keyboardShortcut("2", modifiers: .command)
        }
        .frame(height: 22 * scale)
        .overlay(Rectangle().strokeBorder(Brand.rule, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Mode")
    }

    private var editable: Bool { model.phase == .idle && !model.takes.isEmpty }

    private func segment(_ title: String, on: Bool, enabled: Bool, help: String,
                         action: @escaping () -> Void) -> some View {
        Button {
            if !on { action() }
        } label: {
            Caption(text: title, size: 9.5 * scale, colour: on ? Brand.ink : Brand.bone)
                .padding(.horizontal, 12 * scale)
                .frame(maxHeight: .infinity)
                .background(Rectangle().fill(on ? Brand.bone : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .help(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A turning arc: the agent is working.
struct Spinner: View {
    var size: CGFloat = 14
    var colour = Brand.bone

    var body: some View {
        TimelineView(.animation) { context in
            let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.9) / 0.9
            ZStack {
                Circle().stroke(colour.opacity(0.18), lineWidth: max(1.5, size / 9))
                Circle().trim(from: 0, to: 0.3)
                    .stroke(colour, style: StrokeStyle(lineWidth: max(1.5, size / 9), lineCap: .square))
                    .rotationEffect(.degrees(turn * 360))
            }
            .frame(width: size, height: size)
        }
        .accessibilityLabel("Working")
    }
}

/// The editor's window: whichever take is being edited. Closing it goes back to the recorder.
struct EditorRoot: View {
    @ObservedObject var mac: MacModel
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        Group {
            if let take = mac.editingTake {
                EditorView(take: take, mac: mac).id(take)
            } else {
                Brand.ink
            }
        }
        .onAppear {
            // Restored at launch while recording: not wanted.
            if mac.mode != .edit { dismissWindow(id: "editor") }
        }
        .onChange(of: mac.mode) { _, mode in
            if mode == .record { dismissWindow(id: "editor") }
        }
        .onDisappear {
            if mac.mode == .edit { mac.showRecorder(extendingEditor: false) }
        }
    }
}
