import RelayCore
import SwiftUI

/// The "welcome back" card shown on return: most urgent first.
public struct RecapCard: View {
    let state: RecapState
    let onBookmark: (UUID) -> Void
    let onDismiss: () -> Void
    @Binding var showEarlier: Bool
    /// The list's largest height, from the screen the card is on.
    var maxListHeight: CGFloat = 420

    public init(state: RecapState, showEarlier: Binding<Bool>, onBookmark: @escaping (UUID) -> Void,
                onDismiss: @escaping () -> Void, maxListHeight: CGFloat = 420) {
        self.state = state
        _showEarlier = showEarlier
        self.onBookmark = onBookmark
        self.onDismiss = onDismiss
        self.maxListHeight = maxListHeight
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Welcome back").scaledFont(20, weight: .semibold).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button(action: onDismiss) {
                        Image(systemName: "xmark").scaledFont(11, weight: .bold)
                            .frame(width: Theme.minTarget, height: Theme.minTarget).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help("Close").accessibilityLabel("Close recap")
                    .keyboardShortcut(.cancelAction)
                }
                Text(state.summary).scaledFont(12).foregroundStyle(.secondary)
                if let reason = state.reason {
                    Label(reason, systemImage: "camera").scaledFont(11).foregroundStyle(.secondary)
                }
            }
            if state.during.isEmpty {
                Label(state.stillReading ? "Still reading the latest changes…" : "Nothing changed while you were away.",
                      systemImage: state.stillReading ? "hourglass" : "checkmark.circle")
                    .scaledFont(13).foregroundStyle(.secondary)
            } else {
                // Scrolls when long, so the card never runs off the screen.
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(state.during) { ChangeRow($0, titleSize: 13, onBookmark: onBookmark) }
                    }
                }
                .frame(maxHeight: maxListHeight)
                .fixedSize(horizontal: false, vertical: state.during.count <= 6)
                if state.stillReading {
                    Label("Still reading…", systemImage: "hourglass").scaledFont(11).foregroundStyle(.secondary)
                }
            }
            if !state.earlier.isEmpty {
                DisclosureGroup(isExpanded: $showEarlier) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(state.earlier) { ChangeRow($0, titleSize: 12, onBookmark: onBookmark) }
                    }
                } label: {
                    Text("Just before you left (\(state.earlier.count))").scaledFont(12).foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                Button("Back to it", action: onDismiss)
                    .buttonStyle(PrimaryButtonStyle(height: 36))
                    .keyboardShortcut(.defaultAction)
                    .relayTarget("backToIt")
            }
        }
        .padding(20)
        .frame(width: 400, alignment: .leading)
        .relayScreen()
    }
}
