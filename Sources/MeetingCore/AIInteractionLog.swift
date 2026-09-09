import Foundation

/// The immutable input of one request, followed by its observable response lifecycle.
/// No endpoint, headers, API key, or raw server errors are stored here.
public struct AIInteraction: Identifiable, Codable, Equatable, Sendable {
    public enum Trigger: String, Codable, Sendable { case automatic, manual }
    public enum Status: String, Codable, Sendable { case prepared, sending, completed, failed, cancelled }

    public let id: UUID
    public let batchID: UUID
    public let number: Int
    public let createdAt: Date
    public let trigger: Trigger
    public let blockThreshold: Int
    public let newBlocks: [TranscriptLine]
    public let manualInstructions: [String]
    public let context: String
    public let history: String
    public let previousAnswer: String
    public let systemInstructions: String
    public let input: String
    public fileprivate(set) var sentAt: Date?
    public fileprivate(set) var firstAnswerAt: Date?
    public fileprivate(set) var finishedAt: Date?
    public fileprivate(set) var status: Status = .prepared
    public fileprivate(set) var answer = ""
}

public struct AIInteractionLog: Equatable, Sendable {
    /// Chronological. Failed requests and cancellations remain even without an answer.
    public private(set) var requests: [AIInteraction] = []
    public private(set) var activeID: UUID?

    public init() {}

    public mutating func begin(id: UUID, batch: TranscriptBatch, threshold: Int, context: String,
                               history: String, previousAnswer: String, systemInstructions: String,
                               input: String, at date: Date = Date()) {
        guard !requests.contains(where: { $0.id == id }) else { return }
        if let activeID { finish(id: activeID, status: .cancelled, at: date) }
        requests.append(AIInteraction(id: id, batchID: batch.id, number: requests.count + 1,
            createdAt: date, trigger: batch.instructions.isEmpty ? .automatic : .manual,
            blockThreshold: max(1, threshold), newBlocks: batch.lines, manualInstructions: batch.instructions,
            context: context, history: history, previousAnswer: previousAnswer,
            systemInstructions: systemInstructions, input: input))
        activeID = id
    }

    /// An API attempt has started; this is not a claim that the server received the request.
    public mutating func markSent(id: UUID, at date: Date = Date()) {
        guard activeID == id, requests.last?.id == id, requests.last?.status == .prepared else { return }
        requests[requests.count - 1].sentAt = date
        requests[requests.count - 1].status = .sending
    }

    public mutating func append(_ delta: String, to id: UUID, at date: Date = Date()) {
        guard !delta.isEmpty, activeID == id, requests.last?.id == id, requests.last?.status == .sending else { return }
        let index = requests.count - 1
        if requests[index].firstAnswerAt == nil { requests[index].firstAnswerAt = date }
        requests[index].answer += delta
    }

    public mutating func finish(id: UUID, status: AIInteraction.Status, at date: Date = Date()) {
        guard [.completed, .failed, .cancelled].contains(status),
              activeID == id, requests.last?.id == id else { return }
        let index = requests.count - 1
        requests[index].status = status
        requests[index].finishedAt = date
        activeID = nil
    }
}
