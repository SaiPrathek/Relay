import RelayCore
import SwiftUI

enum Palette {
    static let background = Color(red: 0.95, green: 0.96, blue: 0.93)
    static let ink = Color(red: 0.12, green: 0.18, blue: 0.14)
    static let muted = Color(red: 0.42, green: 0.48, blue: 0.40)
    static let accent = Color(red: 0.16, green: 0.30, blue: 0.21)

    static func color(_ importance: Importance) -> Color {
        switch importance {
        case .normal: Color(red: 0.67, green: 0.71, blue: 0.62)
        case .important: Color(red: 0.80, green: 0.63, blue: 0.25)
        case .action: Color(red: 0.82, green: 0.40, blue: 0.24)
        }
    }
}

/// The simpler large-text view that replaces the watched window while the user is away.
struct MonitorView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: Settings
    @ObservedObject var sessions: SessionStore
    let onReturn: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            content(now: context.date)
        }
        .background(Palette.background)
    }

    /// Start of the lookback window: "since away" falls back to the start of recording.
    private func windowStart(_ now: Date) -> Date {
        settings.lookback.start(now: now, awayAt: model.attention.awayAt)
            ?? model.timeline.trackingStartedAt ?? now
    }

    private func content(now: Date) -> some View {
        let start = windowStart(now)
        let recent = Array(DeltaEngine.updates(model.timeline.updates, since: start, minimum: settings.minImportance).prefix(6))
        let deltas = Dictionary(DeltaEngine.fieldDeltas(since: start, in: model.store).map { (ChangeDetector.key($0.label), $0) },
                                uniquingKeysWith: { a, _ in a })
        return GeometryReader { geo in
            let big = min(max(geo.size.width / 14, 34), 88)
            VStack(alignment: .leading, spacing: big * 0.35) {
                Text("RELAY  ·  \(model.target?.appName.uppercased() ?? "")")
                    .font(.system(size: 13, weight: .bold)).tracking(2).foregroundStyle(Palette.muted)
                Text(model.timeline.snapshot?.headline ?? "Waiting for the first reading…")
                    .font(.system(size: big, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(3).minimumScaleFactor(0.5)
                if let fields = model.timeline.snapshot?.fields, !fields.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), alignment: .leading)],
                              alignment: .leading, spacing: 18) {
                        ForEach(fields, id: \.self) { field in
                            fieldView(field, delta: deltas[ChangeDetector.key(field.label)], big: big)
                        }
                    }
                }
                Rectangle().fill(Palette.muted.opacity(0.25)).frame(height: 1)
                Text(windowTitle.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(1)
                    .foregroundStyle(Palette.muted)
                if recent.isEmpty {
                    Text("Nothing changed in this window of time.")
                        .font(.system(size: 18)).foregroundStyle(Palette.muted)
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(recent) { row($0, big: big) }
                    }
                }
                Spacer(minLength: 0)
                HStack {
                    Text(footer(now)).font(.system(size: 13)).foregroundStyle(Palette.muted)
                    Spacer()
                    Button(action: onReturn) {
                        Text("I'm back  ⌥⇧R").font(.system(size: 14, weight: .semibold))
                            .padding(.horizontal, 16).padding(.vertical, 9)
                            .background(Capsule().fill(Palette.accent)).foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, max(geo.size.width * 0.07, 28))
            .padding(.vertical, max(geo.size.height * 0.07, 28))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var windowTitle: String {
        settings.lookback.isSinceAway ? "Changed since you stepped away" : "Changed in the \(settings.lookback.label.lowercased())"
    }

    private func fieldView(_ field: StatusField, delta: DeltaEngine.FieldDelta?, big: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(field.label.uppercased()).font(.system(size: 11, weight: .semibold))
                .tracking(1).foregroundStyle(Palette.muted)
            Text(field.value).font(.system(size: big * 0.4, weight: .medium))
                .foregroundStyle(Palette.ink).lineLimit(2)
            if let delta {
                Text(delta.before.map { "was \($0)" } ?? "new")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(Palette.color(delta.importance).opacity(0.3)))
                    .foregroundStyle(Palette.ink)
            }
        }
    }

    private func row(_ update: RelayUpdate, big: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Circle().fill(Palette.color(update.importance)).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 3) {
                Text(update.title).font(.system(size: max(big * 0.34, 20), weight: .semibold))
                    .foregroundStyle(Palette.ink)
                if !update.detail.isEmpty {
                    Text(update.detail).font(.system(size: 16)).foregroundStyle(Palette.muted)
                }
            }
            Spacer()
            Text(timeLabel(update)).font(.system(size: 13)).foregroundStyle(Palette.muted)
            BookmarkButton(on: sessions.isBookmarked(update.id), size: 16) { model.toggleBookmark(update) }
        }
    }

    private func timeLabel(_ update: RelayUpdate) -> String {
        let time = update.at.formatted(date: .omitted, time: .standard)
        if let away = model.attention.awayAt, update.at < away { return "\(time) · before you left" }
        return time
    }

    private func footer(_ now: Date) -> String {
        func ago(_ date: Date) -> String {
            let s = max(0, Int(now.timeIntervalSince(date)))
            return s < 2 ? "just now" : s < 120 ? "\(s) s ago" : "\(s / 60) min ago"
        }
        var parts = ["● Watching live"]
        if let changed = model.lastScreenChangeAt { parts.append("screen changed \(ago(changed))") }
        if model.reading {
            parts.append("model reading…")
        } else if let read = model.lastReadAt {
            parts.append("last update read \(ago(read)) from \(model.lastReadSource == .text ? "on-screen text" : "the model")")
        }
        if model.problem != nil { parts.append("⚠︎ see the Relay bar") }
        parts.append(settings.backend == .local ? "on this Mac, not verified" : "by Claude, not verified")
        return parts.joined(separator: "  ·  ")
    }
}

/// A star that saves a change to the session's bookmarks.
struct BookmarkButton: View {
    let on: Bool
    var size: CGFloat = 13
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: on ? "star.fill" : "star")
                .font(.system(size: size))
                .foregroundStyle(on ? Palette.color(.important) : Palette.muted.opacity(0.7))
        }
        .buttonStyle(.plain)
        .help(on ? "Remove from saved changes" : "Save this change")
    }
}
