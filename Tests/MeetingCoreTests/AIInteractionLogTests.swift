import XCTest
@testable import MeetingCore

final class AIInteractionLogTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_700_000_000.125)

    private func line(_ index: Int, final: Bool = true) -> TranscriptLine {
        .init(id: UUID(), speaker: index.isMultiple(of: 2) ? .remote : .me,
            startedAt: date.addingTimeInterval(Double(index)), text: "Реплика \(index)", isFinal: final)
    }

    private func begin(_ log: inout AIInteractionLog, batch: TranscriptBatch, at offset: Double) -> UUID {
        let id = UUID()
        let history = "Вы: Начальная задача\n…\nСобеседники: Недавняя история"
        let input = MeetingPrompt.batchInput(brief: "Контекст", history: history,
            batch: batch, previousAnswer: "Предыдущий ответ")
        log.begin(id: id, batch: batch, threshold: 2, context: "Контекст", history: history,
            previousAnswer: "Предыдущий ответ", systemInstructions: MeetingPrompt.instructions,
            input: input, at: date.addingTimeInterval(offset))
        return id
    }

    private func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return try XCTUnwrap(formatter.date(from: text))
        }
        return decoder
    }

    func testTranscriptNewestFirstKeepsPreviewAnchoredAndStorageChronological() {
        var store = TranscriptStore()
        let old = line(1)
        var newest = line(3, final: false)
        store.upsert(old); store.upsert(newest)
        store.upsert(line(2)) // Another recognizer finishes an earlier block late.
        XCTAssertEqual(store.newestFirst().map(\.text), ["Реплика 3", "Реплика 2", "Реплика 1"])
        newest.text += " — продолжается"; store.upsert(newest)
        XCTAssertEqual(store.newestFirst().first?.id, newest.id)
        XCTAssertEqual(store.newestFirst().first?.text, newest.text)
        newest.isFinal = true; store.upsert(newest)
        XCTAssertEqual(store.newestFirst().first?.id, newest.id)
        XCTAssertEqual(store.lines.first?.id, old.id)
        XCTAssertTrue(store.history(excluding: []).hasPrefix("Вы: Реплика 1"))
        XCTAssertEqual(store.newestFirst(limit: 1).map(\.id), [newest.id])
        XCTAssertTrue(store.newestFirst(limit: -1).isEmpty)
    }

    func testRequestSnapshotDoesNotAcquireLaterSpeechOrCorrections() throws {
        var log = AIInteractionLog(), batches = TranscriptBatcher()
        var first = line(1)
        batches.enqueue(first); batches.enqueue(line(2))
        let batch = try XCTUnwrap(batches.begin(threshold: 2, allowAutomatic: true))
        let id = begin(&log, batch: batch, at: 2.1)
        log.markSent(id: id, at: date.addingTimeInterval(2.2))
        let savedWhileSending = log.requests
        first.text = "Исправленный текст"
        batches.enqueue(first); batches.enqueue(line(3))
        log.append("Ответ ", to: id, at: date.addingTimeInterval(3.1))
        log.append("на два блока", to: id, at: date.addingTimeInterval(3.2))
        log.finish(id: id, status: .completed, at: date.addingTimeInterval(4))
        let request = try XCTUnwrap(log.requests.first)
        XCTAssertEqual(request.newBlocks.map(\.text), ["Реплика 1", "Реплика 2"])
        XCTAssertFalse(request.input.contains("Реплика 3"))
        XCTAssertFalse(request.input.contains(first.text))
        XCTAssertEqual(request.answer, "Ответ на два блока")
        XCTAssertEqual(request.firstAnswerAt, date.addingTimeInterval(3.1))
        XCTAssertEqual(request.finishedAt, date.addingTimeInterval(4))
        XCTAssertEqual(savedWhileSending.first?.status, .sending)
        XCTAssertEqual(savedWhileSending.first?.answer, "")
        XCTAssertNil(savedWhileSending.first?.firstAnswerAt)
    }

    func testFailureRetryAndCancellationHaveSeparateRecordsAndIgnoreLateCallbacks() throws {
        var log = AIInteractionLog(), batches = TranscriptBatcher()
        batches.enqueue(line(1))
        let batch = try XCTUnwrap(batches.begin(threshold: 1, allowAutomatic: true))
        let first = begin(&log, batch: batch, at: 1.1)
        log.markSent(id: first); log.finish(id: first, status: .failed)
        batches.fail(batch.id); batches.enqueue(line(2)); batches.requestManually("Повтори")
        let retry = try XCTUnwrap(batches.begin(threshold: 1, allowAutomatic: true))
        let second = begin(&log, batch: retry, at: 2.1)
        log.markSent(id: second); log.append("Частичный ответ", to: second)
        log.finish(id: second, status: .cancelled)
        log.append("Лишний текст", to: first); log.append("Лишний текст", to: second)
        log.finish(id: first, status: .completed); log.markSent(id: second)
        XCTAssertEqual(log.requests.map(\.status), [.failed, .cancelled])
        XCTAssertEqual(log.requests.map(\.answer), ["", "Частичный ответ"])
        XCTAssertEqual(log.requests.map(\.trigger), [.automatic, .manual])
        XCTAssertEqual(log.requests.map { $0.newBlocks.count }, [1, 2])
        XCTAssertNotEqual(log.requests[0].batchID, log.requests[1].batchID)
        XCTAssertEqual(log.requests[0].newBlocks[0].id, log.requests[1].newBlocks[0].id)
        XCTAssertNil(log.activeID)
    }

    func testCancellationBeforeSendingRemainsVisibleWithoutClaimingAnAPIAttempt() throws {
        var log = AIInteractionLog(), batches = TranscriptBatcher()
        batches.requestManually("Подведи итог")
        let batch = try XCTUnwrap(batches.begin(threshold: 1, allowAutomatic: false))
        let id = begin(&log, batch: batch, at: 1)
        log.finish(id: id, status: .cancelled, at: date.addingTimeInterval(2))
        let archive = MeetingArchive(meetingID: UUID(), context: "", transcript: [], answersNewestFirst: [])
        let journal = MeetingAIJournal(archive: archive, requests: log.requests)
        XCTAssertNil(log.requests.first?.sentAt)
        XCTAssertEqual(log.requests.first?.status, .cancelled)
        XCTAssertTrue(journal.markdown.contains("Отправка в API не началась."))
        XCTAssertTrue(journal.markdown.contains("нет новых блоков"))
        XCTAssertTrue(journal.markdown.contains("Подведи итог"))
        XCTAssertFalse(journal.markdown.contains("Попытка отправки:"))
    }

    func testJournalRoundTripPreservesExactInputsAndTimelineLinks() throws {
        let lines = (1...3).map { line($0) }
        var log = AIInteractionLog(), batches = TranscriptBatcher()
        batches.enqueue(lines[0]); batches.enqueue(lines[1])
        let batch = try XCTUnwrap(batches.begin(threshold: 2, allowAutomatic: true))
        let id = begin(&log, batch: batch, at: 2.25)
        log.markSent(id: id, at: date.addingTimeInterval(2.5))
        log.append("Ответ на первые два блока", to: id, at: date.addingTimeInterval(3.25))
        log.finish(id: id, status: .completed, at: date.addingTimeInterval(4))
        let archive = MeetingArchive(meetingID: UUID(), savedAt: date.addingTimeInterval(5),
            context: "Контекст", transcript: lines, answersNewestFirst: [])
        let journal = MeetingAIJournal(archive: archive, requests: log.requests)
        let restored = try decoder().decode(MeetingAIJournal.self, from: journal.jsonData())
        XCTAssertEqual(restored, journal)
        XCTAssertEqual(restored.meetingID, archive.meetingID)
        XCTAssertEqual(restored.savedAt, archive.savedAt)
        XCTAssertTrue(restored.requests[0].input.contains(restored.requests[0].history))
        XCTAssertEqual(restored.requests[0].systemInstructions, MeetingPrompt.instructions)
        let markdown = journal.markdown
        let request = try XCTUnwrap(markdown.range(of: "ИИ · Запрос 1"))
        let laterSpeech = try XCTUnwrap(markdown.range(of: "<a id=\"block-\(lines[2].id.uuidString.lowercased())\""))
        let answer = try XCTUnwrap(markdown.range(of: "ИИ · Результат запроса 1"))
        XCTAssertLessThan(request.lowerBound, laterSpeech.lowerBound)
        XCTAssertLessThan(laterSpeech.lowerBound, answer.lowerBound)
        let result = String(markdown[answer.lowerBound...])
        XCTAssertTrue(result.contains("[Блок 1](#block-\(lines[0].id.uuidString.lowercased()))"))
        XCTAssertTrue(result.contains("[Блок 2](#block-\(lines[1].id.uuidString.lowercased()))"))
        XCTAssertFalse(result.contains("[Блок 3]"))
    }
}
