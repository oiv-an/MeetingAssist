import XCTest
@testable import MeetingCore

final class TranscriptBatcherTests: XCTestCase {
    private func line(_ index: Int, speaker: Speaker = .remote, text: String? = nil,
                      id: UUID = UUID(), final: Bool = true) -> TranscriptLine {
        .init(id: id, speaker: speaker, startedAt: Date(timeIntervalSince1970: Double(index)),
              text: text ?? "Блок \(index)", isFinal: final)
    }

    func testBothSpeakersCountButPreviewsEmptyTextAndDuplicateIDsDoNot() throws {
        var queue = TranscriptBatcher()
        let id = UUID()
        XCTAssertFalse(queue.enqueue(line(1, speaker: .me, id: id, final: false)))
        XCTAssertFalse(queue.enqueue(line(2, text: " \n ")))
        XCTAssertTrue(queue.enqueue(line(1, speaker: .me, id: id)))
        XCTAssertFalse(queue.enqueue(line(1, speaker: .me, text: "Уточнённый блок", id: id)))
        XCTAssertNil(queue.begin(threshold: 2, allowAutomatic: true))
        queue.enqueue(line(2))
        let batch = try XCTUnwrap(queue.begin(threshold: 2, allowAutomatic: true))
        XCTAssertEqual(batch.lines.map(\.speaker), [.me, .remote])
        XCTAssertEqual(batch.lines.first?.text, "Уточнённый блок")
        XCTAssertFalse(queue.enqueue(line(1, id: id)))
        queue.complete(batch.id)
        XCTAssertFalse(queue.enqueue(line(1, id: id)))
        XCTAssertEqual(queue.completedBlockCount, 2)
        XCTAssertEqual(queue.pendingCount, 0)
    }

    func testSlowResponseCoalescesAllNewBlocksIntoOneChronologicalBatch() throws {
        var queue = TranscriptBatcher()
        queue.enqueue(line(1))
        let first = try XCTUnwrap(queue.begin(threshold: 1, allowAutomatic: true))
        for index in [4, 2, 6, 3, 5] {
            queue.enqueue(line(index, speaker: index % 2 == 0 ? .me : .remote))
            XCTAssertNil(queue.begin(threshold: 1, allowAutomatic: true))
        }
        XCTAssertEqual(first.lines.count, 1)
        XCTAssertEqual(queue.pendingCount, 5)
        queue.complete(first.id)
        let second = try XCTUnwrap(queue.begin(threshold: 1, allowAutomatic: true))
        XCTAssertEqual(second.lines.map(\.text), (2...6).map { "Блок \($0)" })
        XCTAssertEqual(queue.pendingCount, 0)
        queue.complete(second.id)
        XCTAssertEqual(queue.completedBlockCount, 6)
        XCTAssertNil(queue.begin(threshold: 1, allowAutomatic: true))
    }

    func testThresholdAlsoAppliesAfterResponseAndSendsEntireBuffer() throws {
        var queue = TranscriptBatcher()
        for index in 1...4 { queue.enqueue(line(index)) }
        let first = try XCTUnwrap(queue.begin(threshold: 3, allowAutomatic: true))
        XCTAssertEqual(first.lines.count, 4)
        queue.enqueue(line(5))
        queue.complete(first.id)
        XCTAssertNil(queue.begin(threshold: 3, allowAutomatic: true))
        queue.enqueue(line(6)); queue.enqueue(line(7))
        XCTAssertEqual(queue.begin(threshold: 3, allowAutomatic: true)?.lines.count, 3)
    }

    func testManualRequestsWaitForCurrentResponseAndBypassThreshold() throws {
        var queue = TranscriptBatcher()
        queue.enqueue(line(1))
        queue.requestManually("Веди конспект")
        let first = try XCTUnwrap(queue.begin(threshold: 10, allowAutomatic: false))
        queue.enqueue(line(2))
        queue.requestManually("Добавь решения")
        queue.requestManually("Добавь решения")
        queue.requestManually("Отметь вопросы")
        XCTAssertNil(queue.begin(threshold: 10, allowAutomatic: false))
        queue.complete(first.id)
        let second = try XCTUnwrap(queue.begin(threshold: 10, allowAutomatic: false))
        XCTAssertEqual(second.lines.count, 1)
        XCTAssertEqual(second.instructions, ["Добавь решения", "Отметь вопросы"])
    }

    func testErrorRestoresAllBlocksAndHoldsAutomaticRetryUntilExplicitRequest() throws {
        var queue = TranscriptBatcher()
        queue.enqueue(line(1))
        queue.requestManually("Веди конспект")
        let first = try XCTUnwrap(queue.begin(threshold: 1, allowAutomatic: true))
        queue.enqueue(line(2))
        queue.fail(first.id)
        queue.enqueue(line(3))
        XCTAssertTrue(queue.waitingForRetry)
        XCTAssertNil(queue.begin(threshold: 1, allowAutomatic: true))
        XCTAssertEqual(queue.pendingCount, 3)
        XCTAssertEqual(queue.completedBlockCount, 0)
        queue.requestManually("Повтори")
        let retry = try XCTUnwrap(queue.begin(threshold: 1, allowAutomatic: true))
        XCTAssertEqual(retry.lines.map(\.text), ["Блок 1", "Блок 2", "Блок 3"])
        XCTAssertEqual(retry.instructions, ["Веди конспект", "Повтори"])
    }

    func testCancelRestoresBatchAndStaleCompletionCannotConsumeNewRequest() throws {
        var queue = TranscriptBatcher()
        queue.enqueue(line(1))
        let first = try XCTUnwrap(queue.begin(threshold: 1, allowAutomatic: true))
        queue.enqueue(line(2))
        queue.cancel()
        XCTAssertEqual(queue.pendingCount, 2)
        let retry = try XCTUnwrap(queue.begin(threshold: 1, allowAutomatic: true))
        XCTAssertFalse(queue.complete(first.id))
        queue.fail(first.id)
        XCTAssertEqual(queue.inFlight?.id, retry.id)
        XCTAssertFalse(queue.waitingForRetry)
        XCTAssertTrue(queue.complete(retry.id))
        XCTAssertEqual(queue.completedBlockCount, 2)
    }

    func testAutomaticOffRetainsSpeechAndManualQuestionCanHaveNoNewBlocks() throws {
        var queue = TranscriptBatcher()
        queue.enqueue(line(1))
        XCTAssertNil(queue.begin(threshold: 1, allowAutomatic: false))
        queue.requestManually("Обработай разговор")
        let first = try XCTUnwrap(queue.begin(threshold: 1, allowAutomatic: false))
        queue.complete(first.id)
        queue.requestManually("Подведи итог")
        let question = try XCTUnwrap(queue.begin(threshold: 10, allowAutomatic: false))
        XCTAssertTrue(question.lines.isEmpty)
        XCTAssertEqual(question.instructions, ["Подведи итог"])
    }

    func testLargeNewPackageIsNotTruncatedAndContainsBothVoicesAndPreviousResult() throws {
        var queue = TranscriptBatcher()
        let ownText = "Нужно конспектировать. " + String(repeating: "Решение проекта. ", count: 2000) + " КОНЕЦ_МОЕГО_БЛОКА"
        let remoteText = "Срок — пятница. " + String(repeating: "Детали встречи. ", count: 2000) + " КОНЕЦ_СОБЕСЕДНИКА"
        queue.enqueue(line(1, speaker: .me, text: ownText))
        queue.enqueue(line(2, text: remoteText))
        let batch = try XCTUnwrap(queue.begin(threshold: 1, allowAutomatic: true))
        let input = MeetingPrompt.batchInput(brief: "Тестовый проект", history: "Начало встречи",
            batch: batch, previousAnswer: "Старое решение: провести пилот")
        XCTAssertTrue(input.contains("Вы: " + ownText))
        XCTAssertTrue(input.contains("Собеседники: " + remoteText))
        XCTAssertTrue(input.contains("Старое решение: провести пилот"))
        XCTAssertTrue(input.contains("Начало встречи"))
        XCTAssertGreaterThan(input.count, 60000)
    }

    func testBoundedHistoryRetainsOpeningTaskAndRecentSpeechWithoutResendingPendingAsHistory() {
        var store = TranscriptStore()
        store.upsert(line(0, speaker: .me, text: "Нужно конспектировать эту встречу"))
        for index in 1...80 {
            store.upsert(line(index, text: String(repeating: "Детали \(index). ", count: 100)))
        }
        store.upsert(line(81, text: "НЕДАВНОЕ_РЕШЕНИЕ"))
        let pending = line(82, speaker: .me, text: "ЕЩЁ_НЕ_ОТПРАВЛЕННЫЙ_БЛОК")
        store.upsert(pending)
        store.upsert(line(83, text: "ЧЕРНОВИК", final: false))
        let history = store.history(excluding: [pending.id])
        XCTAssertLessThanOrEqual(history.count, 24000)
        XCTAssertTrue(history.contains("Нужно конспектировать эту встречу"))
        XCTAssertTrue(history.contains("НЕДАВНОЕ_РЕШЕНИЕ"))
        XCTAssertFalse(history.contains(pending.text))
        XCTAssertFalse(history.contains("ЧЕРНОВИК"))
        XCTAssertEqual(store.history(excluding: [], maxCharacters: 0), "")
        XCTAssertLessThanOrEqual(store.history(excluding: [], maxCharacters: 10).count, 10)
    }
}
