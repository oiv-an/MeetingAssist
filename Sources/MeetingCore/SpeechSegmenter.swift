import Foundation

public struct SpeechChunk: Sendable {
    public let id: UUID
    public let startedAt: Date
    public let samples: [Float]
    public let isFinal: Bool
}

/// Bounded utterances: live snapshots, silence-based commits, and a hard duration limit.
/// Input must be mono Float32 at 16 kHz. Partial frames are retained between callbacks.
public struct SpeechSegmenter: Sendable {
    public var threshold: Float
    public let maxSamples: Int
    private let frameSize = 320
    private let silenceFrames = 32
    private var pending: [Float] = []
    private var preRoll: [Float] = []
    private var active: [Float] = []
    private var silent = 0
    private var voiced = 0
    private var sampleCursor = 0
    private var utteranceID = UUID()
    private var utteranceStart = Date()
    private let sessionStart: Date
    private var lastPreviewCount = 0

    public init(threshold: Float = 0.001, maxSeconds: Double = 12, sessionStart: Date = Date()) {
        self.threshold = threshold
        maxSamples = max(16000, Int(maxSeconds * 16000))
        self.sessionStart = sessionStart
    }

    public var retainedSampleCount: Int { active.count + pending.count + preRoll.count }
    public var hasActiveSpeech: Bool { !active.isEmpty }

    public mutating func append(_ samples: [Float]) -> [SpeechChunk] {
        pending.append(contentsOf: samples)
        var completed: [SpeechChunk] = []
        var offset = 0
        while offset + frameSize <= pending.count {
            let frame = Array(pending[offset..<offset + frameSize])
            offset += frameSize
            let rms = sqrt(frame.reduce(Float(0)) { $0 + $1 * $1 } / Float(frameSize))
            let speech = rms >= threshold
            if active.isEmpty {
                if speech {
                    utteranceID = UUID()
                    utteranceStart = sessionStart.addingTimeInterval(Double(sampleCursor - preRoll.count) / 16000)
                    active = preRoll
                    preRoll.removeAll(keepingCapacity: true)
                    voiced = 0; silent = 0; lastPreviewCount = 0
                } else {
                    preRoll.append(contentsOf: frame)
                    if preRoll.count > 4000 { preRoll.removeFirst(preRoll.count - 4000) }
                }
            }
            if !active.isEmpty || speech {
                active.append(contentsOf: frame)
                if speech { voiced += 1; silent = 0 } else { silent += 1 }
                if silent >= silenceFrames || active.count >= maxSamples {
                    if let final = finish() { completed.append(final) }
                }
            }
            sampleCursor += frameSize
        }
        if offset > 0 { pending.removeFirst(offset) }
        return completed
    }

    public mutating func preview() -> SpeechChunk? {
        guard voiced >= 10, active.count >= 8000,
              active.count - lastPreviewCount >= 8000 else { return nil }
        lastPreviewCount = active.count
        return SpeechChunk(id: utteranceID, startedAt: utteranceStart, samples: active, isFinal: false)
    }

    public mutating func flush() -> SpeechChunk? {
        if !active.isEmpty { active.append(contentsOf: pending) }
        pending.removeAll(); preRoll.removeAll()
        return finish()
    }

    private mutating func finish() -> SpeechChunk? {
        defer { active.removeAll(keepingCapacity: true); voiced = 0; silent = 0; lastPreviewCount = 0 }
        guard voiced >= 8 else { return nil }
        return SpeechChunk(id: utteranceID, startedAt: utteranceStart, samples: active, isFinal: true)
    }
}
