import AppKit

/// The scrolling words. It plays at a set number of words a minute, and can be scrolled by hand at
/// any time; playing carries on from wherever it was left.
@MainActor
final class PrompterText: NSView {
    /// How far down the view the line being read sits, as a share of its height.
    private static let readingLine = 0.2
    private static let margin: CGFloat = 20

    var onEnd: (() -> Void)?
    var wordsPerMinute = PrompterPace.usualSpeed

    private let scroll = NSScrollView()
    private let page = Page()
    private let text: NSTextView = {
        let view = Words(usingTextLayoutManager: false)
        view.isEditable = false
        view.isSelectable = false
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        return view
    }()
    private let marker = Marker()

    private var paragraphs: [String] = []
    private var words = 0
    private var size = PrompterPace.usualSize
    private var centred = true
    private var textHeight: CGFloat = 0
    private var lineHeight: CGFloat = 0
    private var laidOut = CGSize.zero

    private var link: CADisplayLink?
    private var last: CFTimeInterval?
    private var position = 0.0       // kept in fractions of a point; the view moves in whole pixels
    private var applied = 0.0        // where the view really went, to notice scrolling by hand
    private var byHand = false

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.verticalScrollElasticity = .none
        scroll.automaticallyAdjustsContentInsets = false
        page.addSubview(text)
        scroll.documentView = page
        addSubview(scroll)
        addSubview(marker)
        for (name, value) in [(NSScrollView.willStartLiveScrollNotification, true),
                              (NSScrollView.didEndLiveScrollNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: scroll, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.byHand = value }
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: - What is shown

    /// `place` is where to start from, as a share of the way through; nil keeps the line being read.
    func show(_ paragraphs: [String], words: Int, size: Double, centred: Bool, from place: Double? = nil) {
        let anchor = place == nil ? anchor() : nil
        self.paragraphs = paragraphs
        self.words = words
        self.size = size
        self.centred = centred
        set()
        lay()
        if let place { move(to: place * end) } else { restore(anchor) }
    }

    /// How far through the text the reading line is, from 0 to 1.
    var progress: Double { end > 0 ? min(1, current / end) : 0 }
    var atEnd: Bool { end > 0 && current >= end - 1 }

    func toTop() { move(to: 0) }

    private func set() {
        let style = NSMutableParagraphStyle()
        style.alignment = centred ? .center : .natural
        style.lineHeightMultiple = 1.1
        style.paragraphSpacing = size * 0.7
        let font = Brand.coreFont(size, 500).map { $0 as NSFont } ?? .systemFont(ofSize: size, weight: .medium)
        // A break inside a paragraph is a line separator, so it gets no paragraph space.
        let whole = paragraphs.map { $0.replacingOccurrences(of: "\n", with: "\u{2028}") }.joined(separator: "\n")
        text.textStorage?.setAttributedString(NSAttributedString(string: whole, attributes: [
            .font: font, .foregroundColor: NSColor(Brand.bone), .paragraphStyle: style,
        ]))
    }

    override func layout() {
        super.layout()
        guard bounds.size != laidOut else { return }
        let anchor = anchor()
        lay()
        restore(anchor)
    }

    private func lay() {
        laidOut = bounds.size
        scroll.frame = bounds
        let width = max(40, bounds.width - 2 * Self.margin)
        guard let manager = text.layoutManager, let container = text.textContainer else { return }
        text.frame = NSRect(x: Self.margin, y: 0, width: width, height: 10)
        container.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        textHeight = paragraphs.isEmpty ? 0 : ceil(manager.usedRect(for: container).height)
        lineHeight = manager.numberOfGlyphs > 0
            ? manager.lineFragmentRect(forGlyphAt: manager.numberOfGlyphs - 1, effectiveRange: nil).height : 0
        let above = (bounds.height * Self.readingLine).rounded()
        // Room beneath, so that the last line can come up to the reading line.
        let below = max(0, bounds.height - above - lineHeight)
        text.frame = NSRect(x: Self.margin, y: above, width: width, height: textHeight)
        page.frame = NSRect(x: 0, y: 0, width: bounds.width, height: above + textHeight + below)
        marker.frame = NSRect(x: 0, y: above, width: 9, height: max(12, size * 1.1))
        marker.isHidden = paragraphs.isEmpty
    }

    // MARK: - Where it is

    private var end: Double { max(0, textHeight - lineHeight) }
    private var current: Double { Double(scroll.contentView.bounds.origin.y) }

    /// The character on the reading line, and how far through its line we are.
    private func anchor() -> (character: Int, into: Double)? {
        guard current > 0.5, let manager = text.layoutManager, let container = text.textContainer,
              manager.numberOfGlyphs > 0 else { return nil }
        let glyph = manager.glyphIndex(for: NSPoint(x: container.containerSize.width / 2, y: current), in: container)
        let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        return (manager.characterIndexForGlyph(at: glyph), line.height > 0 ? (current - line.minY) / line.height : 0)
    }

    private func restore(_ anchor: (character: Int, into: Double)?) {
        guard let anchor, let manager = text.layoutManager, manager.numberOfGlyphs > 0 else { return move(to: 0) }
        let character = min(anchor.character, max(0, (text.textStorage?.length ?? 1) - 1))
        let glyph = min(manager.glyphIndexForCharacter(at: character), manager.numberOfGlyphs - 1)
        let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        move(to: line.minY + anchor.into * line.height)
    }

    private func move(to target: Double) {
        position = min(max(0, target), end)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: position))
        scroll.reflectScrolledClipView(scroll.contentView)
        applied = current
    }

    // MARK: - Playing

    func play() {
        guard link == nil else { return }
        position = current
        applied = position
        last = nil
        byHand = false
        let new = displayLink(target: self, selector: #selector(step))
        // Smooth enough for reading, and half the work of a 120 Hz screen.
        new.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        new.add(to: .main, forMode: .common)
        link = new
    }

    func pause() {
        link?.invalidate()
        link = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        // A stall must not throw the text forward.
        let seconds = min(0.1, last.map { link.timestamp - $0 } ?? 0)
        last = link.timestamp
        guard !byHand else { return }
        if abs(current - applied) > 0.75 { position = current }
        let speed = PrompterPace.pointsPerSecond(textHeight: textHeight, words: words, wordsPerMinute: wordsPerMinute)
        let next = PrompterPace.advance(position, seconds: seconds, pointsPerSecond: speed, end: end)
        position = next.position
        // Redraw only when the words would move by at least a pixel.
        let pixels = Double(window?.backingScaleFactor ?? 2)
        if next.finished || (position * pixels).rounded() != (applied * pixels).rounded() { move(to: position) }
        if next.finished {
            pause()
            onEnd?()
        }
    }

    // MARK: - Parts

    /// The background of the words: dragging it moves the window, without it having to be in front.
    private final class Page: NSView {
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }

    private final class Words: NSTextView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    /// A small red point at the line being read.
    private final class Marker: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func draw(_ dirtyRect: NSRect) {
            let path = NSBezierPath()
            path.move(to: NSPoint(x: 0, y: bounds.midY - 7))
            path.line(to: NSPoint(x: bounds.width, y: bounds.midY))
            path.line(to: NSPoint(x: 0, y: bounds.midY + 7))
            path.close()
            NSColor(Brand.red).setFill()
            path.fill()
        }
    }
}
