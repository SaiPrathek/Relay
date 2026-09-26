import RelayCore
import SwiftUI

/// The away view that covers the watched window while the user is away.
///
/// Layout follows Gestalt grouping: the main change stands alone as figure on the
/// ground (large, isolated), the key facts share one common region, and every change
/// hangs off one timeline rail (continuity), split by when it happened (proximity).
public struct MonitorScreen: View {
    let state: MonitorState
    let onReturn: () -> Void
    let onBookmark: (UUID) -> Void
    let onStillHere: () -> Void
    @Environment(\.textScale) private var scale

    public init(state: MonitorState, onReturn: @escaping () -> Void, onBookmark: @escaping (UUID) -> Void,
                onStillHere: @escaping () -> Void = {}) {
        self.state = state
        self.onReturn = onReturn
        self.onBookmark = onBookmark
        self.onStillHere = onStillHere
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            hero
            if !state.fields.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 10, alignment: .top)], alignment: .leading, spacing: 10) {
                    ForEach(state.fields) { FieldTile($0, valueSize: state.sizes.body * scale) }
                }
                .relayTarget("fields")
            }
            changes
            footer
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .relayScreen()
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Label("Relay · \(state.appName)", systemImage: "eye")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                if let reason = state.reason {
                    HStack(spacing: 8) {
                        Text(reason).font(.system(size: 12)).foregroundStyle(.secondary)
                        if state.canUndo {
                            Button("I'm still here", action: onStillHere)
                                .buttonStyle(SecondaryButtonStyle())
                                .accessibilityHint("Switches back and pauses the camera")
                                .relayTarget("stillHere")
                        }
                    }
                }
            }
            Spacer()
            Button(action: onReturn) {
                HStack(spacing: 8) {
                    Text("I'm back")
                    Text("⌥⇧R").font(.system(size: 13, weight: .medium)).opacity(0.8)
                }
            }
            .buttonStyle(PrimaryButtonStyle(height: 48))
            .keyboardShortcut(.cancelAction)
            .accessibilityHint("Shows the watched window again, with a recap")
            .relayTarget("imBack")
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let hero = state.hero {
                HStack(spacing: 10) {
                    ImportanceBadge(hero.importance)
                    Text(hero.age).font(.system(size: 13)).foregroundStyle(.secondary)
                }
                Text(hero.title)
                    .font(.system(size: state.sizes.hero * scale, weight: .semibold))
                    .lineLimit(3).minimumScaleFactor(0.5)
                    .accessibilityAddTraits(.isHeader)
            }
            Text(state.headline)
                .font(.system(size: (state.hero == nil ? state.sizes.hero : state.sizes.body) * scale,
                              weight: state.hero == nil ? .semibold : .regular))
                .foregroundStyle(state.hero == nil ? .primary : .secondary)
                .lineLimit(2)
        }
        .relayTarget("hero")
    }

    private var changes: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if state.whileAway.isEmpty && state.beforeLeaving.isEmpty {
                    Text("No changes yet. Everything that changes on screen will be listed here.")
                        .font(.system(size: 14)).foregroundStyle(.secondary)
                }
                section("While you were away", state.whileAway)
                section("Before you left", state.beforeLeaving)
            }
        }
        .scrollIndicators(.never)
        .relayTarget("changes")
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [ChangeItem]) -> some View {
        if !items.isEmpty {
            Text("\(title.uppercased())  \(items.count)")
                .font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundStyle(.secondary)
                .padding(.top, 10).padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(items) { item in
                    ChangeRow(item, titleSize: 15 * scale, onBookmark: onBookmark)
                    if item.id != items.last?.id { Divider().padding(.leading, 26) }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Theme.groupFill))
            .overlay(alignment: .leading) {
                // The timeline rail.
                Rectangle().fill(Theme.separator).frame(width: 1).padding(.leading, 20).padding(.vertical, 14)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(.green)
            Text(state.footer.joined(separator: "  ·  ")).lineLimit(1)
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
    }
}
