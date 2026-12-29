import AppKit
import SwiftUI

/// The card in the corner after a take alo could not paste itself: the words are on the clipboard,
/// and the user pastes them where they want them. It goes when something else is copied, since what
/// it says is then no longer true, and when anything is locked.
final class ReadyToPasteCard {
    static let patience: TimeInterval = 8

    private let pasteboard: any DeliveryClipboard
    private let card = CornerCard(size: ReadyToPasteView.size)

    init(pasteboard: any DeliveryClipboard = SystemClipboard.general) { self.pasteboard = pasteboard }

    var isShowing: Bool { card.isShowing }

    /// `text` is on the clipboard already. `mayShow` is asked again at the last moment, and for as long
    /// as the card is there. While it says no there is no card at all.
    func show(_ text: String, mayShow: @escaping () -> Bool) {
        let (pasteboard, copied) = (pasteboard, pasteboard.changeCount)
        card.show(
            ReadyToPasteView(preview: text, onClose: { [weak self] in self?.hide() }), for: Self.patience,
            while: { mayShow() && pasteboard.changeCount == copied })
        guard isShowing else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: "Copied. Press Command V where you want it.",
            .priority: NSAccessibilityPriorityLevel.medium.rawValue,
        ])
    }

    func hide() { card.hide() }

    func tick(_ elapsed: TimeInterval) { card.tick(elapsed) }
}

struct ReadyToPasteView: View {
    static let size = CGSize(width: 320, height: 86)

    let preview: String
    var onClose: () -> Void = {}

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    // White on cobalt, as on the prominent buttons.
                    Text("⌘V")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.accent))
                    Text("to paste").font(.system(size: 13, weight: .semibold))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Command V to paste")
                Text(preview)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.primary.opacity(0.8))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text("Copied. Click where you want it first.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            CornerCardCloseButton(action: onClose)
        }
        .modifier(CornerCardSurface(size: Self.size))
    }
}
