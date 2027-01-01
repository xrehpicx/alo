import SwiftUI
import UIKit
import YapCore

// What the Customization Studio can put on the bar over the keys. `YapKeyboardView` lays them
// out, by the frames `YapCommandBarLayout.placements` gives; each of these draws one of them in
// the theme's colors and says what was tapped.

// MARK: - The palette by a safelight

extension YapKeyboardPalette {
    /// Everything by a red safelight, as `YapKeyboardSurfacePalette.safelit` has the keys.
    var safelit: YapKeyboardPalette {
        func red(_ color: Color) -> Color {
            Color(uiColor: UIColor(YapDarkroomSchedule.safelit(YapThemeColor(UIColor(color)))))
        }
        func tone(_ tone: YapKeycapTone?) -> YapKeycapTone? {
            guard var tone else { return nil }
            tone.fill = red(tone.fill)
            tone.pressedFill = red(tone.pressedFill)
            tone.label = red(tone.label)
            tone.caption = red(tone.caption)
            return tone
        }
        var lit = self
        for path in [
            \YapKeyboardPalette.key, \.keyPressed, \.functionKey, \.functionKeyPressed, \.keyShadow, \.label, \.secondaryLabel,
            \.keyLabel, \.keySecondaryLabel, \.functionKeyLabel, \.divider, \.candidateLabel, \.activeCandidateFill,
            \.activeCandidateLabel
        ] as [WritableKeyPath<YapKeyboardPalette, Color>] {
            lit[keyPath: path] = red(self[keyPath: path])
        }
        lit.backdrop = Color(uiColor: UIColor(YapKeyboardSurfacePalette.safelightTray))
        lit.spaceTone = tone(spaceTone)
        lit.deleteTone = tone(deleteTone)
        lit.returnTone = tone(returnTone)
        return lit
    }
}

// MARK: - The meter

/// The voice, on the instrument the user chose.
struct YapInstrumentView: View {
    let instrument: YapWaveformInstrument
    let level: Double
    let isActive: Bool
    let tint: Color
    let ink: Color

    /// Outside the view's state: it changes with every frame, and no frame is drawn for that.
    @MainActor
    private final class Box {
        var meter = YapInstrumentMeter()
        var last: Date?

        func advance(to date: Date, level: Double) -> YapInstrumentMeter {
            meter.advance(level: level, by: last.map { date.timeIntervalSince($0) } ?? 0)
            last = date
            return meter
        }
    }

    @State private var box = Box()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 0.25 : 1.0 / 30, paused: !isActive)) { timeline in
            let meter = box.advance(to: timeline.date, level: isActive ? level : 0)
            Canvas { context, size in draw(meter, in: &context, size: size) }
        }
        .accessibilityHidden(true)
    }

    private func draw(_ meter: YapInstrumentMeter, in context: inout GraphicsContext, size: CGSize) {
        switch instrument {
        case .vuNeedle:
            let pivot = CGPoint(x: size.width / 2, y: size.height * 1.15)
            let reach = size.height * 1.05
            for step in 0...8 {
                let angle = Angle(degrees: -45 + 90 * Double(step) / 8 - 90)
                var tick = Path()
                tick.move(to: point(from: pivot, angle, reach * 0.86))
                tick.addLine(to: point(from: pivot, angle, reach * (step % 4 == 0 ? 1 : 0.94)))
                context.stroke(tick, with: .color(step >= 6 ? tint : ink.opacity(0.5)), lineWidth: 1)
            }
            var needle = Path()
            needle.move(to: point(from: pivot, Angle(degrees: meter.needleAngle - 90), reach * 0.2))
            needle.addLine(to: point(from: pivot, Angle(degrees: meter.needleAngle - 90), reach * 0.97))
            context.stroke(needle, with: .color(tint), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        case .ledLadder:
            let count = 12
            let ladder = meter.ladder(of: count)
            let pitch = size.width / CGFloat(count)
            for index in 0..<count {
                let lamp = CGRect(x: CGFloat(index) * pitch + 1, y: size.height * 0.25, width: pitch - 2, height: size.height * 0.5)
                let isLit = index < ladder.lit || index == ladder.peak
                context.fill(Path(roundedRect: lamp, cornerRadius: 1), with: .color(isLit ? tint : ink.opacity(0.15)))
            }
        case .dotMatrix:
            let rows = 5, columns = max(Int(size.width / 5), 1)
            let pitch = CGSize(width: size.width / CGFloat(columns), height: size.height / CGFloat(rows))
            for (column, lit) in meter.matrix(columns: columns, rows: rows).enumerated() {
                for row in 0..<rows {
                    let dot = CGRect(
                        x: CGFloat(column) * pitch.width + pitch.width / 2 - 1.25,
                        y: size.height - (CGFloat(row) + 0.5) * pitch.height - 1.25, width: 2.5, height: 2.5
                    )
                    context.fill(Path(ellipseIn: dot), with: .color(row < lit ? tint : ink.opacity(0.14)))
                }
            }
        case .oscilloscope:
            var trace = Path()
            let points = meter.trace(points: max(Int(size.width / 2), 2))
            trace.addLines(points.enumerated().map { index, value in
                CGPoint(
                    x: size.width * CGFloat(index) / CGFloat(max(points.count - 1, 1)),
                    y: size.height / 2 - CGFloat(value) * size.height * 0.46
                )
            })
            context.stroke(trace, with: .color(tint), lineWidth: 1.25)
        case .spinningPlatter:
            let side = min(size.width, size.height)
            let disc = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
            context.fill(Path(ellipseIn: disc), with: .color(ink.opacity(0.85)))
            for groove in 1...2 {
                context.stroke(
                    Path(ellipseIn: disc.insetBy(dx: CGFloat(groove) * side * 0.13, dy: CGFloat(groove) * side * 0.13)),
                    with: .color(.white.opacity(0.14)), lineWidth: 0.5
                )
            }
            context.fill(Path(ellipseIn: disc.insetBy(dx: side * 0.36, dy: side * 0.36)), with: .color(tint))
            var mark = Path()
            let center = CGPoint(x: disc.midX, y: disc.midY)
            mark.move(to: point(from: center, Angle(degrees: meter.platterAngle), side * 0.18))
            mark.addLine(to: point(from: center, Angle(degrees: meter.platterAngle), side * 0.46))
            context.stroke(mark, with: .color(.white.opacity(0.8)), lineWidth: 1)
        }
    }

    private func point(from center: CGPoint, _ angle: Angle, _ distance: CGFloat) -> CGPoint {
        CGPoint(x: center.x + CGFloat(cos(angle.radians)) * distance, y: center.y + CGFloat(sin(angle.radians)) * distance)
    }
}

// MARK: - The microphone's cap

/// The microphone key as a record button, a shutter release or a warm lamp.
struct YapMicCapView: View {
    let personality: YapMicCapPersonality
    let phase: YapKeyboardVoicePhase
    let level: Double
    let ink: Color

    var body: some View {
        let lamp = personality.lamp(phase: phase, level: level)
        switch personality {
        case .recButton:
            Circle().strokeBorder(ink.opacity(0.35), lineWidth: 1.5)
                .overlay {
                    // Round at rest and square while it records, as on a camera.
                    RoundedRectangle(cornerRadius: phase.isListening ? 3 : 12, style: .continuous)
                        .fill(Color(red: 0.9, green: 0.2, blue: 0.17).opacity(0.7 + 0.3 * lamp))
                        .padding(phase.isListening ? 9 : 5)
                }
        case .shutterRelease:
            Circle()
                .fill(LinearGradient(colors: [Color(white: 0.95), Color(white: 0.62)], startPoint: .top, endPoint: .bottom))
                .overlay {
                    Circle()
                        .strokeBorder(lamp > 0 ? Color.red.opacity(min(lamp + 0.3, 1)) : Color.black.opacity(0.25), lineWidth: 1.5)
                        .padding(6)
                }
        case .warmthLampRing:
            Circle().strokeBorder(Color(red: 1, green: 0.64, blue: 0.29).opacity(0.2 + 0.8 * lamp), lineWidth: 3)
        }
    }

    /// Whether the cap says by itself what a press does. A cold microphone never does: its
    /// arrow out of the app is on every cap.
    static func hidesGlyph(_ personality: YapMicCapPersonality, phase: YapKeyboardVoicePhase) -> Bool {
        personality != .warmthLampRing && (phase == .ready || phase.isListening)
    }
}

// MARK: - The tone dial

/// A knurled wheel seen from the side: a drag turns it a notch at a time.
struct YapToneDialView: View {
    let tone: YapToneDialSetting
    let palette: YapKeyboardPalette
    let height: CGFloat
    let onTurn: (YapToneDialSetting, _ notches: Int) -> Void

    @State private var dial = YapToneDial()
    @State private var isTurning = false
    @State private var drift: CGFloat = 0

    var body: some View {
        VStack(spacing: 2) {
            Text(tone.title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.label)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Canvas { context, size in
                Self.drawDial(in: &context, size: size, tone: tone, drift: drift, labelColor: palette.label)
            }
            .frame(height: 9)
            .background(palette.functionKey, in: RoundedRectangle(cornerRadius: 3))
            .clipShape(RoundedRectangle(cornerRadius: 3))
        }
        .frame(height: height)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    if !isTurning {
                        isTurning = true
                        dial = YapToneDial(setting: tone)
                        dial.beginDrag()
                    }
                    drift = value.translation.width
                    let notches = dial.drag(translation: Double(value.translation.width))
                    if notches > 0 { onTurn(dial.setting, notches) }
                }
                .onEnded { _ in
                    dial.endDrag()
                    isTurning = false
                    drift = 0
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tone")
        .accessibilityValue(tone.title)
        .accessibilityAdjustableAction { direction in
            let all = YapToneDialSetting.allCases
            guard let index = all.firstIndex(of: tone) else { return }
            let next = direction == .increment ? min(index + 1, all.count - 1) : max(index - 1, 0)
            if next != index { onTurn(all[next], 1) }
        }
        .accessibilityIdentifier("yap_bar_tone_dial")
    }

    private static func drawDial(
        in context: inout GraphicsContext, size: CGSize, tone: YapToneDialSetting, drift: CGFloat, labelColor: Color
    ) {
        // Ribs closer together toward the ends: the wheel turns away from the eye there.
        let count = 15
        let driftOffset = (drift / 6).truncatingRemainder(dividingBy: 1)
        let halfWidth = size.width / 2
        for index in 0..<count {
            let fraction = (CGFloat(index) + driftOffset) / CGFloat(count)
            let turn = fraction * .pi
            let x = halfWidth - cos(turn) * halfWidth
            let opacity = 0.15 + 0.45 * sin(turn)
            let rect = CGRect(x: x - 0.5, y: 0, width: 1, height: size.height)
            context.fill(Path(rect), with: .color(labelColor.opacity(opacity)))
        }
        let toneIndex = CGFloat(YapToneDialSetting.allCases.firstIndex(of: tone) ?? 0)
        let maxIndex = CGFloat(max(YapToneDialSetting.allCases.count - 1, 1))
        let share = toneIndex / maxIndex
        let markerX = 3 + share * (size.width - 8)
        let markerRect = CGRect(x: markerX, y: 0, width: 2, height: size.height)
        context.fill(Path(markerRect), with: .color(YapTheme.accent))
    }
}

// MARK: - The blend

/// From a keyboard that is all microphone to one that is all keys, on the bar's top edge. Only
/// there for someone who has set the slider in the Studio.
struct YapBlendSlider: View {
    let blend: Double
    let palette: YapKeyboardPalette
    let onChange: (Double) -> Void
    let onPosture: () -> Void

    @State private var position: Double?
    @State private var posture: YapVoiceKeyBlend.Posture?

    private static let width: CGFloat = 132
    private static let thumb: CGFloat = 26

    var body: some View {
        let shown = position ?? blend
        ZStack(alignment: .leading) {
            Capsule().fill(palette.label.opacity(0.14)).frame(height: 2)
            Capsule().fill(palette.label.opacity(0.5))
                .frame(width: Self.thumb, height: 4)
                .offset(x: CGFloat(shown) * (Self.width - Self.thumb))
        }
        .frame(width: Self.width, height: 11)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    let moved = blend + Double(value.translation.width / (Self.width - Self.thumb))
                    let next = min(max(moved, 0), 1)
                    let before = posture ?? YapVoiceKeyBlend.posture(blend)
                    let now = YapVoiceKeyBlend.posture(next, current: before)
                    position = next
                    // A tick where one posture gives way to the next. The keyboard itself changes
                    // when the finger lifts: it would lay itself out for every point of the drag.
                    if now != before { onPosture() }
                    posture = now
                }
                .onEnded { _ in
                    if let position { onChange(position) }
                    position = nil
                    posture = nil
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Voice and Keys")
        .accessibilityValue("\(Int((shown * 100).rounded())) percent keys")
        .accessibilityAdjustableAction { direction in
            onChange(min(max(blend + (direction == .increment ? 0.25 : -0.25), 0), 1))
        }
        .accessibilityIdentifier("yap_bar_blend")
    }
}

// MARK: - Lamps

/// Private Mode, on and off with one tap: a dim struck-out eye, and while it is on the word itself in
/// the one violet there is on the keyboard. Where Privacy Lock or the field is stricter than that it is
/// a lock, and there is nothing to tap.
struct YapPrivateModeKey: View {
    let state: YapKeyboardPrivacyState
    let palette: YapKeyboardPalette
    let height: CGFloat
    let action: () -> Void

    static let offSymbol = "eye.slash"
    static let lockSymbol = "lock.fill"

    static func width(for state: YapKeyboardPrivacyState) -> CGFloat { state == .privateMode ? 64 : 36 }

    var body: some View {
        Button(action: action) {
            face
                .frame(width: Self.width(for: state), height: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(state.isKeyLocked)
        .accessibilityLabel("Private Mode")
        .accessibilityValue(value)
        .accessibilityHint(state.isKeyLocked ? "" : "While it is on, nothing you type or dictate here is remembered")
        .accessibilityAddTraits(state == .privateMode ? .isSelected : [])
        .accessibilityIdentifier("yap_bar_private_mode")
    }

    @ViewBuilder
    private var face: some View {
        switch state {
        case .privateMode:
            let violet = YapKeyboardTheme.privateMode.action
            Text("Private")
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(Color(uiColor: UIColor(violet.legend)))
                .padding(.horizontal, 6)
                .frame(width: Self.width(for: state) - 6, height: min(26, height - 6))
                .background(Capsule().fill(Color(uiColor: UIColor(violet.fill))))
        case .normal:
            Image(systemName: Self.offSymbol)
                .font(.system(size: 15))
                .foregroundStyle(palette.secondaryLabel)
        case .privacyLocked, .sensitiveField:
            Image(systemName: Self.lockSymbol)
                .font(.system(size: 13))
                .foregroundStyle(palette.secondaryLabel)
        }
    }

    private var value: String {
        switch state {
        case .privateMode: return "On"
        case .normal: return "Off"
        case .privacyLocked: return "Privacy Lock is on"
        case .sensitiveField: return "Nothing is remembered in this field"
        }
    }
}

/// Vector paths for the signature cursive `alo` curve mark (normalized directly from
/// `brand/svg/lettering.svg` + `brand/svg/accent.svg`), extension-safe and theme-adaptive.
enum YapAloCurvePaths {
    static let originX: CGFloat = 162.0
    static let originY: CGFloat = 287.0
    static let spanX: CGFloat = 722.0
    static let spanY: CGFloat = 403.0
    static let aspectRatio: CGFloat = spanX / spanY

    static func fittedRect(in bounds: CGRect) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return .zero }
        let targetW = min(bounds.width, bounds.height * aspectRatio)
        let targetH = targetW / aspectRatio
        return CGRect(
            x: bounds.midX - targetW / 2,
            y: bounds.midY - targetH / 2,
            width: targetW,
            height: targetH
        )
    }

    private static func pt(_ x: CGFloat, _ y: CGFloat, in rect: CGRect) -> CGPoint {
        CGPoint(
            x: rect.minX + ((x - originX) / spanX) * rect.width,
            y: rect.minY + ((y - originY) / spanY) * rect.height
        )
    }

    static func letteringLineWidth(for rect: CGRect) -> CGFloat {
        max(1.35, rect.height * (45.1 / spanY))
    }

    static func flourishLineWidth(for rect: CGRect) -> CGFloat {
        max(1.25, rect.height * (42.7 / spanY))
    }

    /// Signature `a·l·o` continuous cursive lettering strokes.
    static func letteringPath(in rect: CGRect) -> Path {
        var p = Path()
        // `a` bowl
        p.move(to: pt(346.0, 598.7, in: rect))
        p.addCurve(to: pt(274.2, 663.0, in: rect), control1: pt(338.8, 623.6, in: rect), control2: pt(309.4, 655.2, in: rect))
        p.addCurve(to: pt(186.1, 594.5, in: rect), control1: pt(231.5, 672.3, in: rect), control2: pt(186.9, 646.0, in: rect))
        p.addCurve(to: pt(280.2, 504.7, in: rect), control1: pt(185.4, 542.9, in: rect), control2: pt(229.9, 504.1, in: rect))
        p.addCurve(to: pt(346.0, 598.7, in: rect), control1: pt(345.3, 505.5, in: rect), control2: pt(354.5, 569.4, in: rect))
        p.closeSubpath()

        // `a` stem flowing into `l` loop and `o` lead-in
        p.move(to: pt(360.9, 505.6, in: rect))
        p.addCurve(to: pt(351.3, 583.5, in: rect), control1: pt(361.4, 512.4, in: rect), control2: pt(351.3, 534.8, in: rect))
        p.addCurve(to: pt(380.4, 644.7, in: rect), control1: pt(351.3, 633.6, in: rect), control2: pt(368.2, 642.7, in: rect))
        p.addCurve(to: pt(472.0, 567.7, in: rect), control1: pt(414.5, 650.3, in: rect), control2: pt(458.9, 607.4, in: rect))
        p.addCurve(to: pt(555.2, 392.2, in: rect), control1: pt(483.0, 534.2, in: rect), control2: pt(531.8, 483.3, in: rect))
        p.addCurve(to: pt(517.7, 311.4, in: rect), control1: pt(567.5, 344.3, in: rect), control2: pt(550.2, 306.6, in: rect))
        p.addCurve(to: pt(461.1, 517.1, in: rect), control1: pt(465.2, 319.1, in: rect), control2: pt(439.1, 423.3, in: rect))
        p.addCurve(to: pt(514.3, 641.0, in: rect), control1: pt(472.1, 564.2, in: rect), control2: pt(471.6, 614.1, in: rect))
        p.addCurve(to: pt(572.2, 584.5, in: rect), control1: pt(564.0, 672.4, in: rect), control2: pt(570.5, 616.5, in: rect))

        // `o` loop
        p.move(to: pt(743.6, 579.8, in: rect))
        p.addCurve(to: pt(654.5, 664.7, in: rect), control1: pt(744.9, 620.5, in: rect), control2: pt(707.6, 663.9, in: rect))
        p.addCurve(to: pt(572.2, 584.5, in: rect), control1: pt(602.2, 665.5, in: rect), control2: pt(570.1, 624.9, in: rect))
        p.addCurve(to: pt(660.9, 504.7, in: rect), control1: pt(574.4, 543.4, in: rect), control2: pt(611.4, 505.5, in: rect))
        p.addCurve(to: pt(743.6, 579.8, in: rect), control1: pt(714.0, 503.9, in: rect), control2: pt(742.5, 545.2, in: rect))
        p.closeSubpath()
        return p
    }

    /// Trailing upward flourish accent (drawn underneath `o` so the `o` loop cleanly covers the join).
    static func flourishPath(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: pt(743.1, 601.2, in: rect))
        p.addCurve(to: pt(859.7, 501.2, in: rect), control1: pt(832.8, 580.3, in: rect), control2: pt(851.4, 523.5, in: rect))
        return p
    }
}

/// Renders the genuine cursive `alo` curve SVG (`lettering.svg` + `accent.svg`) across 10 distinct vector themes.
enum YapAloCurveRenderer {
    static func draw(
        style: YapAloWordmarkStyle,
        in context: inout GraphicsContext,
        bounds: CGRect,
        themeInk: Color,
        themeAccent: Color,
        isPrivateMode: Bool = false,
        isLocked: Bool = false
    ) {
        let fitted = YapAloCurvePaths.fittedRect(in: bounds)
        guard fitted.width > 0, fitted.height > 0 else { return }

        let flourish = YapAloCurvePaths.flourishPath(in: fitted)
        let lettering = YapAloCurvePaths.letteringPath(in: fitted)
        let fw = YapAloCurvePaths.flourishLineWidth(for: fitted)
        let lw = YapAloCurvePaths.letteringLineWidth(for: fitted)
        let scale = fitted.height / 18.0

        func strokeStyle(_ width: CGFloat) -> StrokeStyle {
            StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        }

        // Extension-safe direct drawing helpers: avoid offscreen transparency layers and
        // CoreImage blur/shadow filters inside `Canvas`, which can render blank inside
        // `UIInputViewController` keyboard extension hosts.
        func shiftedContext(dx: CGFloat, dy: CGFloat) -> GraphicsContext {
            var copy = context
            copy.translateBy(x: dx, y: dy)
            return copy
        }

        func drawSoftDropShadow(color: Color, dx: CGFloat = 0, dy: CGFloat, widthScale: CGFloat = 1.06) {
            let shadowCtx = shiftedContext(dx: dx, dy: dy)
            shadowCtx.stroke(flourish, with: .color(color), style: strokeStyle(fw * widthScale))
            shadowCtx.stroke(lettering, with: .color(color), style: strokeStyle(lw * widthScale))
        }

        let diagTL = CGPoint(x: fitted.minX + fitted.width * 0.25, y: fitted.minY + fitted.height * 0.08)
        let diagBR = CGPoint(x: fitted.minX + fitted.width * 0.65, y: fitted.maxY - fitted.height * 0.04)
        let horizL = CGPoint(x: fitted.minX, y: fitted.midY)
        let horizR = CGPoint(x: fitted.maxX, y: fitted.midY)
        let tailStart = CGPoint(x: fitted.minX + fitted.width * 0.78, y: fitted.maxY - fitted.height * 0.22)
        let tailEnd = CGPoint(x: fitted.maxX, y: fitted.minY + fitted.height * 0.34)
        let vertT = CGPoint(x: fitted.midX, y: fitted.minY)
        let vertB = CGPoint(x: fitted.midX, y: fitted.maxY)

        switch style {
        case .wordmark, .pill:
            // Exact brand/svg/alo-layered.svg cobalt-to-indigo gradient + warm coral tail + soft lift.
            let blueGrad = Gradient(stops: [
                .init(color: Color(red: 0.118, green: 0.494, blue: 1.000), location: 0.0),
                .init(color: Color(red: 0.082, green: 0.380, blue: 0.996), location: 0.5),
                .init(color: Color(red: 0.220, green: 0.192, blue: 0.867), location: 1.0),
            ])
            let coralGrad = Gradient(stops: [
                .init(color: Color(red: 0.933, green: 0.353, blue: 0.471), location: 0.0),
                .init(color: Color(red: 1.000, green: 0.420, blue: 0.439), location: 0.5),
                .init(color: Color(red: 1.000, green: 0.490, blue: 0.455), location: 1.0),
            ])
            drawSoftDropShadow(color: Color(red: 0.165, green: 0.110, blue: 0.478).opacity(0.22), dy: 0.9 * scale)
            context.stroke(flourish, with: .linearGradient(coralGrad, startPoint: tailStart, endPoint: tailEnd), style: strokeStyle(fw))
            context.stroke(lettering, with: .linearGradient(blueGrad, startPoint: diagTL, endPoint: diagBR), style: strokeStyle(lw))
            // Subtle glossy top-left bevel sheen matching alo-master-1024.
            let sheen = shiftedContext(dx: -0.22 * scale, dy: -0.32 * scale)
            sheen.stroke(
                lettering,
                with: .linearGradient(Gradient(colors: [.white.opacity(0.32), .white.opacity(0.0)]), startPoint: vertT, endPoint: vertB),
                style: strokeStyle(lw * 0.34)
            )

        case .glass3D:
            // Translucent sculpted 3D liquid glass with frost core, bright directional specular tube & lower caustic rim.
            let glassBlue = Gradient(stops: [
                .init(color: Color(red: 0.86, green: 0.95, blue: 1.00).opacity(0.82), location: 0.0),
                .init(color: Color(red: 0.38, green: 0.68, blue: 1.00).opacity(0.62), location: 0.48),
                .init(color: Color(red: 0.44, green: 0.40, blue: 0.96).opacity(0.76), location: 1.0),
            ])
            let glassCoral = Gradient(stops: [
                .init(color: Color(red: 1.00, green: 0.80, blue: 0.84).opacity(0.88), location: 0.0),
                .init(color: Color(red: 1.00, green: 0.47, blue: 0.54).opacity(0.68), location: 0.55),
                .init(color: Color(red: 1.00, green: 0.72, blue: 0.68).opacity(0.84), location: 1.0),
            ])
            // Colored refraction drop shadow underneath.
            let shadow = shiftedContext(dx: 0.3 * scale, dy: 1.15 * scale)
            shadow.stroke(flourish, with: .color(Color(red: 0.98, green: 0.45, blue: 0.55).opacity(0.24)), style: strokeStyle(fw * 1.12))
            shadow.stroke(lettering, with: .color(Color(red: 0.14, green: 0.28, blue: 0.72).opacity(0.26)), style: strokeStyle(lw * 1.12))
            // Frosted translucent glass body.
            context.stroke(flourish, with: .linearGradient(glassCoral, startPoint: tailStart, endPoint: tailEnd), style: strokeStyle(fw))
            context.stroke(lettering, with: .linearGradient(glassBlue, startPoint: diagTL, endPoint: diagBR), style: strokeStyle(lw))
            // Lower refractive caustic edge.
            let rim = shiftedContext(dx: 0.25 * scale, dy: 0.32 * scale)
            rim.stroke(flourish, with: .color(Color(red: 1.00, green: 0.88, blue: 0.86).opacity(0.45)), style: strokeStyle(fw * 0.22))
            rim.stroke(lettering, with: .color(Color(red: 0.72, green: 0.91, blue: 1.00).opacity(0.50)), style: strokeStyle(lw * 0.22))
            // Crisp top-left glass specular highlight tube.
            let spec = shiftedContext(dx: -0.34 * scale, dy: -0.42 * scale)
            spec.stroke(
                flourish,
                with: .linearGradient(Gradient(colors: [.white.opacity(0.92), .white.opacity(0.20)]), startPoint: tailEnd, endPoint: tailStart),
                style: strokeStyle(fw * 0.30)
            )
            spec.stroke(
                lettering,
                with: .linearGradient(Gradient(colors: [.white.opacity(0.95), .white.opacity(0.22)]), startPoint: vertT, endPoint: vertB),
                style: strokeStyle(lw * 0.32)
            )

        case .liquidChrome:
            // High-contrast mirror-polished chrome with crisp horizon reflection band & rose-silver tail.
            let chromeBody = Gradient(stops: [
                .init(color: Color(red: 0.97, green: 0.98, blue: 1.00), location: 0.00),
                .init(color: Color(red: 0.76, green: 0.80, blue: 0.86), location: 0.32),
                .init(color: Color(red: 0.28, green: 0.33, blue: 0.42), location: 0.54),
                .init(color: Color(red: 0.89, green: 0.92, blue: 0.96), location: 0.76),
                .init(color: Color(red: 0.55, green: 0.61, blue: 0.70), location: 1.00),
            ])
            let chromeTail = Gradient(stops: [
                .init(color: Color(red: 1.00, green: 0.90, blue: 0.92), location: 0.00),
                .init(color: Color(red: 0.96, green: 0.56, blue: 0.64), location: 0.45),
                .init(color: Color(red: 0.56, green: 0.20, blue: 0.32), location: 0.65),
                .init(color: Color(red: 1.00, green: 0.84, blue: 0.86), location: 1.00),
            ])
            drawSoftDropShadow(color: .black.opacity(0.26), dy: 0.9 * scale, widthScale: 1.08)
            context.stroke(flourish, with: .color(Color(red: 0.35, green: 0.20, blue: 0.26).opacity(0.45)), style: strokeStyle(fw * 1.08))
            context.stroke(lettering, with: .color(Color(red: 0.20, green: 0.24, blue: 0.31).opacity(0.45)), style: strokeStyle(lw * 1.08))
            context.stroke(flourish, with: .linearGradient(chromeTail, startPoint: vertT, endPoint: vertB), style: strokeStyle(fw))
            context.stroke(lettering, with: .linearGradient(chromeBody, startPoint: vertT, endPoint: vertB), style: strokeStyle(lw))
            let glint = shiftedContext(dx: -0.28 * scale, dy: -0.36 * scale)
            glint.stroke(lettering, with: .color(.white.opacity(0.88)), style: strokeStyle(lw * 0.22))
            glint.stroke(flourish, with: .color(.white.opacity(0.80)), style: strokeStyle(fw * 0.22))

        case .themeAdaptive:
            let ink = isPrivateMode ? Color(uiColor: UIColor(YapKeyboardTheme.privateMode.action.fill)) : themeInk
            let accent = isLocked ? themeInk.opacity(0.45) : themeAccent
            context.stroke(flourish, with: .color(accent), style: strokeStyle(fw))
            context.stroke(lettering, with: .color(ink), style: strokeStyle(lw))

        case .neonPulse:
            // Triple-layer neon glow: soft layered bloom aura + saturated electric tube + hot plasma filament.
            let neonMain = Gradient(stops: [
                .init(color: Color(red: 0.08, green: 0.82, blue: 1.00), location: 0.0),
                .init(color: Color(red: 0.25, green: 0.50, blue: 1.00), location: 0.52),
                .init(color: Color(red: 0.62, green: 0.34, blue: 1.00), location: 1.0),
            ])
            let neonTail = Gradient(stops: [
                .init(color: Color(red: 1.00, green: 0.24, blue: 0.52), location: 0.0),
                .init(color: Color(red: 1.00, green: 0.52, blue: 0.60), location: 1.0),
            ])
            context.stroke(flourish, with: .color(Color(red: 1.00, green: 0.28, blue: 0.52).opacity(0.16)), style: strokeStyle(fw * 2.15))
            context.stroke(lettering, with: .color(Color(red: 0.14, green: 0.72, blue: 1.00).opacity(0.16)), style: strokeStyle(lw * 2.15))
            context.stroke(flourish, with: .color(Color(red: 1.00, green: 0.28, blue: 0.52).opacity(0.32)), style: strokeStyle(fw * 1.55))
            context.stroke(lettering, with: .color(Color(red: 0.14, green: 0.72, blue: 1.00).opacity(0.30)), style: strokeStyle(lw * 1.55))
            context.stroke(flourish, with: .linearGradient(neonTail, startPoint: tailStart, endPoint: tailEnd), style: strokeStyle(fw))
            context.stroke(lettering, with: .linearGradient(neonMain, startPoint: horizL, endPoint: horizR), style: strokeStyle(lw))
            context.stroke(flourish, with: .color(.white.opacity(0.82)), style: strokeStyle(fw * 0.28))
            context.stroke(lettering, with: .color(.white.opacity(0.84)), style: strokeStyle(lw * 0.28))

        case .goldEmboss:
            // Sculpted brushed 18k champagne gold with warm burnished copper flourish.
            let goldBody = Gradient(stops: [
                .init(color: Color(red: 1.00, green: 0.94, blue: 0.64), location: 0.00),
                .init(color: Color(red: 0.95, green: 0.69, blue: 0.16), location: 0.42),
                .init(color: Color(red: 0.68, green: 0.38, blue: 0.06), location: 0.76),
                .init(color: Color(red: 0.98, green: 0.84, blue: 0.40), location: 1.00),
            ])
            let copperTail = Gradient(stops: [
                .init(color: Color(red: 0.99, green: 0.78, blue: 0.58), location: 0.0),
                .init(color: Color(red: 0.92, green: 0.42, blue: 0.20), location: 0.55),
                .init(color: Color(red: 0.72, green: 0.24, blue: 0.12), location: 1.0),
            ])
            drawSoftDropShadow(color: Color(red: 0.30, green: 0.14, blue: 0.02).opacity(0.28), dy: 1.0 * scale)
            context.stroke(flourish, with: .linearGradient(copperTail, startPoint: tailStart, endPoint: tailEnd), style: strokeStyle(fw))
            context.stroke(lettering, with: .linearGradient(goldBody, startPoint: diagTL, endPoint: diagBR), style: strokeStyle(lw))
            let rim = shiftedContext(dx: -0.24 * scale, dy: -0.34 * scale)
            rim.stroke(lettering, with: .color(Color(red: 1.00, green: 0.98, blue: 0.82).opacity(0.75)), style: strokeStyle(lw * 0.26))

        case .sunsetAura:
            // Warm tangerine -> coral-magenta -> royal violet gradient with sunlit gold tail.
            let sunsetBody = Gradient(stops: [
                .init(color: Color(red: 1.00, green: 0.58, blue: 0.22), location: 0.00),
                .init(color: Color(red: 0.96, green: 0.26, blue: 0.46), location: 0.48),
                .init(color: Color(red: 0.58, green: 0.22, blue: 0.88), location: 1.00),
            ])
            let sunTail = Gradient(stops: [
                .init(color: Color(red: 1.00, green: 0.86, blue: 0.30), location: 0.0),
                .init(color: Color(red: 1.00, green: 0.56, blue: 0.20), location: 1.0),
            ])
            drawSoftDropShadow(color: Color(red: 0.36, green: 0.10, blue: 0.48).opacity(0.24), dy: 0.9 * scale)
            context.stroke(flourish, with: .linearGradient(sunTail, startPoint: tailStart, endPoint: tailEnd), style: strokeStyle(fw))
            context.stroke(lettering, with: .linearGradient(sunsetBody, startPoint: horizL, endPoint: horizR), style: strokeStyle(lw))
            let sheen = shiftedContext(dx: -0.22 * scale, dy: -0.30 * scale)
            sheen.stroke(lettering, with: .color(Color(red: 1.00, green: 0.96, blue: 0.90).opacity(0.32)), style: strokeStyle(lw * 0.28))

        case .aurora:
            // Iridescent northern lights emerald -> cyan -> indigo with luminous orchid flourish.
            let auroraBody = Gradient(stops: [
                .init(color: Color(red: 0.18, green: 0.86, blue: 0.62), location: 0.00),
                .init(color: Color(red: 0.06, green: 0.72, blue: 0.86), location: 0.46),
                .init(color: Color(red: 0.34, green: 0.38, blue: 0.96), location: 1.00),
            ])
            let orchidTail = Gradient(stops: [
                .init(color: Color(red: 0.94, green: 0.64, blue: 0.99), location: 0.0),
                .init(color: Color(red: 0.94, green: 0.30, blue: 0.66), location: 1.0),
            ])
            drawSoftDropShadow(color: Color(red: 0.04, green: 0.26, blue: 0.36).opacity(0.24), dy: 0.9 * scale)
            context.stroke(flourish, with: .linearGradient(orchidTail, startPoint: tailStart, endPoint: tailEnd), style: strokeStyle(fw))
            context.stroke(lettering, with: .linearGradient(auroraBody, startPoint: horizL, endPoint: horizR), style: strokeStyle(lw))
            let sheen = shiftedContext(dx: -0.22 * scale, dy: -0.30 * scale)
            sheen.stroke(lettering, with: .color(Color(red: 0.90, green: 1.00, blue: 1.00).opacity(0.40)), style: strokeStyle(lw * 0.26))

        case .obsidianInk:
            // Sculpted architectural monochrome ink with subtle satin highlight ridge.
            let ink = isPrivateMode ? Color(uiColor: UIColor(YapKeyboardTheme.privateMode.action.fill)) : themeInk
            context.stroke(flourish, with: .color(ink.opacity(0.56)), style: strokeStyle(fw))
            context.stroke(lettering, with: .color(ink), style: strokeStyle(lw))
            let sheen = shiftedContext(dx: -0.22 * scale, dy: -0.30 * scale)
            sheen.stroke(lettering, with: .color(.white.opacity(0.20)), style: strokeStyle(lw * 0.24))
        }
    }

    /// Signature pearl-lavender-blush capsule background from `brand/svg/alo-layered.svg` for `.pill`.
    static func drawPearlPillBackground(in context: inout GraphicsContext, rect: CGRect) {
        let shape = Path(roundedRect: rect, cornerRadius: rect.height / 2)
        let pearl = Gradient(colors: [
            Color(red: 0.980, green: 0.957, blue: 0.969),
            Color(red: 0.957, green: 0.937, blue: 0.973),
        ])
        context.fill(shape, with: .linearGradient(pearl, startPoint: CGPoint(x: rect.midX, y: rect.minY), endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
        let lav = Gradient(colors: [Color(red: 0.812, green: 0.812, blue: 0.988).opacity(0.85), Color(red: 0.812, green: 0.812, blue: 0.988).opacity(0)])
        context.fill(shape, with: .radialGradient(lav, center: CGPoint(x: rect.minX, y: rect.maxY), startRadius: 0, endRadius: rect.width * 0.75))
        let blush = Gradient(colors: [Color(red: 1.000, green: 0.851, blue: 0.843).opacity(0.85), Color(red: 1.000, green: 0.851, blue: 0.843).opacity(0)])
        context.fill(shape, with: .radialGradient(blush, center: CGPoint(x: rect.maxX, y: rect.minY), startRadius: 0, endRadius: rect.width * 0.72))
        context.stroke(shape, with: .color(.white.opacity(0.65)), lineWidth: 0.6)
    }
}

/// Pure SwiftUI vector rendering of the cursive `alo` curve logo across all 10 SVG themes.
struct YapAloCurveLogo: View {
    let style: YapAloWordmarkStyle
    let themeInk: Color
    let themeAccent: Color
    let height: CGFloat
    var isPrivateMode: Bool = false
    var isLocked: Bool = false

    var body: some View {
        Canvas { context, size in
            let inset: CGFloat = style == .neonPulse ? 3.0 : 1.2
            let drawRect = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
            YapAloCurveRenderer.draw(
                style: style,
                in: &context,
                bounds: drawRect,
                themeInk: themeInk,
                themeAccent: themeAccent,
                isPrivateMode: isPrivateMode,
                isLocked: isLocked
            )
        }
        .frame(width: height * YapAloCurvePaths.aspectRatio + (style == .neonPulse ? 6 : 2.4), height: height + (style == .neonPulse ? 6 : 2.4))
        .accessibilityLabel("alo")
    }
}

/// The top-left `alo` global menu mark on the keyboard bar, rendered with the 10 SVG curve themes.
struct YapAloWordmarkBadge: View {
    let style: YapAloWordmarkStyle
    let isOpen: Bool
    let isPrivateMode: Bool
    let isLocked: Bool
    let isQwerty: Bool
    let palette: YapKeyboardPalette
    let height: CGFloat

    static func width(for style: YapAloWordmarkStyle, isOpen: Bool) -> CGFloat {
        if isOpen { return 38 }
        switch style {
        case .pill: return 50
        case .neonPulse: return 48
        default: return 46
        }
    }

    private var themeAccent: Color {
        if isPrivateMode {
            return Color(uiColor: UIColor(YapKeyboardTheme.privateMode.action.fill))
        }
        if isLocked {
            return palette.secondaryLabel
        }
        return palette.returnTone?.fill ?? palette.micTone?.fill ?? palette.spaceTone?.fill ?? YapTheme.accent
    }

    var body: some View {
        Group {
            if isOpen {
                Image(systemName: isQwerty ? "keyboard" : "chevron.down")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(palette.label)
            } else {
                mark
            }
        }
        .frame(width: Self.width(for: style, isOpen: isOpen), height: height)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var mark: some View {
        if style == .pill {
            let pillHeight = min(26, height - 8)
            Canvas { context, size in
                let rect = CGRect(origin: .zero, size: size)
                if isPrivateMode {
                    context.fill(
                        Path(roundedRect: rect, cornerRadius: rect.height / 2),
                        with: .color(Color(uiColor: UIColor(YapKeyboardTheme.privateMode.action.fill)))
                    )
                } else {
                    YapAloCurveRenderer.drawPearlPillBackground(in: &context, rect: rect)
                }
                let logoRect = rect.insetBy(dx: 7.5, dy: 4.5)
                YapAloCurveRenderer.draw(
                    style: isPrivateMode ? .themeAdaptive : .wordmark,
                    in: &context,
                    bounds: logoRect,
                    themeInk: isPrivateMode ? Color(uiColor: UIColor(YapKeyboardTheme.privateMode.action.legend)) : palette.label,
                    themeAccent: isPrivateMode ? Color(uiColor: UIColor(YapKeyboardTheme.privateMode.action.legend)).opacity(0.88) : themeAccent,
                    isPrivateMode: false,
                    isLocked: isLocked
                )
            }
            .frame(width: 46, height: pillHeight)
            .shadow(color: Color(red: 0.165, green: 0.110, blue: 0.478).opacity(0.14), radius: 2, x: 0, y: 1)
            .overlay(alignment: .topTrailing) { statusDot }
        } else {
            YapAloCurveLogo(
                style: style,
                themeInk: palette.label,
                themeAccent: themeAccent,
                height: min(19.5, max(15, height * 0.48)),
                isPrivateMode: isPrivateMode,
                isLocked: isLocked
            )
            .overlay(alignment: .topTrailing) { statusDot }
        }
    }

    @ViewBuilder
    private var statusDot: some View {
        if isPrivateMode {
            Circle()
                .fill(Color(uiColor: UIColor(YapKeyboardTheme.privateMode.action.fill)))
                .frame(width: 5, height: 5)
                .offset(x: 3, y: -1)
        } else if isLocked {
            Image(systemName: "lock.fill")
                .font(.system(size: 7.5, weight: .bold))
                .foregroundStyle(palette.secondaryLabel)
                .offset(x: 4, y: -2)
        }
    }
}

/// The expanded global `alo` menu that opens from the top-left wordmark: recents,
/// Private Mode toggle (moved off the main bar), drawers and quick tools.
struct YapAloGlobalMenuView: View {
    @ObservedObject var model: YapKeyboardDrawerModel
    let tabs: [YapKeyboardDrawer]
    let logoStyle: YapAloWordmarkStyle
    let privacyState: YapKeyboardPrivacyState
    let palette: YapKeyboardPalette
    let feedback: YapKeyboardFeedbackController
    let isCompact: Bool
    let isPrivacyLocked: Bool
    let onInsert: (String) -> Void
    let onOpenDrawer: (YapKeyboardDrawer) -> Void
    let onTogglePrivateMode: () -> Void
    let onOpenSnippets: () -> Void
    let onOpenCatchUp: () -> Void
    let onLipRead: (() -> Void)?
    let onClose: () -> Void

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8), count: isCompact ? 5 : 4)
    }

    var body: some View {
        VStack(spacing: isCompact ? 6 : 10) {
            headerRow
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: isCompact ? 8 : 12) {
                    if !isPrivacyLocked {
                        recentsSection
                    }
                    destinationsSection
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
            .yapWithoutScrollEdgeEffect()
        }
        .padding(.top, isCompact ? 6 : 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("yap_keyboard_alo_menu")
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            YapAloWordmarkBadge(
                style: logoStyle,
                isOpen: false,
                isPrivateMode: privacyState == .privateMode,
                isLocked: privacyState.isKeyLocked,
                isQwerty: true,
                palette: palette,
                height: 30
            )
            .allowsHitTesting(false)

            Spacer(minLength: 4)

            privateModePill

            Button {
                feedback.keyDown(.modifier)
                onClose()
            } label: {
                Text("ABC")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(palette.label)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(Capsule().fill(palette.functionKey))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to Keyboard")
            .accessibilityIdentifier("yap_alo_menu_close")
        }
        .padding(.horizontal, 10)
    }

    private var privateModePill: some View {
        let isOn = privacyState == .privateMode
        let isDisabled = privacyState.isKeyLocked
        let violet = YapKeyboardTheme.privateMode.action
        let fillColor: Color = isOn
            ? Color(uiColor: UIColor(violet.fill))
            : palette.functionKey
        let inkColor: Color = isOn
            ? Color(uiColor: UIColor(violet.legend))
            : (isDisabled ? palette.secondaryLabel : palette.label)

        return Button {
            feedback.tap()
            onTogglePrivateMode()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isDisabled ? "lock.fill" : "eye.slash")
                    .font(.system(size: 12, weight: .semibold))
                Text(privatePillTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(inkColor)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(Capsule().fill(fillColor))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel("Private Mode")
        .accessibilityValue(isOn ? "On" : (isDisabled ? "Locked" : "Off"))
        .accessibilityHint(isDisabled ? "" : "While on, nothing you type or dictate is remembered")
        .accessibilityIdentifier("yap_alo_menu_private_mode")
    }

    private var privatePillTitle: String {
        switch privacyState {
        case .privateMode: return "Private On"
        case .normal: return "Private"
        case .privacyLocked: return "Locked"
        case .sensitiveField: return "Private Field"
        }
    }

    @ViewBuilder
    private var recentsSection: some View {
        let emojiRecents = model.menuRecents
        let clips = model.isPrivateMode ? [] : Array(model.clipboard.prefix(3))
        if !emojiRecents.isEmpty || !clips.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if !emojiRecents.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(emojiRecents, id: \.self) { emoji in
                                Button {
                                    feedback.tap()
                                    onInsert(emoji)
                                } label: {
                                    Text(emoji)
                                        .font(.system(size: 22))
                                        .frame(width: 36, height: 34)
                                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.key))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(emoji)
                            }
                        }
                    }
                    .yapWithoutScrollEdgeEffect()
                }
                if !clips.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(clips) { item in
                                Button {
                                    feedback.barTap()
                                    onInsert(item.text)
                                    onClose()
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "doc.on.clipboard")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(palette.secondaryLabel)
                                        Text(item.text.replacingOccurrences(of: "\n", with: " "))
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(palette.label)
                                            .lineLimit(1)
                                            .frame(maxWidth: 150, alignment: .leading)
                                    }
                                    .padding(.horizontal, 9)
                                    .frame(height: 30)
                                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.key))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Paste recent clip")
                            }
                        }
                    }
                    .yapWithoutScrollEdgeEffect()
                }
            }
        }
    }

    private var destinationsSection: some View {
        LazyVGrid(columns: gridColumns, spacing: 8) {
            ForEach(tabs) { drawer in
                menuTile(title: drawer.title, symbol: drawer.symbolName, id: drawer.rawValue) {
                    onOpenDrawer(drawer)
                }
            }
            if !isPrivacyLocked {
                menuTile(title: "Snippets", symbol: "text.badge.plus", id: "snippets") {
                    onOpenSnippets()
                }
                menuTile(title: "Catch-Up", symbol: "sparkles", id: "catch_up") {
                    onOpenCatchUp()
                }
            }
            if let onLipRead {
                menuTile(title: "Lip-Read", symbol: "mouth", id: "lip_read") {
                    onClose()
                    onLipRead()
                }
            }
        }
    }

    private func menuTile(title: String, symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button {
            feedback.tap()
            action()
        } label: {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: isCompact ? 16 : 18, weight: .medium))
                    .foregroundStyle(palette.label)
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.secondaryLabel)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .frame(height: isCompact ? 48 : 58)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(palette.key)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("yap_alo_menu_\(id)")
    }
}

/// Every key counts as it is pressed, and nothing is guessed.
struct YapExactLampView: View {
    let palette: YapKeyboardPalette
    let height: CGFloat

    var body: some View {
        Image(systemName: "scope")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(palette.secondaryLabel)
            .frame(width: 20, height: height)
            .accessibilityLabel("Exact Mode")
            .accessibilityIdentifier("yap_bar_exact_lamp")
    }
}

// MARK: - A row of chips

/// One line of small keycaps that scrolls sideways where it does not fit, with a way out at
/// its end.
struct YapBarChips: View {
    struct Chip: Identifiable {
        let id: String
        var title: String
        var symbol: String?
        var isOn = false
        let action: () -> Void
    }

    var heading: String?
    let chips: [Chip]
    var emptyText = ""
    let palette: YapKeyboardPalette
    let height: CGFloat
    let feedback: YapKeyboardFeedbackController
    var onClose: (() -> Void)?

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if let heading {
                        Text(heading)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryLabel)
                            .fixedSize()
                    }
                    if chips.isEmpty {
                        Text(emptyText)
                            .font(.system(size: 13))
                            .foregroundStyle(palette.secondaryLabel)
                            .fixedSize()
                    }
                    ForEach(chips) { chip in
                        Button {
                            feedback.tap()
                            chip.action()
                        } label: {
                            HStack(spacing: 4) {
                                if let symbol = chip.symbol {
                                    Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                                }
                                if !chip.title.isEmpty {
                                    Text(chip.title).font(.system(size: 14, weight: chip.isOn ? .semibold : .regular)).lineLimit(1)
                                }
                            }
                            .foregroundStyle(chip.isOn ? palette.activeCandidateLabel : palette.label)
                            .padding(.horizontal, 10)
                            .frame(minWidth: 34)
                            .frame(maxWidth: 220)
                            .frame(height: max(height - 14, 24))
                            .background(chip.isOn ? palette.activeCandidateFill : palette.functionKey, in: Capsule())
                            .frame(height: height)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(chip.title.isEmpty ? chip.id : chip.title)
                        .accessibilityAddTraits(chip.isOn ? .isSelected : [])
                        .accessibilityIdentifier("yap_bar_chip_\(chip.id)")
                    }
                }
                .padding(.horizontal, 8)
            }
            .yapWithoutScrollEdgeEffect()
            if let onClose {
                Button {
                    feedback.tap()
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.secondaryLabel)
                        .frame(width: 32, height: height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("yap_bar_panel_close")
            }
        }
        .frame(height: height)
    }
}

// MARK: - The proof strip

/// A dictation that waits: flick it down to insert it and left to throw it away, and tap a
/// word for what else it may have been.
struct YapProofStripView: View {
    @ObservedObject var studio: YapKeyboardStudio
    let palette: YapKeyboardPalette
    let height: CGFloat
    let feedback: YapKeyboardFeedbackController

    @State private var pull: CGSize = .zero

    private var replacing: Int? {
        if case .replacing(let word) = studio.proof.state { return word }
        return nil
    }

    var body: some View {
        HStack(spacing: 0) {
            if let replacing {
                YapBarChips(
                    chips: studio.replacements(for: replacing).map { text in
                        .init(id: text, title: text) { studio.replaceProofWord(with: text) }
                    },
                    emptyText: "No other guesses", palette: palette, height: height, feedback: feedback,
                    onClose: { studio.tapProofWord(replacing) }
                )
            } else {
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(studio.proof.words) { word in
                                Text(word.text)
                                    .font(.system(size: 15))
                                    .foregroundStyle(palette.label)
                                    .frame(height: height)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        feedback.tap()
                                        studio.tapProofWord(word.id)
                                    }
                                    .accessibilityAddTraits(.isButton)
                                    .id(word.id)
                            }
                        }
                        .padding(.horizontal, 10)
                    }
                    .onChange(of: studio.proof.words.count, initial: true) { _, count in
                        // The end of it: the newest words are the ones to check.
                        reader.scrollTo(count - 1, anchor: .trailing)
                    }
                }
                .yapWithoutScrollEdgeEffect()
                .offset(x: min(pull.width, 0) * 0.3, y: max(pull.height, 0) * 0.3)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 10)
                        .onChanged { value in
                            // Along the strip it scrolls; only down is followed.
                            pull = value.translation.height > abs(value.translation.width) ? value.translation : .zero
                        }
                        .onEnded { value in
                            pull = .zero
                            guard value.translation.height > abs(value.translation.width) else { return }
                            feedback.barTap()
                            studio.flickProof(dx: value.translation.width, dy: value.translation.height)
                        }
                )
                button("trash", "Discard", "yap_bar_proof_discard") { studio.discardProof() }
                    // The flick to the left starts here: the words themselves scroll that way.
                    .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded { value in
                        studio.flickProof(dx: value.translation.width, dy: value.translation.height)
                    })
                button("arrow.down.to.line", "Insert", "yap_bar_proof_insert") { studio.insertProof() }
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("yap_bar_proof")
    }

    private func button(_ symbol: String, _ title: String, _ identifier: String, _ action: @escaping () -> Void) -> some View {
        Button {
            feedback.tap()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(palette.label)
                .frame(width: 36, height: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }
}

// MARK: - Names

extension YapSelectionPill {
    var title: String {
        switch self {
        case .cut: return "Cut"
        case .copy: return "Copy"
        case .cycleCase: return "Case"
        case .bold: return "Bold"
        case .inlineCode: return "Code"
        case .quote: return "Quote"
        case .bulletList: return "Bullets"
        case .checklist: return "Checklist"
        case .cleanLinks: return "Clean Links"
        case .speakEdit: return "Speak"
        }
    }

    var symbolName: String {
        switch self {
        case .cut: return "scissors"
        case .copy: return "doc.on.doc"
        case .cycleCase: return "textformat"
        case .bold: return "bold"
        case .inlineCode: return "chevron.left.forwardslash.chevron.right"
        case .quote: return "quote.opening"
        case .bulletList: return "list.bullet"
        case .checklist: return "checklist"
        case .cleanLinks: return "link"
        case .speakEdit: return "mic"
        }
    }
}

extension UIScrollView {
    /// The same for UIKit: from iOS 26 on the system blurs what is near the edges of a scroll view,
    /// and on a strip as low as the bar that is all of it.
    func yapHideScrollEdgeEffects() {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            for effect in [topEdgeEffect, bottomEdgeEffect, leftEdgeEffect, rightEdgeEffect] { effect.isHidden = true }
        }
        #endif
    }
}

extension View {
    /// Prevents iOS 26+ Liquid Glass scroll-edge blur from covering what scrolls in the keyboard:
    /// the strips on the bar (44 pt tall) and the lists in the drawers.
    @ViewBuilder
    func yapWithoutScrollEdgeEffect() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectHidden(true, for: .all)
        } else {
            self
        }
        #else
        self
        #endif
    }
}
