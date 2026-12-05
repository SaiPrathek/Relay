import AppKit
import RelayCore
import SwiftUI

/// What the alert panel shows: the newest alerted changes, most recent first.
@MainActor
final class AlertState: ObservableObject {
    @Published var items: [RelayUpdate] = []
    @Published var style: AlertStyle = .toast
    var appName = ""
    var bundleID: String?

    static let maxItems = 4

    /// Adds a change; a banner stays a banner when a toast-level change joins it.
    func add(_ update: RelayUpdate, style: AlertStyle, replacing: Bool) {
        if replacing { items = [] }
        items.removeAll { $0.id == update.id }
        items.insert(update, at: 0)
        if items.count > Self.maxItems { items.removeLast(items.count - Self.maxItems) }
        if replacing || style == .banner { self.style = style }
    }
}

/// The alert over whatever the user is doing, styled like the large view so it reads
/// as Relay: an importance badge, the change in large type, what it was before, and
/// three actions.
struct AlertView: View {
    @ObservedObject var state: AlertState
    @ObservedObject var sessions: SessionStore
    let onOpen: () -> Void
    let onBookmark: (RelayUpdate) -> Void
    let onDismiss: () -> Void

    var body: some View {
        if let lead = state.items.first {
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 2).fill(Palette.color(lead.importance)).frame(width: 5)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(lead.importance == .action ? "NEEDS ACTION" : "IMPORTANT")
                            .font(.system(size: 11, weight: .bold)).tracking(1)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().fill(Palette.color(lead.importance).opacity(0.35)))
                        Text("RELAY · \(state.appName.uppercased())")
                            .font(.system(size: 11, weight: .semibold)).tracking(1).foregroundStyle(Palette.muted)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(lead.at.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 11)).foregroundStyle(Palette.muted)
                        Button(action: onDismiss) {
                            Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                        }
                        .buttonStyle(.plain).foregroundStyle(Palette.muted).help("Dismiss")
                    }
                    Text(lead.title)
                        .font(.system(size: state.style == .banner ? 22 : 17, weight: .semibold))
                        .foregroundStyle(Palette.ink).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    if !lead.detail.isEmpty {
                        Text(lead.detail).font(.system(size: 13)).foregroundStyle(Palette.muted).lineLimit(2)
                    }
                    if state.items.count > 1 {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(state.items.dropFirst()) { item in
                                HStack(spacing: 6) {
                                    Circle().fill(Palette.color(item.importance)).frame(width: 6, height: 6)
                                    Text(item.title).font(.system(size: 12)).foregroundStyle(Palette.ink).lineLimit(1)
                                }
                            }
                        }
                        .padding(.top, 2)
                    }
                    HStack(spacing: 8) {
                        Button(action: onOpen) {
                            Text("Open \(state.appName)").font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 12).padding(.vertical, 5)
                                .background(Capsule().fill(Palette.accent)).foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                        Button { onBookmark(lead) } label: {
                            Label(sessions.isBookmarked(lead.id) ? "Saved" : "Save",
                                  systemImage: sessions.isBookmarked(lead.id) ? "star.fill" : "star")
                                .font(.system(size: 12))
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Capsule().fill(.white.opacity(0.7))).foregroundStyle(Palette.ink)
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        if state.style == .toast {
                            Text("Hides in a few seconds").font(.system(size: 10)).foregroundStyle(Palette.muted)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .padding(14)
            .frame(width: 440, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.background))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Palette.color(lead.importance), lineWidth: state.style == .banner ? 2 : 1))
            .environment(\.colorScheme, .light)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Relay alert: \(lead.title)")
        }
    }
}
