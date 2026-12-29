import AppKit

/// The menu bar icon: the alo lettering itself, whose strokes change with what alo is doing.
///
/// - Ready: the lettering as it is drawn in `brand/svg`.
/// - Dictating: the l opens into the bars of a sound wave.
/// - Recording a meeting: the o fills in, as a record button.
/// - Transcribing: the a and the o become beads and the l a low loop, with a pulse running through them.
/// - Needs attention: the l straightens into an exclamation mark, a!o.
/// - Ambient: sound arrives at the tip of the tail.
/// - Off: the lettering dimmed, like any inactive menu bar item.
///
/// Always a template, so macOS tints it for light, dark and highlighted menu bars.
enum MenuBarIcon {
    enum State: CaseIterable {
        case idle, recording, recordingMeeting, transcribing, attention, ambient, off
    }

    /// Dot & Ring badge over the tail for Nearby Ambient presence:
    /// - `.listening`: filled dot when someone nearby has Always-On Ambient active and you aren't muted.
    /// - `.muted`: hollow ring when you're muted from all nearby Ambient listeners.
    enum NearbyAmbientBadge: Equatable {
        case none, listening, muted
    }

    /// The same for every state, so nothing beside it in the menu bar moves when the state changes.
    static let size = NSSize(width: 26, height: 18)

    /// `phase` is how far along its cycle a moving state is, from 0 to 1. At 0 every state is a complete still image.
    static func image(
        for state: State, nearbyAmbient: NearbyAmbientBadge = .none, hasUnread: Bool = false, phase: CGFloat = 0
    ) -> NSImage {
        let image = NSImage(size: size, flipped: false) { _ in
            if let context = NSGraphicsContext.current?.cgContext {
                draw(state, nearbyAmbient: nearbyAmbient, hasUnread: hasUnread, phase: phase, in: context)
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = accessibilityDescription(
            for: state, nearbyAmbient: nearbyAmbient, hasUnread: hasUnread)
        return image
    }

    static func accessibilityDescription(
        for state: State, nearbyAmbient: NearbyAmbientBadge = .none, hasUnread: Bool = false
    ) -> String {
        var parts: [String] = []
        switch state {
        case .idle: break
        case .recording: parts.append("Dictating")
        case .recordingMeeting: parts.append("Recording a meeting")
        case .transcribing: parts.append("Transcribing")
        case .attention: parts.append("Needs attention")
        case .ambient: parts.append("Listening in Ambient")
        case .off: parts.append("Off")
        }
        switch nearbyAmbient {
        case .none: break
        case .listening: parts.append("Someone nearby is listening in Ambient")
        case .muted: parts.append("Muted from nearby Ambient")
        }
        // Something new in Chats, and never from whom or how much.
        if hasUnread { parts.append("Unread chats") }
        return parts.isEmpty ? "alo" : "alo — " + parts.joined(separator: ", ")
    }

    // MARK: - Drawing

    /// The strokes of `brand/svg/lettering.svg` and `accent.svg`, as written there (1024 × 1024, y down).
    enum Lettering {
        static let aBowl = "M 346.0,598.7 C 338.8,623.6 309.4,655.2 274.2,663.0 C 231.5,672.3 186.9,646.0 186.1,594.5 C 185.4,542.9 229.9,504.1 280.2,504.7 C 345.3,505.5 354.5,569.4 346.0,598.7 Z"
        /// The a's stem and the l are one stroke. The stem stays when the l turns into something else.
        static let aStem = "M 360.9,505.6 C 361.4,512.4 351.3,534.8 351.3,583.5 C 351.3,633.6 368.2,642.7 380.4,644.7"
        static let lLoop = "C 414.5,650.3 458.9,607.4 472.0,567.7 C 483.0,534.2 531.8,483.3 555.2,392.2 C 567.5,344.3 550.2,306.6 517.7,311.4 C 465.2,319.1 439.1,423.3 461.1,517.1 C 472.1,564.2 471.6,614.1 514.3,641.0 C 564.0,672.4 570.5,616.5 572.2,584.5"
        static let oBowl = "M 743.6,579.8 C 744.9,620.5 707.6,663.9 654.5,664.7 C 602.2,665.5 570.1,624.9 572.2,584.5 C 574.4,543.4 611.4,505.5 660.9,504.7 C 714.0,503.9 742.5,545.2 743.6,579.8 Z"
        static let tail = "M 743.1,601.2 C 832.8,580.3 851.4,523.5 859.7,501.2"

        /// Reads the only commands the lettering uses: M, C and Z, with absolute coordinates.
        static func path(_ data: String) -> CGPath {
            let path = CGMutablePath()
            var points: [CGPoint] = []
            for token in data.split(separator: " ") {
                switch token {
                case "M", "C": points = []
                case "Z": path.closeSubpath()
                default:
                    let pair = token.split(separator: ",").compactMap { Double($0) }
                    points.append(CGPoint(x: pair[0], y: pair[1]))
                    if path.isEmpty {
                        path.move(to: points[0])
                    } else if points.count == 3 {
                        path.addCurve(to: points[2], control1: points[0], control2: points[1])
                    }
                }
            }
            return path
        }
    }

    private static let a = [Lettering.path(Lettering.aBowl), Lettering.path(Lettering.aStem)]
    private static let al = [Lettering.path(Lettering.aBowl), Lettering.path(Lettering.aStem + " " + Lettering.lLoop)]
    private static let loop = Lettering.path("M 380.4,644.7 " + Lettering.lLoop)
    private static let o = Lettering.path(Lettering.oBowl)
    private static let tail = Lettering.path(Lettering.tail)

    /// The lettering has 45. At this size it takes a little more to stay as dark as the icons beside it.
    private static let stroke: CGFloat = 49
    /// Points per unit of the lettering: its ink, 186 to 860 plus a stroke, fills the width.
    private static let scale: CGFloat = 0.0346
    /// The middle of the lettering's ink, which lands in the middle of the icon.
    private static let center = CGPoint(x: 523, y: 488)

    static func draw(
        _ state: State, nearbyAmbient: NearbyAmbientBadge = .none, hasUnread: Bool = false, phase: CGFloat = 0,
        in context: CGContext
    ) {
        context.saveGState()
        defer { context.restoreGState() }
        // One layer, so strokes that cross are not darker where they meet.
        if state == .off { context.setAlpha(0.4) }
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        defer { context.endTransparencyLayer() }

        // From here on in units of the lettering, y down.
        context.translateBy(x: size.width / 2, y: size.height / 2)
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -center.x, y: -center.y)
        context.setStrokeColor(.black)
        context.setFillColor(.black)
        context.setLineWidth(stroke)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        switch state {
        case .idle, .off, .ambient:
            strokePaths(al + [o, tail], in: context)
        case .recording:
            drawDictating(phase: phase, in: context)
        case .recordingMeeting:
            drawMeeting(phase: phase, in: context)
        case .transcribing:
            drawTranscribing(phase: phase, in: context)
        case .attention:
            strokePaths(a + [o, tail], in: context)
            // Two points wide and on whole pixels, halfway between the a and the o.
            let x = center.x - 2 / scale
            fillBar(x: x, from: 289, to: 572, in: context)
            fillDot(CGPoint(x: x, y: 650), radius: 38, in: context)
        }

        drawAmbient(isListening: state == .ambient, nearby: nearbyAmbient, in: context)
        if hasUnread { fillDot(CGPoint(x: 225, y: 350), radius: 48, in: context) }
    }

    /// a, three bars, o. The o moves over to where the tail was to make room for the wave.
    private static func drawDictating(phase: CGFloat, in context: CGContext) {
        strokePaths(a, in: context)
        context.saveGState()
        context.translateBy(x: 117, y: 0)
        strokePaths([o], in: context)
        context.restoreGState()
        let bars: [(rest: CGFloat, swing: CGFloat, offset: CGFloat)] = [(230, 70, 0.55), (330, 70, 0.25), (240, 80, 0.9)]
        for (index, bar) in bars.enumerated() {
            let height = bar.rest + bar.swing * sin(2 * .pi * (phase + bar.offset))
            // 3 points apart and on whole pixels, so the bars stay apart on a display that is not Retina.
            let x = center.x + CGFloat(index - 1) * 3 / scale
            fillBar(x: x, from: 488 - height / 2, to: 488 + height / 2, in: context)
        }
    }

    /// The o as a record button. Solid at rest, and a ring opens inside it and closes again while the meeting goes on.
    private static func drawMeeting(phase: CGFloat, in context: CGContext) {
        strokePaths(al, in: context)
        let middle = CGPoint(x: 658, y: 584.6)
        context.setBlendMode(.clear)
        fillDot(middle, radius: 134, in: context)
        context.setBlendMode(.normal)
        fillDot(middle, radius: 106, in: context)
        let gap = 30 * (1 - cos(2 * .pi * phase)) / 2
        if gap > 0.5 {
            context.setBlendMode(.clear)
            context.setLineWidth(gap)
            context.strokeEllipse(in: CGRect(x: middle.x - 68, y: middle.y - 68, width: 136, height: 136))
            context.setBlendMode(.normal)
            context.setLineWidth(stroke)
        }
        strokePaths([tail], in: context)
    }

    /// The a and the o draw together into beads and the l softens into a low loop between them.
    /// A pulse runs along the line: the a swells, the l rises, the o swells.
    private static func drawTranscribing(phase: CGFloat, in context: CGContext) {
        func pulse(_ index: Int) -> CGFloat { cos(2 * .pi * (phase - CGFloat(index - 1) / 3)) }
        let baseline: CGFloat = 645
        let height = 0.68 + 0.08 * pulse(1)
        // Flattened towards the baseline, so the line itself keeps its weight.
        var soften = CGAffineTransform(a: 1, b: 0, c: 0, d: height, tx: 0, ty: baseline * (1 - height))
        let first = CGPoint(x: 254, y: 592), last = CGPoint(x: 662, y: 592)
        let line = CGMutablePath()
        line.move(to: first)
        line.addQuadCurve(to: CGPoint(x: 380.4, y: 644.7), control: CGPoint(x: 300, y: 644))
        line.move(to: last)
        line.addCurve(to: tailTip, control1: CGPoint(x: 790, y: 600), control2: CGPoint(x: 843, y: 540))
        strokePaths([line, loop.copy(using: &soften) ?? loop], in: context)
        fillDot(first, radius: 76 + 14 * pulse(0), in: context)
        fillDot(last, radius: 76 + 14 * pulse(2), in: context)
    }

    private static let tailTip = CGPoint(x: 859.7, y: 501.2)

    /// Everything about Ambient sits over the tail, where no state draws anything else.
    private static func drawAmbient(isListening: Bool, nearby: NearbyAmbientBadge, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        if isListening {
            context.setLineWidth(40)
            // With somebody nearby, their mark takes the place of the outer arc.
            for radius in nearby == .none ? [96, 176] as [CGFloat] : [96] {
                let arc = CGMutablePath()
                arc.addArc(
                    center: tailTip, radius: radius, startAngle: -.pi * 0.49, endAngle: -.pi * 0.84, clockwise: true)
                strokePaths([arc], in: context)
            }
        }
        let badge = isListening ? CGPoint(x: 762, y: 332) : CGPoint(x: 820, y: 370)
        switch nearby {
        case .none: break
        case .listening: fillDot(badge, radius: 50, in: context)
        case .muted:
            context.setLineWidth(30)
            context.strokeEllipse(in: CGRect(x: badge.x - 40, y: badge.y - 40, width: 80, height: 80))
        }
    }

    private static func strokePaths(_ paths: [CGPath], in context: CGContext) {
        for path in paths { context.addPath(path) }
        context.strokePath()
    }

    private static func fillDot(_ center: CGPoint, radius: CGFloat, in context: CGContext) {
        context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    /// An upright bar, two points wide.
    private static func fillBar(x: CGFloat, from top: CGFloat, to bottom: CGFloat, in context: CGContext) {
        let width = 2 / scale
        let bar = CGRect(x: x - width / 2, y: top, width: width, height: bottom - top)
        context.addPath(CGPath(roundedRect: bar, cornerWidth: width / 2, cornerHeight: width / 2, transform: nil))
        context.fillPath()
    }
}

/// Shows the menu bar icon, and moves it while alo is dictating, recording a meeting or transcribing.
///
/// There is a timer only in those three states, and never with Reduce Motion. In every other state nothing runs:
/// the icon is handed over once, and again only when it changes. Main thread only.
final class MenuBarIconAnimator {
    struct Content: Equatable {
        var state: MenuBarIcon.State
        var nearbyAmbient: MenuBarIcon.NearbyAmbientBadge = .none
        var hasUnread = false
    }

    private let reduceMotion: () -> Bool
    private let display: (NSImage) -> Void
    private var content: Content?
    private var timer: Timer?
    private var frame = 0

    var isAnimating: Bool { timer != nil }

    init(
        reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion },
        display: @escaping (NSImage) -> Void
    ) {
        self.reduceMotion = reduceMotion
        self.display = display
    }

    deinit { timer?.invalidate() }

    /// Seconds per cycle and frames in it, or nil for a state that keeps still. A meeting can last for hours,
    /// so its ring opens slowly and in few steps.
    static func cycle(of state: MenuBarIcon.State) -> (duration: TimeInterval, frames: Int)? {
        switch state {
        case .recording: return (1.2, 12)
        case .transcribing: return (1.5, 15)
        case .recordingMeeting: return (3, 12)
        case .idle, .attention, .ambient, .off: return nil
        }
    }

    func show(_ new: Content) {
        let stateChanged = content?.state != new.state
        let changed = content != new
        content = new
        if stateChanged {
            stop()
            frame = 0
        }
        if changed { render() }
        guard timer == nil, let cycle = Self.cycle(of: new.state), !reduceMotion() else { return }
        let interval = cycle.duration / Double(cycle.frames)
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.advance() }
        timer.tolerance = interval / 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Takes the timer down. The icon stays as it is until the next `show`.
    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// One step of the timer.
    func advance() {
        guard let content, let cycle = Self.cycle(of: content.state) else { return stop() }
        if reduceMotion() {
            stop()
            frame = 0
        } else {
            frame = (frame + 1) % cycle.frames
        }
        render()
    }

    private func render() {
        guard let content else { return }
        let frames = Self.cycle(of: content.state)?.frames ?? 1
        display(MenuBarIcon.image(
            for: content.state, nearbyAmbient: content.nearbyAmbient, hasUnread: content.hasUnread,
            phase: CGFloat(frame) / CGFloat(frames)))
    }
}

/// Small colored dot used as the status line's image in the menu.
enum StatusDot {
    static func image(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 10, height: 10), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5)).fill()
            return true
        }
    }
}
