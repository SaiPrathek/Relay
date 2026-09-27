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
        GeometryReader { geo in
            // Glance sizes come from the viewing distance, capped so they always fit the
            // window: the main change at most a fifth of its height, body text a twelfth.
            let hero = min(state.sizes.hero * scale, geo.size.height / 5, geo.size.width / 12)
            let body = min(state.sizes.body * scale, geo.size.height / 12, geo.size.width / 20)
            let caption = min(max(state.sizes.caption * scale, 12), body)
            VStack(alignment: .leading, spacing: 18) {
                header
                if let stale = state.stale { staleBanner(stale, size: max(body * 0.8, 16)) }
                heroView(size: hero, caption: caption, body: body)
                if !state.fields.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: max(190, body * 7)), spacing: 10, alignment: .top)],
                              alignment: .leading, spacing: 10) {
                        ForEach(state.fields) { FieldTile($0, valueSize: body) }
                    }
                    .relayTarget("fields")
                    if state.moreFields > 0 {
                        Text("+\(state.moreFields) more facts in History").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                changes(rowSize: max(15 * scale, min(body * 0.7, 28)))
                footer
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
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
                    Text(Shortcut.label).font(.system(size: 13, weight: .medium)).opacity(0.8)
                }
            }
            .buttonStyle(PrimaryButtonStyle(height: 48))
            .accessibilityLabel("I'm back")
            .keyboardShortcut(.cancelAction)
            .accessibilityHint("Shows the watched window again, with a recap")
            .relayTarget("imBack")
        }
    }

    private func staleBanner(_ text: String, size: CGFloat) -> some View {
        Label(text, systemImage: "exclamationmark.arrow.triangle.2.circlepath")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(.orange)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Color.orange.opacity(0.12)))
            .accessibilityAddTraits(.isHeader)
    }

    private func heroView(size: CGFloat, caption: CGFloat, body: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let hero = state.hero {
                HStack(spacing: 10) {
                    if hero.isOld {
                        Text("LAST CHANGE").font(.system(size: caption * 0.85, weight: .bold)).tracking(0.5).foregroundStyle(.secondary)
                    } else {
                        ImportanceBadge(hero.importance, size: caption * 0.85)
                    }
                    Text(hero.age).font(.system(size: caption)).foregroundStyle(.secondary)
                    if state.newCount > 0 {
                        Text("\(state.newCount) new").font(.system(size: caption, weight: .semibold)).foregroundStyle(Color.accentColor)
                    }
                }
                Text(hero.title)
                    .font(.system(size: hero.isOld ? size * 0.7 : size, weight: .semibold))
                    .foregroundStyle(hero.isOld ? .secondary : .primary)
                    .lineLimit(2).minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
            }
            Text(state.headline)
                .font(.system(size: state.hero == nil ? size : body, weight: state.hero == nil ? .semibold : .regular))
                .foregroundStyle(state.hero == nil ? .primary : .secondary)
                .lineLimit(2).minimumScaleFactor(0.7)
        }
        .relayTarget("hero")
    }

    private func changes(rowSize: CGFloat) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if state.whileAway.isEmpty && state.beforeLeaving.isEmpty {
                    Text(state.hiddenByFilter > 0
                         ? "\(state.hiddenByFilter) routine change\(state.hiddenByFilter == 1 ? " is" : "s are") hidden by your filter (Settings › Large view)."
                         : "No changes yet. Everything that changes on screen will be listed here.")
                        .font(.system(size: 14)).foregroundStyle(.secondary)
                }
                section("While you were away", state.whileAway, rowSize: rowSize)
                section("Before you left", state.beforeLeaving, rowSize: rowSize)
                if state.more > 0 {
                    Text("+\(state.more) earlier change\(state.more == 1 ? "" : "s") in History")
                        .font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 6)
                }
                if state.hiddenByFilter > 0, !(state.whileAway.isEmpty && state.beforeLeaving.isEmpty) {
                    Text("\(state.hiddenByFilter) routine hidden by your filter")
                        .font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 4)
                }
            }
        }
        .relayTarget("changes")
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [ChangeItem], rowSize: CGFloat) -> some View {
        if !items.isEmpty {
            Text("\(title.uppercased())  \(items.count)")
                .font(.system(size: 11, weight: .semibold)).tracking(0.8).foregroundStyle(.secondary)
                .padding(.top, 10).padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(items) { item in
                    ChangeRow(item, titleSize: rowSize, onBookmark: onBookmark)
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
            Image(systemName: state.stale == nil ? "dot.radiowaves.left.and.right" : "exclamationmark.triangle.fill")
                .foregroundStyle(state.stale == nil ? Color.green : Color.orange)
            Text((state.footer + [state.scope]).joined(separator: "  ·  ")).lineLimit(1)
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
    }
}
