import SwiftUI

/// Under the picture while the guide is up: save this shot, and choose whose position to aim for.
struct GuideControls: View {
    @ObservedObject var guide: PositionGuide
    @Environment(\.unit) private var u

    var body: some View {
        VStack(alignment: .trailing, spacing: 6 * u) {
            HStack(spacing: 8 * u) {
                if guide.custom != nil { targets }
                save
            }
            if let note = guide.note { line(note, colour: Brand.bone) }
            if !guide.phoneSendsTilt { line("Update Clapless on the iPhone to add tilt tips", colour: Brand.grey) }
        }
        .buttonStyle(PressStyle())
    }

    private var save: some View {
        Button { guide.savePosition() } label: {
            Caption(text: guide.saving ? "Saving…" : "Save position", size: 10.5 * u, colour: Brand.bone)
                .padding(.horizontal, 9 * u)
                .frame(height: 26 * u)
                .contentShape(Rectangle())
        }
        .disabled(!guide.canSave)
        .opacity(guide.canSave || guide.saving ? 1 : 0.5)
        .background(Brand.ink.opacity(0.72))
        .overlay(Rectangle().strokeBorder(Brand.rule, lineWidth: 1))
        .help("Remember this shot as your position")
    }

    private var targets: some View {
        HStack(spacing: 0) {
            target("Default", custom: false, help: "Aim for the standard position")
            Rule(vertical: true)
            target("Mine", custom: true, help: "Aim for the position you saved")
        }
        .frame(height: 26 * u)
        .background(Brand.ink.opacity(0.72))
        .overlay(Rectangle().strokeBorder(Brand.rule, lineWidth: 1))
    }

    private func target(_ name: String, custom: Bool, help: String) -> some View {
        let chosen = guide.usingCustom == custom
        return Button { guide.use(custom: custom) } label: {
            Caption(text: name, size: 10.5 * u, colour: chosen ? Brand.ink : Brand.bone)
                .padding(.horizontal, 9 * u)
                .frame(maxHeight: .infinity)
                .background(chosen ? Brand.bone : .clear)
                .contentShape(Rectangle())
        }
        .help(help)
        .accessibilityLabel("\(name) position")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func line(_ text: String, colour: Color) -> some View {
        Text(text)
            .font(Brand.font(11 * u, 600))
            .foregroundStyle(colour)
            .padding(.horizontal, 9 * u)
            .padding(.vertical, 5 * u)
            .background(Brand.ink.opacity(0.84))
            .overlay(Rectangle().strokeBorder(Brand.rule, lineWidth: 1))
    }
}
