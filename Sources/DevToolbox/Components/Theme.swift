import SwiftUI

/// Visual tokens.
///
/// There is deliberately no custom backdrop or glass wrapper here: on macOS 26
/// the system already renders `NavigationSplitView`, `.searchable` and `.toolbar`
/// with Liquid Glass. Hand-rolling that material fights the platform and breaks
/// the user's own "clear / frosted" appearance preference.
enum Theme {
    static let pagePadding: CGFloat = 20
    static let gap: CGFloat = 12
    static let cardCorner: CGFloat = 10

    static var card: Color { Color(nsColor: .textBackgroundColor) }
    static var hairline: Color { Color.primary.opacity(0.08) }
    static var hairlineStrong: Color { Color.primary.opacity(0.13) }

    static var subtleFill: Color { Color.primary.opacity(0.035) }
    static var hoverFill: Color { Color.primary.opacity(0.06) }

    // Block backgrounds. All derived from system colors so light/dark adapt
    // automatically. The two panes differ by one lightness step, giving the
    // split a visible boundary without adding decoration or glass.
    static var workspace: Color { Color(nsColor: .windowBackgroundColor) }
    static var paneBase: Color { Color(nsColor: .textBackgroundColor) }

    static var paneHeaderFill: Color { Color.primary.opacity(0.035) }
    static var paneFooterFill: Color { Color.primary.opacity(0.055) }
}

/// A rounded card with a hairline border. Used only for content surfaces such as
/// tables and file drop zones — never for the navigation or control layer.
struct CardBackground: ViewModifier {
    var corner: CGFloat = Theme.cardCorner

    func body(content: Content) -> some View {
        content
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
            )
    }
}

extension View {
    func card(corner: CGFloat = Theme.cardCorner) -> some View {
        modifier(CardBackground(corner: corner))
    }
}

/// Which of the two split surfaces a pane should paint itself with. `shade` is
/// blended toward black in light mode and toward white in dark mode, so the
/// two blocks stay distinct under both appearances without hardcoded colours.
struct PaneSurface {
    var shade: CGFloat
    static let input = PaneSurface(shade: 0)
    static let output = PaneSurface(shade: 0.06)

    func background(isDark: Bool, extra: Color = .clear) -> some View {
        ZStack {
            Theme.paneBase
            if shade > 0 {
                (isDark ? Color.white : Color.black).opacity(shade)
            }
            extra
        }
    }
}

struct PaneSurfaceKey: EnvironmentKey {
    static let defaultValue: PaneSurface = .input
}

extension EnvironmentValues {
    var paneSurface: PaneSurface {
        get { self[PaneSurfaceKey.self] }
        set { self[PaneSurfaceKey.self] = newValue }
    }
}

/// Uppercase micro label used for pane headers and column titles.
struct MicroLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.7)
            .textCase(.uppercase)
            .foregroundStyle(.secondary)
    }
}
