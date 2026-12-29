import AppKit
import SwiftUI

/// Says what a feature needs the permission for, with the way there and the way out. Only ever shown
/// after the user went for that feature: in a popover in Settings, or as a card (`AppControlNotice`).
struct AppControlExplainer: View {
    let feature: AppControlFeature
    /// An app the user left out under Choose Apps. Nil when alo is not allowed anywhere yet.
    var leftOutApp: String?
    let onAllow: () -> Void
    /// Records another shortcut instead.
    var onChangeShortcut: (() -> Void)?
    let onDismiss: () -> Void
    var version = PasteAccess.thisMac

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(feature.title).font(.system(size: 13, weight: .semibold))
            Text(feature.reason)
                .font(.system(size: 11.5))
                .foregroundStyle(.primary.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            Text(Self.whereToAllow(leftOutApp: leftOutApp, on: version))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Button(AppControlFeature.allowTitle, action: onAllow)
                    .buttonStyle(MatteButtonStyle(prominent: true))
                Button(leftOutApp == nil ? AppControlFeature.dismissTitle : "Not Now", action: onDismiss)
                    .buttonStyle(MatteButtonStyle())
            }
            if let onChangeShortcut {
                Button("Change this shortcut…", action: onChangeShortcut)
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Palette.accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func whereToAllow(leftOutApp: String?, on version: OperatingSystemVersion = PasteAccess.thisMac) -> String {
        if let leftOutApp { return "You chose the apps alo may use, and \(leftOutApp) is not one of them." }
        return "In System Settings, under \(PasteAccess.pageName(for: version)). \(PasteAccess.steps(for: version))"
    }
}

/// The same as a card, for a feature that was started from a menu or a shortcut.
final class AppControlNotice {
    static let size = CGSize(width: 340, height: 176)
    static let patience: TimeInterval = 14

    private let card = CornerCard(size: AppControlNotice.size)

    var isShowing: Bool { card.isShowing }

    func show(_ feature: AppControlFeature, leftOutApp: String?, onAllow: @escaping () -> Void) {
        let explainer = AppControlExplainer(
            feature: feature, leftOutApp: leftOutApp,
            onAllow: { [weak self] in
                self?.hide()
                onAllow()
            },
            onDismiss: { [weak self] in self?.hide() })
        card.show(explainer.modifier(CornerCardSurface(size: Self.size)), for: Self.patience, while: { true })
    }

    func hide() { card.hide() }
}

/// One line under a setting that is on and cannot do its work yet.
struct AppControlNote: View {
    let text: String
    let onAllow: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(AppControlFeature.allowTitle, action: onAllow)
                .buttonStyle(ChipButtonStyle(selected: true))
        }
    }
}

extension AppControlFeature {
    /// What to say under a setting that is on, or nil when it works.
    static func deliveryNote(_ paste: Config.Paste, typesLive: Bool, scope: PasteAccess.Scope) -> String? {
        guard paste != .clipboard, scope == .none else { return nil }
        return "alo is not allowed to paste yet, so it copies your words and you press ⌘V."
            + (typesLive ? " Typing as you speak waits for this too." : "")
    }

    static func screenNote(isOn: Bool, scope: PasteAccess.Scope) -> String? {
        isOn && scope == .none ? AppControlFeature.screenContext.reason : nil
    }
}

private struct AllowAppControlKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    /// Opens the page of System Settings where alo is allowed.
    var allowAppControl: () -> Void {
        get { self[AllowAppControlKey.self] }
        set { self[AllowAppControlKey.self] = newValue }
    }
}
