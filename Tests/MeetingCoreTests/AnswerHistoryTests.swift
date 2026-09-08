import XCTest
@testable import MeetingCore

final class AnswerHistoryTests: XCTestCase {
    func testNewStreamKeepsAllEarlierAnswersAndTheirQuestions() {
        var history = AnswerHistory()
        let first = UUID(), second = UUID()
        history.begin(id: first, question: "Первый вопрос")
        history.append("Первый ответ", to: first)
        history.finish(id: first)
        history.begin(id: second, question: "Второй вопрос")
        XCTAssertEqual(history.messages.map(\.id), [second, first])
        XCTAssertEqual(history.messages[1].question, "Первый вопрос")
        XCTAssertEqual(history.messages[1].text, "Первый ответ")
        history.append("Второй ", to: second)
        history.append("ответ", to: second)
        history.finish(id: second)
        XCTAssertEqual(history.messages.map(\.text), ["Второй ответ", "Первый ответ"])
        XCTAssertTrue(history.messages.allSatisfy { $0.status == .completed })
    }

    func testRetryPreservesPartialAnswerAndIgnoresLateDeltas() {
        var history = AnswerHistory()
        let failed = UUID(), retry = UUID()
        history.begin(id: failed, question: "Задача")
        history.append("Незавершённый ответ", to: failed)
        history.finish(id: failed, interrupted: true)
        history.begin(id: retry, question: "Повтор задачи")
        history.append("Поздний фрагмент", to: failed)
        history.finish(id: failed)
        history.append("Полный ответ", to: retry)
        history.finish(id: retry)
        XCTAssertEqual(history.messages.map(\.text), ["Полный ответ", "Незавершённый ответ"])
        XCTAssertEqual(history.messages.map(\.status), [.completed, .interrupted])
    }

    func testEmptyFailureDoesNotLeaveBlankMessagesOrDuplicatePreviousAnswer() {
        var history = AnswerHistory()
        let first = UUID(), failed = UUID()
        history.begin(id: first, question: "Вопрос")
        history.append("Ответ", to: first)
        history.finish(id: first)
        history.begin(id: failed, question: "Запрос с ошибкой")
        history.finish(id: failed, interrupted: true)
        history.finish(id: failed, interrupted: true)
        XCTAssertEqual(history.messages.map(\.id), [first])
        XCTAssertNil(history.activeID)
    }

    func testNewRequestInterruptsExistingStreamWithoutLosingText() {
        var history = AnswerHistory()
        let first = UUID(), second = UUID()
        history.begin(id: first, question: "Первый")
        history.append("Часть ответа", to: first)
        history.begin(id: second, question: "Второй")
        XCTAssertEqual(history.messages[1].status, .interrupted)
        XCTAssertEqual(history.messages[1].text, "Часть ответа")
        history.begin(id: second, question: "Повторный вызов")
        XCTAssertEqual(history.messages.count, 2)
    }

    func testExportKeepsChronologicalOrderAndMarksUnfinishedText() {
        var history = AnswerHistory()
        let first = UUID(), second = UUID()
        history.begin(id: first, question: "Вопрос один")
        history.append("FIRST_ANSWER", to: first)
        history.finish(id: first)
        history.begin(id: second, question: "Вопрос два")
        history.append("SECOND_ANSWER", to: second)
        let exported = history.exportText
        XCTAssertTrue(exported.contains("ИИ (не завершён)"))
        XCTAssertLessThan(exported.range(of: "FIRST_ANSWER")!.lowerBound,
            exported.range(of: "SECOND_ANSWER")!.lowerBound)
        XCTAssertTrue(exported.contains("Вопрос один"))
        XCTAssertTrue(exported.contains("Вопрос два"))
    }
}
