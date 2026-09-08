import XCTest
@testable import MeetingCore

final class MeetingCoreTests: XCTestCase {
    func testFinalReplacesPreviewAndRejectsLatePreview() {
        var store = TranscriptStore()
        let id = UUID(), date = Date()
        store.upsert(.init(id: id, speaker: .remote, startedAt: date, text: "Как", isFinal: false))
        XCTAssertTrue(store.context().isEmpty)
        store.upsert(.init(id: id, speaker: .remote, startedAt: date, text: "Как проверить результат?", isFinal: true))
        store.upsert(.init(id: id, speaker: .remote, startedAt: date, text: "Как проверить", isFinal: false))
        XCTAssertEqual(store.lines.count, 1)
        XCTAssertEqual(store.latestRemote?.text, "Как проверить результат?")
    }

    func testLateCompletionKeepsChronologicalOrderAndBoundsHistory() {
        var store = TranscriptStore(capacity: 2)
        let start = Date()
        for second in [3, 1, 2] {
            store.upsert(.init(id: UUID(), speaker: .remote,
                startedAt: start.addingTimeInterval(Double(second)), text: "Реплика \(second)", isFinal: true))
        }
        XCTAssertEqual(store.lines.map(\.text), ["Реплика 2", "Реплика 3"])
        XCTAssertLessThanOrEqual(store.context(maxCharacters: 30).count, 30)
        XCTAssertTrue(store.context(maxCharacters: 30).contains("Реплика 3"))
    }

    func testSilenceDoesNotCreateUtterances() {
        var segmenter = SpeechSegmenter()
        for _ in 0..<100 {
            XCTAssertTrue(segmenter.append(Array(repeating: 0, count: 16000)).isEmpty)
        }
        XCTAssertNil(segmenter.preview())
        XCTAssertNil(segmenter.flush())
        XCTAssertLessThanOrEqual(segmenter.retainedSampleCount, 4320)
    }

    func testLivePreviewAndCommitUseSameIdentityAcrossSplitFrames() {
        var segmenter = SpeechSegmenter()
        XCTAssertTrue(segmenter.append(Array(repeating: 0.05, count: 12531)).isEmpty)
        let preview = segmenter.preview()
        XCTAssertNotNil(preview)
        XCTAssertFalse(preview!.isFinal)
        let final = segmenter.append(Array(repeating: 0, count: 14000))
        XCTAssertEqual(final.count, 1)
        XCTAssertEqual(final.first?.id, preview?.id)
        XCTAssertTrue(final.first!.isFinal)
        XCTAssertNil(segmenter.flush())
    }

    func testLongUnbrokenSpeechRemainsBoundedAndPreservesSamples() {
        var segmenter = SpeechSegmenter(maxSeconds: 2)
        var finals: [SpeechChunk] = []
        for _ in 0..<50 { finals += segmenter.append(Array(repeating: 0.04, count: 3200)) }
        if let tail = segmenter.flush() { finals.append(tail) }
        XCTAssertEqual(finals.reduce(0) { $0 + $1.samples.count }, 160000)
        XCTAssertEqual(Set(finals.map(\.id)).count, finals.count)
        XCTAssertTrue(finals.allSatisfy { $0.samples.count <= 32000 })
        XCTAssertLessThanOrEqual(segmenter.retainedSampleCount, 4320)
    }

    func testStopFlushesTailOnce() {
        var segmenter = SpeechSegmenter()
        _ = segmenter.append(Array(repeating: 0.02, count: 18001))
        XCTAssertEqual(segmenter.flush()?.samples.count, 18001)
        XCTAssertNil(segmenter.flush())
    }

    func testSSECollectsMultilineDataAndIgnoresMetadata() {
        var parser = SSEParser()
        XCTAssertNil(parser.append(line: ": keepalive"))
        XCTAssertNil(parser.append(line: "event: response.output_text.delta"))
        XCTAssertNil(parser.append(line: "data: first\r"))
        XCTAssertNil(parser.append(line: "data: second"))
        XCTAssertEqual(parser.append(line: ""), "first\nsecond")
        XCTAssertNil(parser.append(line: ""))
        XCTAssertNil(parser.append(line: "data: [DONE]"))
        XCTAssertEqual(parser.append(line: ""), "[DONE]")
    }
}
