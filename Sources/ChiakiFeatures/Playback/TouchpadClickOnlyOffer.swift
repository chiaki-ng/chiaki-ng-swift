import PlatformUI
import SwiftUI
import ComposableArchitecture
import DesignSystem
import MenuFocus

/// A modal card, shown once ever, that offers touchpad click only for a game that takes any touch on the
/// touchpad as a click, with controller left and right selection; Not now is chosen first.
struct TouchpadClickOnlyOfferOverlay: View {
    /// A button on the card.
    enum Choice: Equatable, CaseIterable {
        /// Leave the touchpad as it is, or turn touchpad click only on.
        case notNow, turnOn
    }

    /// The stream whose offer the card shows and answers.
    let store: StoreOf<StreamFeature>
    @State private var selection = Choice.notNow
    @State private var hostWindow: PlatformWindow?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if store.touchpadClickOnlyOffer {
            ZStack {
                Dimming.standard.color
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "hand.tap")
                            .font(.system(size: 17, weight: .medium))
                            .frame(width: 38, height: 38)
                            .glassEffect(AppGlass.control, in: .circle)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(.playbackTouchpadClickOnlyOfferTitle)
                                .font(.title3.weight(.semibold))
                            Text(.playbackTouchpadClickOnlyOfferBody)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    HStack(spacing: 10) {
                        ForEach(Choice.allCases, id: \.self) { item in
                            choice(item)
                                .modifier(OfferCancelShortcut(enabled: item == .notNow))
                        }
                    }
                }
                .padding(18)
                .frame(maxWidth: 520)
                .modalCard(.overlay)
                .modifier(OverlayCardMargins())
                .transition(reduceMotion
                    ? .opacity
                    : .scale(scale: 0.96).combined(with: .opacity))
            }
            .background(WindowAccessor { hostWindow = $0 })
            .onAppear {
                selection = .notNow
            }
            .menuInputBlocking()
            .menuHandlers(move: handleMove, modalActivate: handleActivation, back: handleBack)
        }
    }

    private func choice(_ choice: Choice) -> some View {
        let focused = selection == choice
        return FocusButton {
            perform(choice)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: choice == .turnOn
                    ? "checkmark"
                    : "xmark")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                Text(choice == .turnOn
                    ? .playbackTouchpadClickOnlyTurnOn
                    : .playbackTouchpadClickOnlyNotNow)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .drawsOwnFocusHighlight()
        .menuFocusable(false)
        .foregroundStyle(Color.primary)
        .background(Color.white.opacity(focused
                ? 0.12
                : 0.05), in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(focused
                        ? Palette.accent
                        : Color.white.opacity(0.1), lineWidth: focused
                            ? 2.5
                            : 1)
            }
    }

    private func perform(_ choice: Choice) {
        store.send(.view(.touchpadClickOnlyAnswered(turnOn: choice == .turnOn)))
    }

    private func handleMove(_ window: PlatformWindow, _ direction: MenuMoveDirection) -> Bool {
        guard StreamExitConfirmationOverlay.owns(window, host: hostWindow) else {
            return false
        }
        switch direction {
        case .left:
            selection = .notNow
        case .right:
            selection = .turnOn
        default:
            break
        }
        return true
    }

    private func handleActivation(_ window: PlatformWindow) -> Bool {
        guard StreamExitConfirmationOverlay.owns(window, host: hostWindow) else {
            return false
        }
        perform(selection)
        return true
    }

    private func handleBack(_ window: PlatformWindow) -> Bool {
        guard StreamExitConfirmationOverlay.owns(window, host: hostWindow) else {
            return false
        }
        perform(.notNow)
        return true
    }
}

private struct OfferCancelShortcut: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.keyboardShortcut(.cancelAction)
        } else {
            content
        }
    }
}
