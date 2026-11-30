import Foundation

public enum Speaker: String, CaseIterable, Sendable, Codable {
    case remote, me
    public var label: String { self == .remote ? "Собеседники" : "Вы" }
}

public struct TranscriptLine: Identifiable, Sendable, Codable, Equatable {
    public let id: UUID
    public let speaker: Speaker
    public let startedAt: Date
    public var text: String
    public var isFinal: Bool
    /// Local RU ↔ EN translation shown under the original text.
    public var translation: String?

    public init(
        id: UUID, speaker: Speaker, startedAt: Date, text: String, isFinal: Bool,
        translation: String? = nil
    ) {
        self.id = id
        self.speaker = speaker
        self.startedAt = startedAt
        self.text = text
        self.isFinal = isFinal
        self.translation = translation
    }
}

public struct TranscriptStore: Sendable {
    public private(set) var lines: [TranscriptLine] = []
    public let capacity: Int
    public init(capacity: Int = .max) { self.capacity = max(1, capacity) }

    public mutating func remove(id: UUID) { lines.removeAll { $0.id == id } }

    /// Attaches a translation only if the line text has not changed since translation started.
    public mutating func setTranslation(_ translation: String, id: UUID, sourceText: String) {
        guard let index = lines.firstIndex(where: { $0.id == id }), lines[index].text == sourceText
        else { return }
        lines[index].translation = translation
    }

    /// Screen order only. The underlying conversation stays chronological for prompts and exports.
    public func newestFirst(limit: Int = 300) -> [TranscriptLine] {
        Array(lines.suffix(max(0, limit)).reversed())
    }

    public mutating func upsert(_ line: TranscriptLine) {
        guard !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if let index = lines.firstIndex(where: { $0.id == line.id }) {
            // A late preview must never replace a committed result.
            guard !lines[index].isFinal || line.isFinal else { return }
            lines[index] = line
        } else {
            lines.append(line)
        }
        lines.sort { $0.startedAt < $1.startedAt }
        if lines.count > capacity { lines.removeFirst(lines.count - capacity) }
    }

    public func context(maxCharacters: Int = 24000) -> String {
        var result: [String] = []
        var count = 0
        for line in lines.reversed() where line.isFinal {
            let value = "\(line.speaker.label): \(line.text)"
            if count + value.count + 1 > maxCharacters { break }
            result.append(value)
            count += value.count + 1
        }
        return result.reversed().joined(separator: "\n")
    }

    public var latestRemote: TranscriptLine? {
        lines.last { $0.speaker == .remote && $0.isFinal }
    }

    /// Retain the opening task as well as recent conversation. New, unsent blocks
    /// are supplied separately without this history limit.
    public func history(excluding ids: Set<UUID>, maxCharacters: Int = 24000) -> String {
        let values = lines.filter { $0.isFinal && !ids.contains($0.id) }
            .map { "\($0.speaker.label): \($0.text)" }
        let budget = max(0, maxCharacters)
        guard budget > 0 else { return "" }
        let whole = values.joined(separator: "\n")
        if whole.count <= budget { return whole }
        let separator = "\n… Промежуточные подробности опущены; ниже недавний разговор …\n"
        guard budget > separator.count else { return String(whole.suffix(budget)) }
        let openingBudget = min(6000, (budget - separator.count) / 3)
        let recentBudget = budget - separator.count - openingBudget
        return String(whole.prefix(openingBudget)) + separator + String(whole.suffix(recentBudget))
    }
}
