import Foundation

public struct AnswerMessage: Identifiable, Equatable, Sendable, Codable {
    public enum Status: String, Equatable, Sendable, Codable { case streaming, completed, interrupted }

    public let id: UUID
    public let createdAt: Date
    public let question: String
    public fileprivate(set) var text: String
    public fileprivate(set) var status: Status
}

public struct AnswerHistory: Equatable, Sendable {
    /// Newest first. Each request owns its message, including any unfinished text.
    public private(set) var messages: [AnswerMessage] = []
    public private(set) var activeID: UUID?

    public init() {}

    public mutating func begin(id: UUID, question: String, at date: Date = Date()) {
        guard !messages.contains(where: { $0.id == id }) else { return }
        if let activeID { finish(id: activeID, interrupted: true) }
        messages.insert(AnswerMessage(id: id, createdAt: date, question: question,
            text: "", status: .streaming), at: 0)
        activeID = id
    }

    public mutating func append(_ text: String, to id: UUID) {
        guard activeID == id, messages.first?.id == id else { return }
        messages[0].text += text
    }

    public mutating func finish(id: UUID, interrupted: Bool = false) {
        guard activeID == id, messages.first?.id == id else { return }
        if messages[0].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            messages.removeFirst()
        } else {
            messages[0].status = interrupted ? .interrupted : .completed
        }
        activeID = nil
    }

    /// A saved conversation reads in chronological order, unlike the live screen.
    public var exportText: String {
        messages.reversed().filter { !$0.text.isEmpty }.map { message in
            let time = message.createdAt.formatted(date: .omitted, time: .standard)
            let status = message.status == .completed ? "" : " (не завершён)"
            return "[\(time)] ИИ\(status)\n\(message.question)\n\n\(message.text)"
        }.joined(separator: "\n\n──────────\n\n")
    }
}
