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

    /// Top: the main change and the key facts. Below: every change this session,
    /// newest first, as a quiet stack of cards.
    private func content(now: Date) -> some View {
        let start = windowStart(now)
        let sessionStart = model.timeline.trackingStartedAt ?? .distantPast
        let all = DeltaEngine.updates(model.timeline.updates, since: sessionStart, minimum: settings.minImportance)
        let main = mainChange(since: start)
        let deltas = Dictionary(DeltaEngine.fieldDeltas(since: start, in: model.store).map { (ChangeDetector.key($0.label), $0) },
                                uniquingKeysWith: { a, _ in a })
        return GeometryReader { geo in
            let big = min(max(geo.size.width / 16, 30), 72)
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    Text("RELAY  ·  \(model.target?.appName.uppercased() ?? "")")
                        .font(.system(size: 13, weight: .bold)).tracking(2).foregroundStyle(Palette.muted)
                    Spacer()
                    Button(action: onReturn) {
                        Text("I'm back  ⌥⇧R").font(.system(size: 14, weight: .semibold))
                            .padding(.horizontal, 16).padding(.vertical, 9)
                            .background(Capsule().fill(Palette.accent)).foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
                hero(main, now: now, big: big)
                if let fields = model.timeline.snapshot?.fields, !fields.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 12, alignment: .leading)],
                              alignment: .leading, spacing: 12) {
                        ForEach(fields, id: \.self) { field in
                            fieldView(field, delta: deltas[ChangeDetector.key(field.label)], big: big)
                        }
                    }
                }
                HStack(alignment: .firstTextBaseline) {
                    Text("LATEST CHANGES").font(.system(size: 11, weight: .semibold)).tracking(1)
                    Text("\(all.count)").font(.system(size: 11, weight: .semibold))
                    Spacer()
                    Text(footer(now)).font(.system(size: 12)).lineLimit(1)
                }
                .foregroundStyle(Palette.muted)
                if all.isEmpty {
                    Text("No changes yet. Everything that changes on screen will stack up here.")
                        .font(.system(size: 16)).foregroundStyle(Palette.muted)
                    Spacer(minLength: 0)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(all) { card($0, isMain: $0.id == main?.id) }
                        }
                        .padding(.bottom, 12)
                    }
                    .scrollIndicators(.never)
                }
            }
            .padding(.horizontal, max(geo.size.width * 0.06, 24))
            .padding(.vertical, max(geo.size.height * 0.05, 24))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// The change to lead with: the most important one in the lookback, the newest
    /// among equals; otherwise the newest change of the session.
    private func mainChange(since start: Date) -> RelayUpdate? {
        let updates = model.timeline.updates.filter { $0.at >= (model.timeline.trackingStartedAt ?? .distantPast) }
        let recent = updates.filter { $0.at >= start }
        return recent.max { $0.importance.rank != $1.importance.rank ? $0.importance.rank < $1.importance.rank : $0.at < $1.at }
            ?? updates.last
    }

    private func hero(_ main: RelayUpdate?, now: Date, big: CGFloat) -> some View {
        let flashing = model.flash.map { now.timeIntervalSince($0.at) < 6 } ?? false
        return VStack(alignment: .leading, spacing: 8) {
            if let main {
                HStack(spacing: 8) {
                    Text(label(main.importance)).font(.system(size: 12, weight: .bold)).tracking(1)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Palette.color(main.importance).opacity(0.35)))
                    Text(ago(main.at, now: now)).font(.system(size: 13))
                }
                .foregroundStyle(Palette.ink)
                Text(main.title).font(.system(size: big, weight: .semibold)).foregroundStyle(Palette.ink)
                    .lineLimit(3).minimumScaleFactor(0.5)
            }
            Text(model.timeline.snapshot.map { main == nil ? $0.headline : "Now: \($0.headline)" }
                 ?? "Waiting for the first reading…")
                .font(.system(size: main == nil ? big : max(big * 0.36, 17), weight: main == nil ? .semibold : .regular))
                .foregroundStyle(main == nil ? Palette.ink : Palette.muted)
                .lineLimit(2)
        }
        .background(RoundedRectangle(cornerRadius: 14)
            .fill(Palette.color(main?.importance ?? .important).opacity(flashing ? (Int(now.timeIntervalSince(model.flash!.at)) % 2 == 0 ? 0.35 : 0.15) : 0)).padding(-12))
        .animation(.easeInOut(duration: 0.4), value: flashing)
    }

    private func label(_ importance: Importance) -> String {
        switch importance {
        case .action: "NEEDS ACTION"
        case .important: "IMPORTANT"
        case .normal: "LATEST"
        }
    }

    private func ago(_ date: Date, now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(date)))
        return s < 5 ? "just now" : s < 120 ? "\(s) s ago" : "\(s / 60) min ago"
    }

    private func fieldView(_ field: StatusField, delta: DeltaEngine.FieldDelta?, big: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(field.label.uppercased()).font(.system(size: 11, weight: .semibold))
                .tracking(1).foregroundStyle(Palette.muted)
            Text(field.value).font(.system(size: max(big * 0.36, 17), weight: .medium))
                .foregroundStyle(Palette.ink).lineLimit(2)
            if let delta {
                Text(delta.before.map { "was \($0)" } ?? "new")
                    .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(Palette.color(delta.importance).opacity(0.3)))
                    .foregroundStyle(Palette.ink)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.55)))
    }

    /// One change in the stack. Changes from before the user left are dimmed.
    private func card(_ update: RelayUpdate, isMain: Bool) -> some View {
        let before = model.attention.awayAt.map { update.at < $0 } ?? false
        return HStack(alignment: .center, spacing: 12) {
            RoundedRectangle(cornerRadius: 2).fill(Palette.color(update.importance)).frame(width: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(update.title).font(.system(size: 16, weight: update.importance == .normal ? .regular : .semibold))
                    .foregroundStyle(Palette.ink).lineLimit(2)
                if !update.detail.isEmpty {
                    Text(update.detail).font(.system(size: 13)).foregroundStyle(Palette.muted).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(timeLabel(update)).font(.system(size: 12)).foregroundStyle(Palette.muted)
            BookmarkButton(on: sessions.isBookmarked(update.id), size: 14) { model.toggleBookmark(update) }
        }
        .padding(.vertical, 10).padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(isMain ? 0.85 : 0.5)))
        .opacity(before ? 0.55 : 1)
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
