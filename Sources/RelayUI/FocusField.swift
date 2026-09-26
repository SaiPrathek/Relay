import RelayCore
import SwiftUI

/// The inline Focus field with suggestions from the text on screen.
///
/// Tab or ⌥1 accepts the first suggestion, ⌥2 and ⌥3 the others; Return saves and
/// Esc cancels. At most three suggestions keep the choice quick (Hick–Hyman).
public struct FocusField: View {
    @Binding var text: String
    let suggestions: [String]
    let onAccept: (String) -> Void
    let onSave: () -> Void
    let onCancel: () -> Void

    public init(text: Binding<String>, suggestions: [String], onAccept: @escaping (String) -> Void,
                onSave: @escaping () -> Void, onCancel: @escaping () -> Void) {
        _text = text
        self.suggestions = suggestions
        self.onAccept = onAccept
        self.onSave = onSave
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "scope").foregroundStyle(.secondary)
                TextField("What matters? e.g. Flight RA 218", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 320)
                    .onSubmit(onSave)
                    .onExitCommand(perform: onCancel)
                    .onKeyPress(.tab) {
                        guard let first = suggestions.first else { return .ignored }
                        onAccept(first)
                        return .handled
                    }
                    .accessibilityLabel("Focus")
                Button("Save", action: onSave).buttonStyle(PrimaryButtonStyle(height: 28))
                Button("Cancel", action: onCancel).buttonStyle(.plain).foregroundStyle(.secondary)
                    .keyboardShortcut(.cancelAction)
            }
            if !suggestions.isEmpty {
                HStack(spacing: 6) {
                    Text("From the screen:").font(.system(size: 11)).foregroundStyle(.secondary)
                    ForEach(Array(suggestions.prefix(3).enumerated()), id: \.offset) { index, suggestion in
                        Button { onAccept(suggestion) } label: {
                            HStack(spacing: 4) {
                                Text(suggestion).font(.system(size: 12, weight: .medium))
                                Text(index == 0 ? "⇥" : "⌥\(index + 1)").font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10).frame(minHeight: Theme.minTarget)
                            .background(Capsule().fill(index == 0 ? Color.accentColor.opacity(0.18) : Theme.groupFill))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .option)
                        .accessibilityLabel("Use \(suggestion)")
                        .relayTarget("suggestion\(index + 1)")
                    }
                }
                .padding(.leading, 24)
            }
        }
        .padding(.leading, 18)
    }
}
