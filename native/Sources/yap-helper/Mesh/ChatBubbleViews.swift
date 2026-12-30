import AppKit
import SwiftUI

/// Yours is the blue of alo with white words, theirs is paper. The two ticks of a message that was read are told by their shape.
enum ChatInk {
    static func mine(_ scheme: ColorScheme) -> Color { Color(red: 21 / 255, green: 97 / 255, blue: 254 / 255) }
    static func mineText(_ scheme: ColorScheme) -> Color { .white }
    static func quiet(_ isMine: Bool, _ scheme: ColorScheme) -> Color {
        isMine ? .white.opacity(0.97) : Color(white: scheme == .dark ? 0.71 : 0.37)
    }
    static let ochre = Color(nsColor: NSColor(name: nil) {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(red: 0.847, green: 0.690, blue: 0.416, alpha: 1)
            : NSColor(red: 0.604, green: 0.443, blue: 0.188, alpha: 1)
    })
    /// Times, lengths and counts: the face of everything else, with figures that are all as wide as each other. The
    /// codes that two people compare keep the typewriter face.
    static let figures = Font.system(size: ChatStateGlyph.size).monospacedDigit()
    static let emoji: [(emoji: String, name: String)] = [
        ("❤️", "Heart"), ("👍", "Thumbs Up"), ("😂", "Laughing"), ("😮", "Surprised"), ("😢", "Sad"), ("🙏", "Thank You")
    ]
}

extension View {
    /// Liquid Glass where there is any. Before that, and with Reduce Transparency, a card with a hairline.
    func chatGlass<S: InsettableShape>(in shape: S) -> some View { modifier(ChatGlass(shape: shape)) }
}

private struct ChatGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if !reduceTransparency, #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            card(content)
        }
        #else
        card(content)
        #endif
    }

    private func card(_ content: Content) -> some View {
        content.background(shape.fill(Surface.card(scheme))).overlay(shape.strokeBorder(Surface.hairline(scheme), lineWidth: 0.5))
    }
}

/// As wide as what is in it, and never wider than `maxWidth`. A frame with a largest width takes all of it: the two
/// buttons beside "helo" would stand a hand away from it.
struct ChatHug: Layout {
    let maxWidth: CGFloat

    private func offer(_ proposal: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(width: min(proposal.width ?? maxWidth, maxWidth), height: proposal.height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(offer(proposal)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: offer(ProposedViewSize(bounds.size)))
    }
}

/// A bubble as Messages draws it: round all the way, and the last of those that one person sent one after the other
/// has a tail at the foot, on the sender's side. The tail is drawn beyond its frame, so every bubble of a burst
/// stands on the same line, with or without one.
struct ChatBubbleShape: InsettableShape {
    let isMine: Bool
    let isFirst: Bool
    let isLast: Bool
    var inset: CGFloat = 0

    static let radius: CGFloat = 15
    static let tail: CGFloat = 4

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: inset, dy: inset)
        let radius = min(Self.radius - inset, box.height / 2, box.width / 2)
        let joined = min(radius, 7)
        if !isLast {
            let top = isFirst ? radius : joined
            return UnevenRoundedRectangle(cornerRadii: .init(
                topLeading: isMine ? radius : top, bottomLeading: isMine ? radius : joined,
                bottomTrailing: isMine ? joined : radius, topTrailing: isMine ? top : radius)).path(in: box)
        }
        guard box.height >= 24 else { return Path(roundedRect: box, cornerRadius: radius, style: .continuous) }
        // Drawn for a tail at the right, and turned over for one at the left.
        let (w, h) = (box.width, box.height), tail = Self.tail
        var path = Path()
        path.move(to: CGPoint(x: radius, y: 0))
        let top = isFirst ? radius : joined
        path.addLine(to: CGPoint(x: w - top, y: 0))
        path.addArc(tangent1End: CGPoint(x: w, y: 0), tangent2End: CGPoint(x: w, y: top), radius: top)
        path.addLine(to: CGPoint(x: w, y: h - 9))
        // Down the side, out to the tip, and back under the bubble.
        path.addCurve(to: CGPoint(x: w + tail, y: h), control1: CGPoint(x: w, y: h - 3.5), control2: CGPoint(x: w + tail * 0.4, y: h - 0.5))
        path.addCurve(to: CGPoint(x: w - 7.5, y: h - 3), control1: CGPoint(x: w - 1, y: h + 0.3), control2: CGPoint(x: w - 4.5, y: h - 1))
        path.addCurve(to: CGPoint(x: w - radius - 2, y: h), control1: CGPoint(x: w - 10, y: h - 1), control2: CGPoint(x: w - radius + 2, y: h))
        path.addLine(to: CGPoint(x: radius, y: h))
        path.addArc(tangent1End: CGPoint(x: 0, y: h), tangent2End: CGPoint(x: 0, y: h - radius), radius: radius)
        path.addLine(to: CGPoint(x: 0, y: radius))
        path.addArc(tangent1End: CGPoint(x: 0, y: 0), tangent2End: CGPoint(x: radius, y: 0), radius: radius)
        path.closeSubpath()
        let turned = isMine ? CGAffineTransform.identity : CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -w, y: 0)
        return path.applying(turned.concatenating(CGAffineTransform(translationX: box.minX, y: box.minY)))
    }

    func inset(by amount: CGFloat) -> ChatBubbleShape {
        var shape = self
        shape.inset += amount
        return shape
    }
}

/// The clock, the tick or the two ticks of `YapMeshTicks`, as high as `rect` and drawn from its leading edge.
struct ChatTicks: Shape {
    let state: YapMeshDeliveryState

    func path(in rect: CGRect) -> Path {
        let unit = rect.height / YapMeshTicks.height
        func place(_ point: YapMeshTicks.Point) -> CGPoint { CGPoint(x: rect.minX + point.x * unit, y: rect.minY + point.y * unit) }
        var path = Path()
        if let face = YapMeshTicks.circle(state) {
            let middle = place(face.center), radius = face.radius * unit
            path.addEllipse(in: CGRect(x: middle.x - radius, y: middle.y - radius, width: radius * 2, height: radius * 2))
        }
        for line in YapMeshTicks.lines(state) { path.addLines(line.map(place)) }
        return path
    }
}

/// Waiting, delivered, read or not sent: told by its shape. Two ticks mean read.
/// It is as wide for each of them, so the time beside it stays where it is.
struct ChatStateGlyph: View {
    let state: YapMeshDeliveryState
    /// Beside the time of a message. Otherwise in a row of the list, on the window, where the orange of a bubble is
    /// under 3 to 1 in Light.
    var isInBubble = false
    /// What the pointer is told over it, when a click does something.
    var hint: String?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Of the time beside it.
    static let size: CGFloat = 10.5

    private var read: Color {
        if isInBubble || contrast == .increased { return isInBubble ? ChatInk.mineText(scheme) : Palette.ink(scheme) }
        return scheme == .dark ? Color(red: 0.271, green: 0.557, blue: 1.0) : Color(red: 0.059, green: 0.306, blue: 0.847)
    }

    var body: some View {
        let unit = Self.size / YapMeshTicks.height, line = StrokeStyle(lineWidth: YapMeshTicks.stroke * unit, lineCap: .round, lineJoin: .round)
        Group {
            switch state {
            case .notSent: Image(systemName: YapMeshWords.state(state).symbol).font(.system(size: Self.size, weight: .semibold)).foregroundStyle(isInBubble ? Color.white : ChatInk.ochre)
            case .read: ChatTicks(state: state).stroke(read, style: line)
            default: ChatTicks(state: state).stroke(style: line)
            }
        }
        .frame(width: YapMeshTicks.width * unit, height: Self.size)
        .help(hint ?? YapMeshWords.state(state).word)
        .accessibilityElement()
        .accessibilityLabel(YapMeshWords.state(state).word)
    }
}

struct ChatWaveform: View {
    let bars: [UInt8]
    let progress: Double
    let filled: Color
    let rest: Color

    var body: some View {
        Canvas { context, size in
            guard !bars.isEmpty else { return }
            let step = size.width / CGFloat(bars.count), width = max(1.5, step * 0.58)
            for (index, bar) in bars.enumerated() {
                let height = max(width, CGFloat(bar) / CGFloat(YapMeshWaveform.steps) * size.height)
                let rect = CGRect(x: CGFloat(index) * step, y: (size.height - height) / 2, width: width, height: height)
                let isHeard = progress > 0 && Double(index) + 0.5 <= progress * Double(bars.count)
                context.fill(Path(roundedRect: rect, cornerRadius: width / 2), with: .color(isHeard ? filled : rest))
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}

/// What a bubble does when it is pressed, and whom it asks. Nothing of it is looked at to tell whether the bubble is
/// to be drawn again: none of them is observed here.
struct ChatBubbleDoing {
    let thread: ChatThreadModel
    let model: ChatsModel
    let player: ChatPlayer
    var open: (YapMeshMessage) -> Void = { _ in }
}

/// One message on the Mac. There is nothing here to save or share what somebody else sent.
///
/// It is what it is given, and is drawn again only when that is something else: not with a key in the field, and not
/// ten times a second while a note plays.
struct ChatBubble: View, Equatable {
    let message: YapMeshMessage
    let name: String
    let isFirst: Bool
    let isLast: Bool
    let maxWidth: CGFloat
    /// The colour of whoever the chat is with, beside what of theirs is quoted.
    let tint: Color
    /// Whoever sent it is in reach.
    var isNear = false
    let doing: ChatBubbleDoing
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isLong = false
    /// It has been on the page for a moment: a reaction that comes now is new.
    @State private var isSettled = false
    /// Tracks `ChatsModel.keptRevision` so photo Save → Show in Finder flips immediately.
    @State private var kept = 0

    static func == (a: ChatBubble, b: ChatBubble) -> Bool {
        a.message == b.message && a.name == b.name && a.isFirst == b.isFirst && a.isLast == b.isLast && a.maxWidth == b.maxWidth
            && a.tint == b.tint && a.isNear == b.isNear
    }

    private var thread: ChatThreadModel { doing.thread }
    private var model: ChatsModel { doing.model }
    private var isMine: Bool { message.isMine }
    private var ink: Color { isMine ? ChatInk.mineText(scheme) : Palette.ink(scheme) }
    private var quiet: Color { ChatInk.quiet(isMine, scheme) }

    private var shape: ChatBubbleShape { ChatBubbleShape(isMine: isMine, isFirst: isFirst, isLast: isLast) }

    private var isRemoved: Bool { if case .removed = message.body { return true } else { return false } }

    var body: some View {
        VStack(alignment: isMine ? .trailing : .leading, spacing: 3) {
            if isFirst, !isMine, !message.authorName.isEmpty { Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 10) }
            ChatHug(maxWidth: maxWidth) {
                content.foregroundStyle(ink)
                    .background(shape.fill(isRemoved ? Surface.stage(scheme) : isMine ? ChatInk.mine(scheme) : Surface.card(scheme)))
                    .clipShape(shape)
                    .overlay { if !isMine { shape.strokeBorder(Surface.hairline(scheme), lineWidth: 0.5) } }
            }
            if !message.reactions.isEmpty { reactions }
        }
        .onAppear { DispatchQueue.main.async { isSettled = true } }
        .onReceive(model.$keptRevision.dropFirst()) { if $0 != kept { kept = $0 } }
    }

    @ViewBuilder private var content: some View {
        switch message.body {
        case .text(let text):
            YapMeshColumn(spacing: 5) {
                if let quote = message.quote { quoted(quote) }
                YapMeshMessageText(text, mine: isMine, isLocked: { thread.isLockedNow }, copy: { thread.copy(message, code: $0) }) { footer }
            }
            .padding(.horizontal, 11).padding(.vertical, 6)
        case .media(let media):
            if media.attachment.kind == .photo { photo(media) } else if media.attachment.kind.isFile {
                padded {
                    ChatFileCard(message: message, media: media, name: name, ink: ink, quiet: quiet, thread: thread, model: model, onOpen: doing.open)
                    strip(media)
                }
                .frame(width: min(maxWidth, 310))
            } else { padded { sound(media) } }
        case .event(let event): padded { stub(YapMeshWords.line(event, isMine: isMine, name: name)) }
        case .removed(let why, let kind):
            padded { stub(YapMeshWords.stub(why, kind, isMine: isMine, name: name)) }
        case .unsupported: padded { stub("Update alo to see this.") }
        }
    }

    private func stub(_ text: String) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 8) {
            Text(text).font(.system(size: 12.5)).italic()
            Text(YapMeshWords.time(message.date)).font(footerFont)
        }
        .foregroundStyle(ChatInk.quiet(false, scheme))
    }

    private func padded<Inner: View>(@ViewBuilder _ inner: () -> Inner) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let quote = message.quote { quoted(quote) }
            inner()
        }
        .padding(.horizontal, 11).padding(.vertical, 6)
    }

    private func other(_ quote: YapMeshQuote) -> String { quote.authorName.isEmpty ? name : quote.authorName }

    private func quoted(_ quote: YapMeshQuote) -> some View {
        HStack(spacing: 6) {
            Rectangle().fill(isMine || quote.isMine ? ink : tint).frame(width: 2)
            VStack(alignment: .leading, spacing: 1) {
                Text(quote.isMine ? "You" : other(quote)).font(.system(size: 11, weight: .semibold))
                Text(quote.body.map { YapMeshWords.line($0, isMine: quote.isMine, name: other(quote)).text } ?? "Message not available")
                    .font(.system(size: 11)).foregroundStyle(quiet).lineLimit(1)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The face of everything else, with figures that are all as wide as each other.
    private var footerFont: Font { ChatInk.figures }
    private var footerText: String { (message.editedAt == nil ? "" : "edited ") + YapMeshWords.time(message.date) }
    private var footer: some View {
        HStack(spacing: 3) {
            Text(footerText).font(footerFont)
            if let state = message.state {
                if case .notSent = state {
                    // A click says why, and puts the words back into the field to go again.
                    Button { thread.again(message, name: name) } label: {
                        ChatStateGlyph(state: state, isInBubble: true, hint: "Not sent. Click to see why.").padding(5).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).padding(-5)
                    .accessibilityHint("Says why, and puts it back in the field")
                } else { ChatStateGlyph(state: state, isInBubble: true) }
            }
        }
        .foregroundStyle(quiet).fixedSize()
    }

    // MARK: Voice, moments and clips

    @ViewBuilder private func sound(_ media: YapMeshMedia) -> some View {
        let attachment = media.attachment, from = attachment.attribution
        VStack(alignment: .leading, spacing: 6) {
            if attachment.kind != .voice {
                HStack(spacing: 8) {
                    Image(systemName: YapMeshWords.symbol(attachment.kind)).font(.system(size: 13, weight: .medium)).frame(width: 30, height: 30)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint.opacity(0.28)))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(from.title.isEmpty ? YapMeshWords.moment(from.time) : from.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(2)
                        Text("\(YapMeshWords.clock(attachment.duration)) · \(from.voices) voice\(from.voices == 1 ? "" : "s")")
                            .font(footerFont).foregroundStyle(quiet)
                    }
                }
            }
            if attachment.bytes > 0 { ChatSoundBar(message: message, media: media, ink: ink, quiet: quiet, thread: thread, player: doing.player) }
            if let transcript = media.transcript, !transcript.lines.isEmpty {
                Button { isLong.toggle() } label: {
                    lines(transcript, media).font(.system(size: 12)).lineLimit(isLong ? nil : 2).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else if attachment.kind == .voice, !isMine, media.standing == .here {
                Button("Transcribe") { thread.transcribe(message) }.buttonStyle(QuietButtonStyle())
            }
            if !media.caption.isEmpty { Text(media.caption).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true) }
            strip(media)
        }
        .frame(width: min(maxWidth - 20, 290), alignment: .leading)
    }

    private func lines(_ transcript: YapMeshAttachment.Transcript, _ media: YapMeshMedia) -> Text {
        let names = media.attachment.attribution.names, isTold = media.attachment.kind != .voice
        return transcript.lines.enumerated().reduce(Text("")) { text, one in
            let start = Text(one.offset == 0 ? "" : isTold ? "\n" : " ")
            guard isTold, let voice = one.element.voice else { return text + start + Text(one.element.text) }
            let name = names.indices.contains(voice) && !names[voice].isEmpty ? names[voice] : "Voice \(voice + 1)"
            return text + start + Text("\(name) ").fontWeight(.semibold) + Text(one.element.text)
        }
    }

    @ViewBuilder private func strip(_ media: YapMeshMedia) -> some View {
        // Only what runs out has something to count down.
        if media.attachment.expires == nil { strip(media, now: Date()) } else {
            TimelineView(.everyMinute) { strip(media, now: $0.date) }
        }
    }

    private func strip(_ media: YapMeshMedia, now: Date) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 8) {
            Text(YapMeshWords.strip(media.attachment, isMine: isMine, name: name, now: now))
                .font(.system(size: 10.5)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            footer
        }
        .foregroundStyle(quiet)
    }

    // MARK: Photo

    private func photo(_ media: YapMeshMedia) -> some View {
        let attachment = media.attachment
        let ratio = attachment.width > 0 && attachment.height > 0 ? min(max(CGFloat(attachment.width) / CGFloat(attachment.height), 0.7), 2) : 1
        let width = min(maxWidth, 300)
        return VStack(alignment: .leading, spacing: 0) {
            if let quote = message.quote { quoted(quote).padding(.horizontal, 10).padding(.top, 6) }
            Button { guard !thread.isLockedNow else { return }; media.standing == .asks ? thread.attempt { try await $0.fetch(message.id) } : doing.open(message) } label: {
                ChatPicture(message: message, media: media, model: model).frame(width: width, height: width / ratio).clipped().contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 5) {
                if !media.caption.isEmpty { Text(media.caption).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true) }
                if media.standing == .here, MeshKeeper.mayKeep(message) != nil {
                    HStack(spacing: 6) {
                        Button("Add to My Ambient") { model.addToAmbient(message, from: name) }
                        if model.savedFile(for: message.id) != nil {
                            Button("Show in Finder") { model.revealInFinder(message) }
                        } else {
                            Button("Save") { model.saveToDownloads(message) }
                        }
                    }
                    .buttonStyle(QuietButtonStyle())
                    .contextMenu {
                        Button("Save As…") { model.download(message) }
                    }
                }
                strip(media)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
        }
        .frame(width: width)
    }

    private var reactions: some View {
        HStack(spacing: 4) {
            ForEach(Dictionary(grouping: message.reactions, by: \.emoji).sorted { $0.key < $1.key }, id: \.key) { emoji, all in
                ChatReactionChip(emoji: emoji, count: all.count, isMine: all.contains(where: \.isMine), isNew: isSettled) { if !thread.isLockedNow { thread.react(message, emoji) } }
            }
        }
        .padding(.horizontal, 4)
    }
}

/// One reaction and how many gave it. It pops when it comes, and when another one gives or takes it.
private struct ChatReactionChip: View {
    let emoji: String
    let count: Int
    let isMine: Bool
    /// It came to a message that was on the page already, and not with it.
    let isNew: Bool
    let press: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pops = 0

    var body: some View {
        Button(action: press) {
            Text(count > 1 ? "\(emoji) \(count)" : emoji).font(.system(size: 12).monospacedDigit()).padding(.horizontal, 7).padding(.vertical, 2)
                .background(Capsule().fill(Surface.card(scheme)))
                .overlay(Capsule().strokeBorder(isMine ? Palette.ink(scheme) : Surface.hairline(scheme), lineWidth: 0.75))
                .phaseAnimator([false, true], trigger: "\(count)\(isMine)\(pops)") { chip, isBig in
                    chip.scaleEffect(isBig && !reduceMotion ? 1.25 : 1)
                } animation: { _ in .spring(duration: 0.25, bounce: 0.45) }
        }
        .buttonStyle(.plain)
        .onAppear { if isNew { pops += 1 } }
    }
}

/// Draws again with every tenth of a second of what plays. Whatever does not play is given a clock that stands still.
struct ChatPlayhead<Content: View>: View {
    @ObservedObject var clock: ChatPlayerClock
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}

/// Play, the waveform, how long it is, and a dot until it was heard.
struct ChatSoundBar: View {
    let message: YapMeshMessage
    let media: YapMeshMedia
    let ink: Color
    let quiet: Color
    let thread: ChatThreadModel
    /// Which one plays, whether it does, and how fast: each changes with a click. How far it is, is the clock's.
    @ObservedObject var player: ChatPlayer

    var body: some View {
        let isCurrent = player.current == message.id
        return HStack(spacing: 7) {
            Button { thread.press(message) } label: {
                Image(systemName: media.standing == .here ? isCurrent && player.isPlaying ? "pause.fill" : "play.fill"
                    : media.standing == .asks ? "arrow.down.circle" : "clock")
                    .font(.system(size: 13, weight: .semibold)).frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            ChatPlayhead(clock: player.clock(of: message.id)) {
                ChatWaveform(
                    bars: media.attachment.waveform.isEmpty ? Array(repeating: 6, count: YapMeshWaveform.bars) : media.attachment.waveform,
                    progress: player.progress(of: message.id), filled: ink, rest: quiet.opacity(0.75))
            }
            .frame(height: 22)
            .overlay {
                GeometryReader { place in
                    Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged {
                        player.seek(message.id, to: $0.location.x / max(1, place.size.width))
                    })
                }
            }
            if isCurrent, player.isPlaying {
                Button(player.rate == 1.5 ? "1.5×" : "\(Int(player.rate))×") { player.nextRate() }.buttonStyle(.plain).font(ChatInk.figures)
            } else {
                ChatPlayhead(clock: player.clock(of: message.id)) {
                    Text(YapMeshWords.clock(isCurrent ? player.position : media.attachment.duration)).font(ChatInk.figures).foregroundStyle(quiet)
                }
            }
            if !media.isPlayed { Circle().fill(ink).frame(width: 6, height: 6) }
        }
    }
}

/// The small picture from the message until the whole one is here.
struct ChatPicture: View {
    let message: YapMeshMessage
    let media: YapMeshMedia
    let model: ChatsModel
    var isWhole = false
    @State private var picture: NSImage?

    var body: some View {
        ZStack {
            Color.primary.opacity(isWhole ? 0 : 0.05)
            if let image = picture ?? model.thumbnail(for: media.attachment) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: isWhole ? .fit : .fill)
                    .blur(radius: picture == nil && media.standing != .here ? 5 : 0)
            }
            if media.standing != .here {
                Image(systemName: media.standing == .asks ? "arrow.down" : "clock").font(.system(size: 14, weight: .semibold))
                    .frame(width: 34, height: 34).background(.regularMaterial, in: Circle())
            }
        }
        .task(id: media.standing == .here) { if media.standing == .here { picture = await model.picture(message) } }
    }
}

/// Lines under each other, as wide as the widest of them and no wider: what ends with a `Spacer` is given that width
/// and does not ask for more. The time stands at the edge of the bubble, and short words stay at the other one.
struct YapMeshColumn: Layout {
    var spacing: CGFloat = 0
    /// Takes all of the width that it is offered.
    var fills = false

    private func width(_ proposal: ProposedViewSize, _ subviews: Subviews) -> CGFloat {
        let limit = proposal.width ?? .infinity
        if fills, limit.isFinite { return limit }
        return subviews.map { one in
            // The half point is for what a padding in between rounds off.
            let wanted = one.sizeThatFits(.unspecified).width + 0.5
            return wanted <= limit ? wanted : min(limit, one.sizeThatFits(ProposedViewSize(width: limit, height: nil)).width)
        }.max() ?? 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = width(proposal, subviews), offer = ProposedViewSize(width: width, height: nil)
        return CGSize(width: width, height: subviews.map { $0.sizeThatFits(offer).height }.reduce(0, +) + spacing * CGFloat(max(0, subviews.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let offer = ProposedViewSize(width: bounds.width, height: nil)
        var y = bounds.minY
        for one in subviews {
            one.place(at: CGPoint(x: bounds.minX, y: y), proposal: offer)
            y += one.sizeThatFits(offer).height + spacing
        }
    }
}

/// The words of a message, inside of a `YapMeshColumn`. A single line has the time beside it, and everything else has
/// it on a line of its own, where nothing can run into it.
struct YapMeshMessageText<Footer: View>: View {
    private let rich: YapMeshRichText
    private let mine: Bool
    private let isLocked: () -> Bool
    /// Whether it was copied: not under the lock.
    private let copy: (String) -> Bool
    private let footer: Footer
    @Environment(\.colorScheme) private var scheme

    init(_ source: String, mine: Bool, isLocked: @escaping () -> Bool, copy: @escaping (String) -> Bool, @ViewBuilder footer: () -> Footer) {
        rich = YapMeshRichText.cached(source)
        self.mine = mine
        self.isLocked = isLocked
        self.copy = copy
        self.footer = footer()
    }

    private var linkColor: Color {
        if mine { return .white }
        return scheme == .dark ? Color(red: 0.53, green: 0.75, blue: 1) : Color(red: 0.05, green: 0.27, blue: 0.74)
    }

    var body: some View {
        Group {
            if rich.blocks.count == 1, let block = rich.blocks.first, block.kind == .paragraph,
               !rich.isJumboEmoji, !block.text.contains(where: \.isNewline) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .lastTextBaseline, spacing: 0) {
                        inline(block).fixedSize()
                        Spacer(minLength: 10)
                        footer
                    }
                    stacked
                }
            } else { stacked }
        }
        .fixedSize(horizontal: false, vertical: true)
        .tint(linkColor)
        .modifier(YapMeshSelectable(isOn: rich.links.isEmpty))
        .environment(\.openURL, OpenURLAction { url in
            guard YapMeshRichText.canOpen(url, isLocked: isLocked) else { return .discarded }
            return .systemAction
        })
    }

    private var stacked: some View {
        YapMeshColumn(spacing: 3) {
            if rich.isJumboEmoji {
                Text(verbatim: rich.plainText.trimmingCharacters(in: .whitespacesAndNewlines)).font(.system(size: 40))
            } else {
                YapMeshColumn {
                    ForEach(rich.blocks.indices, id: \.self) { i in
                        blockView(rich.blocks[i]).padding(.top, i == 0 ? 0 : isItem(i) && isItem(i - 1) ? 3 : 7)
                    }
                }
            }
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                footer
            }
        }
    }

    private func isItem(_ index: Int) -> Bool { if case .item = rich.blocks[index].kind { return true } else { return false } }

    @ViewBuilder private func blockView(_ block: YapMeshRichText.Block) -> some View {
        switch block.kind {
        case .paragraph: inline(block)
        case .heading(let level):
            inline(block, font: .system(level == 1 ? .title3 : level == 2 ? .headline : .body).weight(.semibold))
                .accessibilityAddTraits(.isHeader)
        case .quote:
            inline(block).padding(.leading, 10)
                .overlay(alignment: .leading) { Capsule().fill(linkColor.opacity(0.75)).frame(width: 3) }
        case .item(let marker, let depth):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: marker).monospacedDigit().fixedSize().frame(minWidth: 14, alignment: .trailing)
                inline(block)
            }
            .padding(.leading, CGFloat(depth) * 14)
        case .code(let language):
            YapMeshCodeBlock(text: block.text, language: language, fill: codeFill, edge: linkColor.opacity(0.18), copy: { !isLocked() && copy($0) })
        }
    }

    /// Under code. Darker than the blue of one's own bubble, where anything lighter takes white words under 4.5 to 1.
    private var codeFill: Color { mine ? .black.opacity(0.2) : linkColor.opacity(scheme == .dark ? 0.12 : 0.08) }

    private func inline(_ block: YapMeshRichText.Block, font: Font = .body) -> Text {
        var value = AttributedString()
        for run in block.runs {
            let code = run.style.contains(.code)
            var part = AttributedString(run.text)
            var face = code ? Font.system(.callout, design: .monospaced) : font
            if run.style.contains(.bold) { face = face.bold() }
            if run.style.contains(.italic) { face = face.italic() }
            part.font = face
            if run.style.contains(.strike) { part.strikethroughStyle = .single }
            #if os(iOS)
            if code {
                // A little room at the ends, in the face of the words: in that of the code it is as wide as a letter.
                // No line ends at it. Not on the Mac, where a part can be selected and copied, and is then what was written.
                var room = AttributedString("\u{202F}")
                room.font = font
                part = room + part + room
            }
            #endif
            if code { part.backgroundColor = codeFill }
            if let url = run.link {
                part.link = url
                part.foregroundColor = linkColor
                part.underlineStyle = .single
            }
            value += part
        }
        return Text(value)
    }
}

/// On the Mac a part of a message can be selected. Not where there is an address in it: selected text is AppKit's, and
/// nothing shows that a click on an address in it asks about the lock first.
private struct YapMeshSelectable: ViewModifier {
    let isOn: Bool

    @ViewBuilder func body(content: Content) -> some View {
        #if os(macOS)
        if isOn { content.textSelection(.enabled) } else { content }
        #else
        content
        #endif
    }
}

/// Code as it was written, on a surface of its own. Long lines go on below: nothing is cut off, and nothing has to be
/// scrolled sideways inside of a page that scrolls.
private struct YapMeshCodeBlock: View {
    let text: String
    let language: String?
    let fill: Color
    let edge: Color
    let copy: (String) -> Bool
    /// One more with each time it was copied. The button says so for a moment.
    @State private var copies = 0
    @State private var isCopied = false

    var body: some View {
        YapMeshColumn(spacing: 4, fills: true) {
            HStack(spacing: 0) {
                if let language {
                    Text(verbatim: language).font(.caption.monospaced().weight(.medium)).lineLimit(1).opacity(0.85)
                }
                Spacer(minLength: 16)
                Button {
                    guard copy(text) else { return }
                    isCopied = true
                    copies += 1
                } label: {
                    // As wide with either word.
                    ZStack(alignment: .trailing) {
                        Label("Copied", systemImage: "checkmark").opacity(isCopied ? 1 : 0)
                        Label("Copy", systemImage: "doc.on.doc").opacity(isCopied ? 0 : 1)
                    }
                    .font(.caption.weight(.semibold))
                    #if os(iOS)
                    .frame(minWidth: 44, minHeight: 44)
                    #else
                    .frame(minHeight: 22)
                    #endif
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).fixedSize()
                #if os(iOS)
                // As much as a thumb needs, without the room for it.
                .padding(.vertical, -10)
                #endif
                .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton).accessibilityLabel(isCopied ? "Copied" : "Copy code")
            }
            Text(verbatim: text).font(.system(.callout, design: .monospaced)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 9)
        .background(fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(edge, lineWidth: 0.5))
        .animation(.easeOut(duration: 0.15), value: isCopied)
        .task(id: copies) {
            guard isCopied else { return }
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled { isCopied = false }
        }
    }
}
