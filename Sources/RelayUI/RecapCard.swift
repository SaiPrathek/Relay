import RelayCore
import SwiftUI

/// The "welcome back" card shown on return: most urgent first.
public struct RecapCard: View {
    let state: RecapState
    let onBookmark: (UUID) -> Void
    let onDismiss: () -> Void
    @Binding var showEarlier: Bool

    public init(state: RecapState, showEarlier: Binding<Bool>, onBookmark: @escaping (UUID) -> Void,
                onDismiss: @escaping () -> Void) {
        self.state = state
        _showEarlier = showEarlier
        self.onBookmark = onBookmark
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Welcome back").font(.system(size: 20, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Text(state.summary).font(.system(size: 12)).foregroundStyle(.secondary)
                if let reason = state.reason {
                    Label(reason, systemImage: "camera").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            if state.during.isEmpty {
                Label("Nothing changed while you were away.", systemImage: "checkmark.circle")
                    .font(.system(size: 13)).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(state.during) { ChangeRow($0, titleSize: 13, onBookmark: onBookmark) }
                }
            }
            if !state.earlier.isEmpty {
                DisclosureGroup(isExpanded: $showEarlier) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(state.earlier) { ChangeRow($0, titleSize: 12, onBookmark: onBookmark) }
                    }
                } label: {
                    Text("Just before you left (\(state.earlier.count))").font(.system(size: 12)).foregroundStyle(.secondary)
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
