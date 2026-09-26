import Foundation
import RelayCore

/// One recording: from choosing a window until Stop.
struct SessionInfo: Codable, Identifiable, Hashable {
    /// Also the session's folder name.
    var id: String
    var app: String
    var window: String
    var startedAt: Date
    var endedAt: Date?
    var participant: String
    var condition: String
    /// Reading settings used, for comparing sessions later.
    var settings: [String: String]
    var changeCount = 0
    var snapshotCount = 0
    var bookmarks: [UUID] = []

    var duration: TimeInterval { (endedAt ?? Date()).timeIntervalSince(startedAt) }
}

enum ExportFormat: String, CaseIterable {
    case json, csv, markdown

    var label: String {
        switch self {
        case .json: "JSON (snapshots and changes)"
        case .csv: "CSV (changes)"
        case .markdown: "Text summary"
        }
    }

    var fileExtension: String {
        switch self {
        case .json: "json"
        case .csv: "csv"
        case .markdown: "md"
        }
    }
}

/// Saves every session to ~/Library/Application Support/Relay/Sessions/<id>/:
/// session.json, snapshots.jsonl (every committed state) and changes.jsonl.
@MainActor
final class SessionStore: ObservableObject {
    @Published private(set) var sessions: [SessionInfo] = []
    @Published private(set) var current: SessionInfo?
    @Published private(set) var lastError: String?

    let root: URL

    static let encoder = makeEncoder(pretty: false)
    static let prettyEncoder = makeEncoder(pretty: true)

    static func makeEncoder(pretty: Bool) -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(SessionStore.timestamp.string(from: date))
        }
        if pretty { e.outputFormatting = [.prettyPrinted, .sortedKeys] }
        return e
    }

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = SessionStore.timestamp.date(from: text) ?? ISO8601DateFormatter().date(from: text) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad date \(text)"))
        }
        return d
    }()

    /// Millisecond timestamps, so the study can measure when each change appeared.
    nonisolated(unsafe) static let timestamp: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    init() {
        root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Relay/Sessions", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        reload()
    }

    func reload() {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        sessions = folders.compactMap { folder in
            (try? Data(contentsOf: folder.appendingPathComponent("session.json")))
                .flatMap { try? Self.decoder.decode(SessionInfo.self, from: $0) }
        }
        .map(closeIfAbandoned)
        .sorted { $0.startedAt > $1.startedAt }
    }

    /// A session left open by a crash or force-quit would show a duration that keeps
    /// growing: close it at its last recorded change or snapshot.
    private func closeIfAbandoned(_ info: SessionInfo) -> SessionInfo {
        guard info.endedAt == nil, info.id != current?.id else { return info }
        var closed = info
        let last = ((changes(of: info.id) as [RelayUpdate]).map(\.at) + (snapshots(of: info.id) as [Snapshot]).map(\.at)).max()
        closed.endedAt = last ?? info.startedAt
        write(closed)
        return closed
    }

    func folder(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }

    // MARK: Recording

    func begin(app: String, window: String, participant: String, condition: String, settings: [String: String]) {
        let now = Date()
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd_HH-mm-ss-SSS"
        let safeApp = app.filter { $0.isLetter || $0.isNumber }
        let id = "\(stamp.string(from: now))_\(safeApp.isEmpty ? "Window" : safeApp)"
        try? FileManager.default.createDirectory(at: folder(id), withIntermediateDirectories: true)
        current = SessionInfo(id: id, app: app, window: window, startedAt: now, participant: participant,
                              condition: condition, settings: settings)
        saveInfo()
    }

    func record(_ snapshot: Snapshot) {
        guard current != nil else { return }
        current?.snapshotCount += 1
        append(snapshot, to: "snapshots.jsonl")
    }

    func record(_ update: RelayUpdate) {
        guard current != nil else { return }
        current?.changeCount += 1
        append(update, to: "changes.jsonl")
        saveInfo()
    }

    /// Lines that appeared on or left the screen (text only; screenshots are never saved).
    func record(_ entry: ScreenTextLog.Entry) {
        guard current != nil else { return }
        append(entry, to: "screen-text.jsonl")
    }

    /// Ends the recording and returns it, or nil when nothing was recording.
    @discardableResult
    func end() -> SessionInfo? {
        guard var info = current else { return nil }
        info.endedAt = Date()
        current = info
        saveInfo()
        current = nil
        reload()
        return info
    }

    // MARK: Bookmarks

    func isBookmarked(_ id: UUID, in session: String? = nil) -> Bool {
        if session == nil || session == current?.id { return current?.bookmarks.contains(id) ?? false }
        return sessions.first { $0.id == session }?.bookmarks.contains(id) ?? false
    }

    func toggleBookmark(_ id: UUID, in session: String? = nil) {
        if session == nil || session == current?.id, var info = current {
            if let i = info.bookmarks.firstIndex(of: id) { info.bookmarks.remove(at: i) } else { info.bookmarks.append(id) }
            current = info
            saveInfo()
            return
        }
        guard let session, var info = sessions.first(where: { $0.id == session }) else { return }
        if let i = info.bookmarks.firstIndex(of: id) { info.bookmarks.remove(at: i) } else { info.bookmarks.append(id) }
        write(info)
        reload()
    }

    // MARK: Reading back

    func snapshots(of id: String) -> [Snapshot] { lines(id, "snapshots.jsonl") }
    func changes(of id: String) -> [RelayUpdate] { lines(id, "changes.jsonl") }

    /// Bookmarked changes across all sessions, newest first.
    func saved() -> [(session: SessionInfo, update: RelayUpdate)] {
        sessions.flatMap { info in
            info.bookmarks.isEmpty ? [] : changes(of: info.id)
                .filter { info.bookmarks.contains($0.id) }
                .map { (info, $0) }
        }
        .sorted { $0.update.at > $1.update.at }
    }

    func export(_ info: SessionInfo, as format: ExportFormat, to url: URL) throws {
        let text = exportText(info, as: format)
        // An empty export means something could not be read: say so instead of writing it.
        guard !text.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func exportText(_ info: SessionInfo, as format: ExportFormat) -> String {
        let changes = changes(of: info.id)
        switch format {
        case .json:
            struct Export: Encodable { var session: SessionInfo; var snapshots: [Snapshot]; var changes: [RelayUpdate] }
            guard let data = try? Self.prettyEncoder.encode(Export(session: info, snapshots: snapshots(of: info.id), changes: changes))
            else { return "" }
            return String(decoding: data, as: UTF8.self)
        case .csv:
            func cell(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
            var rows = ["time,importance,title,detail,saved"]
            for c in changes {
                rows.append([Self.timestamp.string(from: c.at), c.importance.rawValue, cell(c.title), cell(c.detail),
                             info.bookmarks.contains(c.id) ? "yes" : ""].joined(separator: ","))
            }
            return rows.joined(separator: "\n") + "\n"
        case .markdown:
            let time = DateFormatter()
            time.dateFormat = "HH:mm:ss"
            var text = "# Relay session: \(info.window)\n\n"
            text += "\(info.app) · \(info.startedAt.formatted(date: .abbreviated, time: .shortened)) · "
            text += "\(Self.duration(info.duration)) · \(changes.count) change\(changes.count == 1 ? "" : "s")\n\n"
            for c in changes {
                let mark = info.bookmarks.contains(c.id) ? " ★" : ""
                let level = c.importance == .normal ? "" : " **\(c.importance.rawValue)**"
                text += "- \(time.string(from: c.at))\(level) \(c.title)\(c.detail.isEmpty ? "" : " — \(c.detail)")\(mark)\n"
            }
            return text
        }
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let s = Int(seconds)
        return s >= 3600 ? "\(s / 3600) h \(s % 3600 / 60) min" : s >= 60 ? "\(s / 60) min \(s % 60) s" : "\(s) s"
    }

    // MARK: Files

    private func saveInfo() {
        guard let current else { return }
        write(current)
    }

    private func write(_ info: SessionInfo) {
        do {
            try Self.prettyEncoder.encode(info).write(to: folder(info.id).appendingPathComponent("session.json"), options: .atomic)
            lastError = nil
        } catch {
            lastError = "Could not save the session: \(error.localizedDescription)"
        }
    }

    private func append(_ value: some Encodable, to name: String) {
        guard let current else { return }
        let url = folder(current.id).appendingPathComponent(name)
        do {
            var line = try Self.encoder.encode(value)
            line.append(0x0A)
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: line)
            } else {
                try line.write(to: url)
            }
        } catch {
            lastError = "Could not save the session: \(error.localizedDescription)"
        }
    }

    private func lines<T: Decodable>(_ id: String, _ name: String) -> [T] {
        guard let data = try? Data(contentsOf: folder(id).appendingPathComponent(name)) else { return [] }
        return data.split(separator: 0x0A).compactMap { try? Self.decoder.decode(T.self, from: Data($0)) }
    }
}
