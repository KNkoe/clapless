import AVFoundation
import AVKit
import SwiftUI

/// Plays the video in the editor and says where it is.
@MainActor
final class PlayerModel: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var path: String?
    @Published private(set) var duration: Double = 0
    @Published private(set) var time: Double = 0
    @Published private(set) var playing = false
    @Published private(set) var size = CGSize(width: 9, height: 16)
    private var observer: Any?
    private var ending: NSObjectProtocol?

    init() {
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.time = time.seconds.isFinite ? time.seconds : 0
                self.playing = self.player.rate != 0
            }
        }
    }

    func load(_ path: String?) {
        guard path != self.path else { return }
        self.path = path
        player.pause()
        playing = false
        time = 0
        duration = 0
        guard let path else { player.replaceCurrentItem(with: nil); return }
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        let item = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: item)
        if let ending { NotificationCenter.default.removeObserver(ending) }
        ending = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item,
                                                        queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.playing = false }
        }
        Task {
            let seconds = (try? await asset.load(.duration).seconds) ?? 0
            var shape = CGSize(width: 9, height: 16)
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let natural = try? await track.load(.naturalSize),
               let transform = try? await track.load(.preferredTransform) {
                let turned = natural.applying(transform)
                shape = CGSize(width: abs(turned.width), height: abs(turned.height))
            }
            guard self.path == path else { return }
            duration = seconds.isFinite ? seconds : 0
            size = shape
        }
    }

    func play() {
        if duration > 0, time >= duration - 0.05 { seek(0) }
        player.play()
        playing = true
    }

    func pause() {
        player.pause()
        playing = false
    }

    func seek(_ seconds: Double) {
        let target = max(0, min(seconds, duration > 0 ? duration : seconds))
        time = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }
}

/// The picture, with no controls of its own.
struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
}

/// Frames of the video along a ruled strip. Click for a moment, drag for a stretch; comments are marked on it.
struct EditorTimeline: View {
    @ObservedObject var player: PlayerModel
    let comments: [EditSession.Comment]
    @Binding var selection: ClosedRange<Double>?
    @Binding var point: Double?
    @State private var frames: [NSImage] = []
    @State private var dragFrom: Double?

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let stripHeight = geometry.size.height - 22
            VStack(spacing: 0) {
                ruler(width).frame(height: 22)
                ZStack(alignment: .topLeading) {
                    strip(width: width, height: stripHeight)
                    marks(width: width, height: stripHeight)
                }
                .frame(height: stripHeight)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let start = seconds(drag.startLocation.x, width)
                        let now = seconds(drag.location.x, width)
                        if abs(drag.translation.width) < 4 {
                            dragFrom = start
                            return
                        }
                        selection = min(start, now)...max(start, now)
                        point = nil
                        player.seek(now)
                    }
                    .onEnded { drag in
                        if abs(drag.translation.width) < 4 {
                            let at = seconds(drag.location.x, width)
                            selection = nil
                            point = at
                            player.seek(at)
                        } else if let selection {
                            player.seek(selection.lowerBound)
                        }
                        dragFrom = nil
                    })
            }
            .task(id: "\(player.path ?? "")|\(Int(width / 40))|\(player.duration)") {
                await makeFrames(width: width, height: stripHeight)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Timeline")
        .accessibilityValue("\(EditClock.words(player.time)) of \(EditClock.words(player.duration))")
        .accessibilityAdjustableAction { direction in
            player.seek(player.time + (direction == .increment ? 1 : -1))
        }
    }

    private func seconds(_ x: CGFloat, _ width: CGFloat) -> Double {
        guard width > 0, player.duration > 0 else { return 0 }
        return Double(max(0, min(x, width)) / width) * player.duration
    }

    private func x(_ seconds: Double, _ width: CGFloat) -> CGFloat {
        player.duration > 0 ? CGFloat(seconds / player.duration) * width : 0
    }

    private func ruler(_ width: CGFloat) -> some View {
        let step = tickStep(width)
        return Canvas { context, size in
            guard player.duration > 0 else { return }
            var t = 0.0
            while t <= player.duration {
                let px = x(t, size.width)
                context.fill(Path(CGRect(x: px, y: size.height - 6, width: 1, height: 6)), with: .color(Brand.rule))
                let label = Text(EditClock.words(t).replacingOccurrences(of: ".0", with: ""))
                    .font(Brand.digits(9, 500)).foregroundColor(Brand.grey)
                context.draw(label, at: CGPoint(x: px + 3, y: 8), anchor: .leading)
                t += step
            }
        }
    }

    private func tickStep(_ width: CGFloat) -> Double {
        guard player.duration > 0, width > 0 else { return 10 }
        let target = player.duration / Double(max(1, width / 90))
        return [1, 2, 5, 10, 15, 30, 60, 120, 300, 600].first { $0 >= target } ?? 600
    }

    private func strip(width: CGFloat, height: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(frames.enumerated()), id: \.offset) { _, frame in
                Image(nsImage: frame).resizable().scaledToFill()
                    .frame(width: width / CGFloat(max(frames.count, 1)), height: height)
                    .clipped()
            }
        }
        .frame(width: width, height: height, alignment: .leading)
        .background(Brand.bone.opacity(0.04))
        .overlay(Rectangle().strokeBorder(Brand.rule, lineWidth: 1))
        .opacity(0.85)
    }

    private func marks(width: CGFloat, height: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            // Comments: a bar over a stretch, a short post at a moment.
            ForEach(comments) { comment in
                let left = x(comment.start, width)
                let right = comment.end.map { x($0, width) } ?? left + 2
                Rectangle()
                    .fill(Brand.amber.opacity(comment.sentIn == nil ? 1 : 0.4))
                    .frame(width: max(2, right - left), height: 4)
                    .offset(x: left, y: 0)
            }
            if let selection {
                let left = x(selection.lowerBound, width)
                Rectangle()
                    .fill(Brand.bone.opacity(0.16))
                    .overlay(Rectangle().strokeBorder(Brand.bone, lineWidth: 1))
                    .frame(width: max(1, x(selection.upperBound, width) - left), height: height)
                    .offset(x: left)
            }
            if let point {
                Rectangle().fill(Brand.bone).frame(width: 1, height: height).offset(x: x(point, width))
            }
            Rectangle().fill(Brand.red).frame(width: 2, height: height + 6)
                .offset(x: x(player.time, width) - 1, y: -3)
        }
        .allowsHitTesting(false)
    }

    private func makeFrames(width: CGFloat, height: CGFloat) async {
        guard let path = player.path, player.duration > 0, height > 0 else { frames = []; return }
        let frameWidth = max(24, height * player.size.width / max(player.size.height, 1))
        let count = max(1, Int((width / frameWidth).rounded(.up)))
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: frameWidth * 2, height: height * 2)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
        let duration = player.duration
        var made: [NSImage] = []
        for index in 0..<count {
            if Task.isCancelled { return }
            let at = CMTime(seconds: duration * (Double(index) + 0.5) / Double(count), preferredTimescale: 600)
            if let image = try? await generator.image(at: at).image {
                made.append(NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)))
            } else if let last = made.last {
                made.append(last)
            }
            // Show them as they come.
            if index % 6 == 5 || index == count - 1 { frames = made }
        }
    }
}
