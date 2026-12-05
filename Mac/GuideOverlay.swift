import SwiftUI

/// The grid and where the face should be, drawn over the live picture. It exists only on this
/// screen: the iPhone's files never see it, and Clapless leaves its own windows out of recordings.
struct GuideOverlay: View {
    let target: ShotPosition
    let level: Tilt?        // set while the phone is leaning, to show which way

    var body: some View {
        GeometryReader { area in
            let width = area.size.width, height = area.size.height
            ZStack {
                Path { path in
                    for third in [1.0 / 3, 2.0 / 3] {
                        path.move(to: CGPoint(x: width * third, y: 0))
                        path.addLine(to: CGPoint(x: width * third, y: height))
                        path.move(to: CGPoint(x: 0, y: height * third))
                        path.addLine(to: CGPoint(x: width, y: height * third))
                    }
                }
                .stroke(Brand.bone.opacity(0.28), lineWidth: 1)
                Path { path in
                    path.move(to: CGPoint(x: 0, y: height * target.eyeY))
                    path.addLine(to: CGPoint(x: width, y: height * target.eyeY))
                }
                .stroke(Brand.bone.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                head(in: area.size)
                    .stroke(Brand.bone.opacity(0.4), style: StrokeStyle(lineWidth: 1.25, lineJoin: .round))
                if let level { spirit(level, in: area.size) }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The viewfinder's own head, resized and moved so its eyes sit where the target wants them.
    private func head(in size: CGSize) -> Path {
        // On its 100 wide drawing the head is 34 wide, with the eyes at (50, 61).
        let unit = size.width / 100
        let scale = target.faceWidth / 0.34
        let move = CGAffineTransform(translationX: size.width * target.eyeX, y: size.height * target.eyeY)
            .scaledBy(x: scale, y: scale)
            .translatedBy(x: -50 * unit, y: -61 * unit)
        return Bust(head: true).path(in: CGRect(origin: .zero, size: size)).applying(move)
    }

    /// A line that leans with the phone, between two short marks showing where it should lie.
    private func spirit(_ tilt: Tilt, in size: CGSize) -> some View {
        let reach = size.width / 4
        return ZStack {
            Path { path in
                for side in [-1.0, 1.0] {
                    path.move(to: CGPoint(x: size.width / 2 + side * reach, y: size.height / 2))
                    path.addLine(to: CGPoint(x: size.width / 2 + side * (reach + size.width / 12), y: size.height / 2))
                }
            }
            .stroke(Brand.bone.opacity(0.9), lineWidth: 1.5)
            .rotationEffect(.degrees(target.roll))
            Rectangle().fill(Brand.amber)
                .frame(width: reach * 2, height: 1.5)
                .rotationEffect(.degrees(tilt.roll))
                .position(x: size.width / 2, y: size.height / 2)
        }
    }
}
