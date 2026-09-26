import Foundation

struct StudyEntry: Codable, Identifiable {
    var id = UUID()
    var at: Date
    var participant: String
    var condition: String
    /// "researcher" for marks made in the study console, "relay" for what the app did.
    var source: String
    var kind: String
    var detail: String
}

/// Append-only study log. Relay records its own switches and recaps automatically;
/// the researcher records ground truth (physical away/return, noticed updates, answers).
@MainActor
final class StudyLog: ObservableObject {
    static let conditions = ["baseline", "manual", "camera"]

    @Published var participant = "P01"
    @Published var condition = "manual"
    @Published private(set) var recent: [StudyEntry] = []
    @Published private(set) var lastError: String?

    let fileURL: URL

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Relay", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("study.jsonl")
    }

    func log(_ kind: String, _ detail: String = "", source: String = "relay") {
        let entry = StudyEntry(at: Date(), participant: participant, condition: condition,
                               source: source, kind: kind, detail: detail)
        recent.insert(entry, at: 0)
        if recent.count > 30 { recent.removeLast() }
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            var line = try encoder.encode(entry)
            line.append(0x0A)
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: line)
            } else {
                try line.write(to: fileURL)
            }
            lastError = nil
        } catch {
            lastError = "Could not write the study log: \(error.localizedDescription)"
        }
    }

    /// Writes every entry recorded so far as a JSON array.
    func export(to url: URL) throws {
        let data = (try? Data(contentsOf: fileURL)) ?? Data()
        let lines = data.split(separator: 0x0A).map { String(decoding: $0, as: UTF8.self) }
        let array = "[\n" + lines.joined(separator: ",\n") + "\n]\n"
        try array.write(to: url, atomically: true, encoding: .utf8)
    }
}
