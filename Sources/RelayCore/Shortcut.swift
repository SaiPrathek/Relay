import Foundation

/// The Step away shortcut as the user's keyboard shows it. It is registered by key
/// position (where R is on a US keyboard), so on another layout the letter differs
/// ("⌥⇧P" on Dvorak); the app sets `key` from the active layout at launch.
public enum Shortcut {
    nonisolated(unsafe) public static var key = "R"
    public static var label: String { "⌥⇧" + key }
    /// For VoiceOver.
    public static var spoken: String { "Option Shift \(key)" }
}
