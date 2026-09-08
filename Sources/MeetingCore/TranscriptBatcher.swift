import Foundation

public struct TranscriptBatch: Sendable {
    public let id: UUID
    public let lines: [TranscriptLine]
    public let instructions: [String]
}

/// One immutable request at a time; newly committed speech stays in a shared buffer.
public struct TranscriptBatcher: Sendable {
    public private(set) var pending: [TranscriptLine] = []
    public private(set) var inFlight: TranscriptBatch?
    public private(set) var waitingForRetry = false
    public private(set) var completedBlockCount = 0
    private var knownIDs: Set<UUID> = []
    private var pendingInstructions: [String] = []

    public init() {}
    public var pendingCount: Int { pending.count }
    public var hasManualRequest: Bool { !pendingInstructions.isEmpty }

    @discardableResult
    public mutating func enqueue(_ line: TranscriptLine) -> Bool {
        guard line.isFinal, !line.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if let index = pending.firstIndex(where: { $0.id == line.id }) {
            pending[index] = line
            return false
        }
        guard knownIDs.insert(line.id).inserted else { return false }
        pending.append(line)
        return true
    }

    public mutating func requestManually(_ instruction: String) {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if pendingInstructions.last != text { pendingInstructions.append(text) }
        waitingForRetry = false
    }

    public mutating func begin(threshold: Int, allowAutomatic: Bool) -> TranscriptBatch? {
        guard inFlight == nil, !waitingForRetry,
              hasManualRequest || (allowAutomatic && pending.count >= max(1, threshold)) else { return nil }
        let batch = TranscriptBatch(id: UUID(), lines: pending.sorted { $0.startedAt < $1.startedAt },
            instructions: pendingInstructions)
        pending.removeAll(keepingCapacity: true)
        pendingInstructions.removeAll(keepingCapacity: true)
        inFlight = batch
        return batch
    }

    @discardableResult
    public mutating func complete(_ id: UUID) -> Bool {
        guard let batch = inFlight, batch.id == id else { return false }
        completedBlockCount += batch.lines.count
        inFlight = nil
        return true
    }

    public mutating func fail(_ id: UUID) {
        guard inFlight?.id == id else { return }
        restoreInFlight()
        // A failed paid request must not become an automatic retry loop.
        waitingForRetry = true
    }

    public mutating func cancel() { restoreInFlight() }

    private mutating func restoreInFlight() {
        guard let batch = inFlight else { return }
        pending = batch.lines + pending
        pendingInstructions = batch.instructions + pendingInstructions
        inFlight = nil
    }
}
