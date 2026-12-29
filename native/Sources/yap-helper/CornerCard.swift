import AppKit
import SwiftUI

/// A small card in the bottom right corner. It never takes the keyboard from the app in front, waits
/// while the pointer is on it, and goes by itself.
final class CornerCard {
    private let size: CGSize
    private var panel: NSPanel?
    private var watch: Timer?
    private var remaining: TimeInterval = 0
    private var isHovered = false
    private var mayStay: () -> Bool = { false }

    init(size: CGSize) { self.size = size }

    var isShowing: Bool { panel?.isVisible == true }

    /// `mayStay` is asked right before the content goes in, again right before the card is seen, and
    /// then twice a second.
    func show<Content: View>(_ content: Content, for patience: TimeInterval, while mayStay: @escaping () -> Bool) {
        let panel = panel ?? makePanel()
        self.panel = panel
        self.mayStay = mayStay
        remaining = patience
        isHovered = false
        guard mayStay() else { return hide() }
        let host = ClickThroughHostingView(rootView: content.onHover { [weak self] in self?.isHovered = $0 })
        host.sizingOptions = []
        panel.contentView = host
        place(panel)
        guard mayStay() else { return hide() }
        panel.orderFrontRegardless()
        watch?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick(0.5) }
        RunLoop.main.add(timer, forMode: .common)
        watch = timer
    }

    func hide() {
        watch?.invalidate()
        watch = nil
        mayStay = { false }
        panel?.orderOut(nil)
        // What it said does not stay behind in a window nobody sees.
        panel?.contentView = nil
    }

    func tick(_ elapsed: TimeInterval) {
        guard mayStay() else { return hide() }
        guard !isHovered else { return }
        remaining -= elapsed
        if remaining <= 0 { hide() }
    }

    /// Notifications and the meeting chip have the top.
    static func origin(of size: CGSize, in visible: NSRect) -> NSPoint {
        NSPoint(x: visible.maxX - size.width - 14, y: visible.minY + 14)
    }

    private func place(_ panel: NSPanel) {
        panel.setFrameOrigin(Self.origin(of: size, in: FloatingOverlaySpaces.activeScreen()?.visibleFrame ?? .zero))
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // Sets the level too, so it comes before `adopt`.
        panel.isFloatingPanel = true
        FloatingOverlaySpaces.shared.adopt(panel, as: .chip, reposition: { [weak self, weak panel] in
            if let panel { self?.place(panel) }
        })
        return panel
    }
}

/// The buttons work on the first click, although another app has the focus.
private final class ClickThroughHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The paper and hairline of a `CornerCard`.
struct CornerCardSurface: ViewModifier {
    let size: CGSize
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        content
            .padding(12)
            .frame(width: size.width, height: size.height)
            .background(shape.fill(Palette.paper(scheme)))
            .overlay(shape.strokeBorder(Surface.hairline(scheme), lineWidth: 0.5))
    }
}

struct CornerCardCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
    }
}
