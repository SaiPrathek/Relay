import RelayCore
import SwiftUI

/// First-run guide: three steps, shown once next to the bar.
public struct OnboardingCard: View {
    /// Whether reading works: nil while checking, then a message (nil = ready).
    let readingProblem: String??
    let onOpenSettings: () -> Void
    let onDone: () -> Void

    public init(readingProblem: String??, onOpenSettings: @escaping () -> Void, onDone: @escaping () -> Void) {
        self.readingProblem = readingProblem
        self.onOpenSettings = onOpenSettings
        self.onDone = onDone
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Follow a live page while you do something else").scaledFont(17, weight: .semibold)
                .accessibilityAddTraits(.isHeader)
            step(1, "Choose the window to follow", detail: "A flight board, a match, a build. Relay reads it on this Mac and keeps the last 30 seconds, even before you start.",
                 symbol: "macwindow.badge.plus")
            step(2, "Check that reading works", detail: readingDetail, symbol: readingSymbol, tint: readingTint)
            if case let .some(.some(problem)) = readingProblem {
                Button("Open Settings", action: onOpenSettings).padding(.leading, 40)
                    .accessibilityHint(problem)
            }
            step(3, "Step away when you look elsewhere", detail: "Press Step away or \(Shortcut.label) (or let the camera do it). The page becomes large text with what changed; when you come back you get a recap.",
                 symbol: "figure.walk.departure")
            HStack {
                Spacer()
                Button("Got it", action: onDone).buttonStyle(PrimaryButtonStyle(height: 32)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420, alignment: .leading)
        .relayScreen()
    }

    private var readingDetail: String {
        switch readingProblem {
        case .none: "Checking the on-device model…"
        case .some(.none): "Ready: screens are read by the model on this Mac. Nothing leaves your computer."
        case let .some(.some(problem)): problem
        }
    }

    private var readingSymbol: String {
        switch readingProblem {
        case .none: "hourglass"
        case .some(.none): "checkmark.circle.fill"
        case .some(.some): "exclamationmark.triangle.fill"
        }
    }

    private var readingTint: Color {
        switch readingProblem {
        case .none: .secondary
        case .some(.none): .green
        case .some(.some): .orange
        }
    }

    private func step(_ n: Int, _ title: String, detail: String, symbol: String, tint: Color = .accentColor) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(tint).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(n). \(title)").scaledFont(13, weight: .semibold)
                Text(detail).scaledFont(12).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
