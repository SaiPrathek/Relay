import RelayCore
import SwiftUI

/// The brief "here's what changed" card shown on return.
struct RecapView: View {
    let recap: Recap
    @ObservedObject var sessions: SessionStore
    let onBookmark: (RelayUpdate) -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("WELCOME BACK").font(.system(size: 10, weight: .bold)).tracking(2).foregroundStyle(Palette.muted)
            Text("Here’s what changed").font(.system(size: 22, weight: .semibold)).foregroundStyle(Palette.ink)
            Text(summary).font(.system(size: 12)).foregroundStyle(Palette.muted)
            if recap.during.isEmpty {
                Text("Nothing changed while you were away.").font(.system(size: 13)).foregroundStyle(Palette.ink)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(recap.during) { row($0) }
                }
            }
            if !recap.earlier.isEmpty {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(recap.earlier) { row($0) }
                    }
                    .padding(.top, 6)
                } label: {
                    Text("Just before you left (\(recap.earlier.count))").font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                }
            }
            HStack {
                Spacer()
                Button("Back to it", action: onDismiss).keyboardShortcut(.defaultAction).controlSize(.large)
            }
        }
        .padding(22)
        .frame(width: 380, alignment: .leading)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.muted.opacity(0.25)))
        .environment(\.colorScheme, .light)
    }

    private var summary: String {
        let seconds = Int(recap.returnedAt.timeIntervalSince(recap.awayAt))
        let away = seconds >= 60 ? "\(seconds / 60) min \(seconds % 60) s" : "\(seconds) s"
        let hidden = recap.total - recap.during.count
        var text = "Away \(away) · \(recap.total) update\(recap.total == 1 ? "" : "s")"
        if hidden > 0 { text += " (\(hidden) routine update\(hidden == 1 ? "" : "s") condensed)" }
        return text
    }

    private func row(_ update: RelayUpdate) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle().fill(Palette.color(update.importance)).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(update.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                if !update.detail.isEmpty {
                    Text(update.detail).font(.system(size: 12)).foregroundStyle(Palette.muted)
                }
            }
            Spacer(minLength: 6)
            Text(update.at.formatted(date: .omitted, time: .shortened)).font(.system(size: 11))
                .foregroundStyle(Palette.muted)
            BookmarkButton(on: sessions.isBookmarked(update.id)) { onBookmark(update) }
        }
    }
}
