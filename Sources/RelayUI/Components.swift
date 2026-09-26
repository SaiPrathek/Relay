import RelayCore
import SwiftUI

/// "▲ Important": symbol, colour and label together.
public struct ImportanceBadge: View {
    let importance: Importance
    var size: CGFloat = 12
    public init(_ importance: Importance, size: CGFloat = 12) {
        self.importance = importance
        self.size = size
    }

    public var body: some View {
        let style = ImportanceStyle(importance)
        Label(importance.label.uppercased(), systemImage: style.symbol)
            .font(.system(size: size, weight: .bold))
            .tracking(0.5)
            .foregroundStyle(importance == .normal ? Color.secondary : importance == .important ? Theme.importantText : style.color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(style.color.opacity(importance == .normal ? 0.12 : 0.15)))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(importance.label)
    }
}

/// A star that saves a change.
public struct BookmarkButton: View {
    let on: Bool
    var size: CGFloat
    let action: () -> Void

    public init(on: Bool, size: CGFloat = 14, action: @escaping () -> Void) {
        self.on = on
        self.size = size
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: on ? "star.fill" : "star")
                .font(.system(size: size))
                .foregroundStyle(on ? Color.yellow : Color.secondary)
                .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(on ? "Remove from saved changes" : "Save this change")
        .accessibilityLabel(on ? "Saved" : "Save change")
    }
}

/// One change in a list: importance symbol on a timeline rail, title, detail, time.
public struct ChangeRow: View {
    let item: ChangeItem
    var titleSize: CGFloat
    var rail: Bool
    let onBookmark: (UUID) -> Void

    public init(_ item: ChangeItem, titleSize: CGFloat = 15, rail: Bool = true, onBookmark: @escaping (UUID) -> Void) {
        self.item = item
        self.titleSize = titleSize
        self.rail = rail
        self.onBookmark = onBookmark
    }

    public var body: some View {
        let style = ImportanceStyle(item.importance)
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: style.symbol)
                .font(.system(size: item.importance == .normal ? 7 : 13))
                .foregroundStyle(style.color)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: titleSize, weight: item.importance == .normal ? .regular : .semibold))
                    .lineLimit(2)
                if !item.detail.isEmpty {
                    Text(item.detail).font(.system(size: max(titleSize - 3, 11))).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if item.recovered {
                Text("BEFORE START").scaledFont(9, weight: .bold).foregroundStyle(.secondary)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().strokeBorder(Theme.separator))
                    .help("Recovered from the 30 seconds before you started tracking")
            }
            if item.isNew {
                Text("NEW").scaledFont(10, weight: .bold).foregroundStyle(Color.accentColor)
            }
            Text(item.time).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
            BookmarkButton(on: item.bookmarked) { onBookmark(item.id) }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(item.spoken)
        // The star is inside the combined element, so saving is offered as an action.
        .accessibilityAction(named: item.bookmarked ? "Remove from saved" : "Save change") { onBookmark(item.id) }
    }
}

/// A key fact: label, current value and what it was.
public struct FieldTile: View {
    let field: MonitorState.Field
    var valueSize: CGFloat

    public init(_ field: MonitorState.Field, valueSize: CGFloat = 20) {
        self.field = field
        self.valueSize = valueSize
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(field.label.uppercased()).scaledFont(11, weight: .semibold).tracking(0.8).foregroundStyle(.secondary)
            Text(field.value).font(.system(size: valueSize, weight: .medium)).lineLimit(2)
            if let before = field.before {
                HStack(spacing: 4) {
                    if let importance = field.importance, importance != .normal {
                        Image(systemName: ImportanceStyle(importance).symbol).foregroundStyle(ImportanceStyle(importance).color)
                    }
                    Text(before.isEmpty ? "new" : before).strikethrough(!before.isEmpty)
                    if !before.isEmpty { Image(systemName: "arrow.right") }
                }
                .scaledFont(12)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.radius).fill(Theme.groupFill))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(field.label): \(field.value)" + (field.before.map { $0.isEmpty ? ", new" : ", was \($0)" } ?? ""))
    }
}
