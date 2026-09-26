import Foundation

/// One line of the study log (study.jsonl).
public struct StudyEntry: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var at: Date
    public var participant: String
    public var condition: String
    /// "researcher" for marks made in the study console, "relay" for what the app did.
    public var source: String
    public var kind: String
    public var detail: String

    public init(id: UUID = UUID(), at: Date, participant: String, condition: String, source: String, kind: String, detail: String) {
        self.id = id
        self.at = at
        self.participant = participant
        self.condition = condition
        self.source = source
        self.kind = kind
        self.detail = detail
    }

    /// Reads study.jsonl (ISO 8601 dates); unreadable lines are skipped.
    public static func read(_ data: Data) -> [StudyEntry] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(StudyEntry.self, from: Data($0)) }
    }
}
