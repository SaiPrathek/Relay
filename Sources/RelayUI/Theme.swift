import RelayCore
import SwiftUI

/// Relay's design tokens. Colours are the system's semantic colours, so every screen
/// follows light and dark mode and the user's accent and contrast settings.
public enum Theme {
    public static let spacing: CGFloat = 8
    public static let radius: CGFloat = 10
    public static let cardFill = Color(nsColor: .controlBackgroundColor)
    public static let groupFill = Color.primary.opacity(0.05)
    public static let separator = Color(nsColor: .separatorColor)
    /// Smallest clickable size (Apple's HIG minimum for pointer targets is about 28 pt;
    /// frequent actions use 44).
    public static let minTarget: CGFloat = 28
    public static let primaryTarget: CGFloat = 44
}

/// Importance shown three ways at once: colour, symbol shape and a word.
public struct ImportanceStyle: Sendable {
    public var symbol: String
    public var color: Color

    public init(_ importance: Importance) {
        switch importance {
        case .normal: symbol = "circle.fill"; color = .secondary
        case .important: symbol = "exclamationmark.triangle.fill"; color = .orange
        case .action: symbol = "exclamationmark.octagon.fill"; color = .red
        }
    }
}

/// User-chosen text scale (macOS apps do not get Dynamic Type), applied to fixed sizes.
private struct TextScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }

extension EnvironmentValues {
    public var textScale: CGFloat {
        get { self[TextScaleKey.self] }
        set { self[TextScaleKey.self] = newValue }
    }
}

/// Reports where tagged controls are, for the Fitts' law report and Gestalt figure.
public struct TargetFrame: Equatable, Sendable {
    public var id: String
    public var rect: CGRect
}

public struct TargetFramesKey: PreferenceKey {
    public static let defaultValue: [TargetFrame] = []
    public static func reduce(value: inout [TargetFrame], nextValue: () -> [TargetFrame]) {
        value.append(contentsOf: nextValue())
    }
}

public extension View {
    /// Tags a control so its frame is reported (see TargetFramesKey).
    func relayTarget(_ id: String) -> some View {
        background(GeometryReader { geo in
            Color.clear.preference(key: TargetFramesKey.self,
                                   value: [TargetFrame(id: id, rect: geo.frame(in: .named("relay-screen")))])
        })
    }

    /// The coordinate space target frames are measured in.
    func relayScreen() -> some View { coordinateSpace(name: "relay-screen") }
}

/// A filled button in the accent colour. Drawn by SwiftUI rather than AppKit, so it
/// looks the same in the app and in offscreen renders.
public struct PrimaryButtonStyle: ButtonStyle {
    var height: CGFloat
    public init(height: CGFloat = Theme.primaryTarget) { self.height = height }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .padding(.horizontal, 18)
            .frame(minHeight: height)
            .foregroundStyle(.white)
            .background(Capsule().fill(Color.accentColor.opacity(configuration.isPressed ? 0.75 : 1)))
            .contentShape(Capsule())
    }
}

/// An outlined button in the accent colour, for a secondary action next to a primary one.
public struct SecondaryButtonStyle: ButtonStyle {
    var height: CGFloat
    public init(height: CGFloat = Theme.minTarget) { self.height = height }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 14)
            .frame(minHeight: height)
            .foregroundStyle(Color.accentColor)
            .background(Capsule().fill(Color.accentColor.opacity(configuration.isPressed ? 0.18 : 0.08)))
            .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.8), lineWidth: 1.5))
            .padding(2)
            .contentShape(Capsule())
    }
}
