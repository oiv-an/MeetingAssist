import Foundation
import MeetingCore

/// Runs only with --test-batching against an explicit loopback fixture.
/// No preferences, saved credentials, microphone, or real conversation are read.
@MainActor
enum BatchingCheck {
    static func run(baseURL: String, format: APIFormat, journalFolder: URL? = nil) async throws {
        guard let url = URL(string: baseURL), url.scheme == "http", url.host == "127.0.0.1" else {
            throw AnswerAPIError.message("Batching checks require a loopback HTTP fixture.")
        }
        let suite = "MeetingAssist.BatchingCheck." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { throw AnswerAPIError.message("Fixture defaults unavailable") }
        defer { defaults.removePersistentDomain(forName: suite) }
        func model(_ path: String) -> MeetingModel {
            let value = MeetingModel(loadSettings: false, defaults: defaults)
            value.apiURL = baseURL + path
            value.answerModel = "fixture-model"
            value.apiKey = "fixture-key"
            value.apiFormat = format
            value.state = .listening
            return value
        }
        func line(_ index: Int, final: Bool = true) -> TranscriptLine {
            .init(id: UUID(), speaker: index % 2 == 1 ? .me : .remote,
                startedAt: Date(timeIntervalSince1970: Double(index)),
                text: index == 1 ? "BLOCK_1: Нужно конспектировать эту встречу." : "BLOCK_\(index): Реплика встречи.",
                isFinal: final)
        }

        let live = model("/success")
        live.autoSendBlockCount = 2
        var own = line(1, final: false)
        live.acceptRecognizedLine(own)
        try check(live.batches.pendingCount == 0 && !live.answering, "Preview triggered a request")
        own.isFinal = true
        live.acceptRecognizedLine(own)
        try check(live.batches.pendingCount == 1 && !live.answering, "Threshold ignored own speech")
        live.acceptRecognizedLine(line(2))
        try check(live.answering && live.batches.inFlight?.lines.count == 2, "First combined request missing")
        live.acceptRecognizedLine(own)
        for index in 3...5 { live.acceptRecognizedLine(line(index)) }
        live.manualQuestion = "Сохраняй решения в конспекте."
        live.askNow()
        try check(live.batches.inFlight?.lines.count == 2 && live.batches.pendingCount == 3,
            "New speech or manual question replaced the active request")
        try await waitFor { live.requestCount == 2 && !live.answering }
        try check(live.batches.completedBlockCount == 5 && live.batches.pendingCount == 0,
            "Combined follow-up lost blocks")
        try check(live.answer == "SUCCESS_REPLY_2", "Follow-up output missing")
        try check(live.answerHistory.messages.map(\.text) == ["SUCCESS_REPLY_2", "SUCCESS_REPLY_1"],
            "Follow-up replaced the previous answer or reversed history order")
        let firstRequests = live.aiInteractions.requests
        try check(firstRequests.map { $0.newBlocks.count } == [2, 3], "Journal mixed in-flight and buffered blocks")
        try check(firstRequests.map(\.answer) == ["SUCCESS_REPLY_1", "SUCCESS_REPLY_2"], "Journal answers belong to wrong requests")
        try check(firstRequests[0].newBlocks[0].id == own.id && !firstRequests[0].input.contains("BLOCK_3:"),
            "Journal changed the first input after newer speech arrived")
        try check(firstRequests[1].manualInstructions == ["Сохраняй решения в конспекте."] &&
            firstRequests[1].history.contains(own.text) && firstRequests[1].previousAnswer == "SUCCESS_REPLY_1",
            "Journal lost the actual history, manual task, or previous answer")

        live.autoSendBlockCount = 3
        live.updateAutomaticSending(persist: false)
        live.acceptRecognizedLine(line(6))
        try check(!live.answering && live.batches.pendingCount == 1, "Changed threshold not respected")
        live.autoSendBlockCount = 1
        live.updateAutomaticSending(persist: false)
        try await waitFor { live.requestCount == 3 && !live.answering }

        live.automatic = false
        live.updateAutomaticSending(persist: false)
        live.acceptRecognizedLine(line(7))
        try check(!live.answering && live.batches.pendingCount == 1, "Auto-off still sent speech")
        live.askNow()
        live.acceptRecognizedLine(line(8))
        live.updateAutomaticSending(persist: false)
        try await waitFor { live.requestCount == 4 && !live.answering }
        try check(live.answer == "SUCCESS_REPLY_4" && live.batches.pendingCount == 1,
            "Auto-off cancelled a manual request or drained new speech")
        live.automatic = true
        live.updateAutomaticSending(persist: false)
        try await waitFor { live.requestCount == 5 && !live.answering }
        try check(live.batches.completedBlockCount == 8, "Resume did not drain retained blocks")
        try check(live.answerHistory.messages.map(\.text) == (1...5).reversed().map { "SUCCESS_REPLY_\($0)" },
            "Completed responses missing from newest-first history")
        try check(live.answerHistory.messages.allSatisfy { $0.status == .completed },
            "Completed response still marked as streaming")

        let failed = model("/failure")
        failed.acceptRecognizedLine(line(9))
        failed.acceptRecognizedLine(line(10))
        try await waitFor { failed.batches.waitingForRetry && !failed.answering }
        failed.acceptRecognizedLine(line(11))
        try await Task.sleep(nanoseconds: 200_000_000)
        try check(failed.requestCount == 1 && failed.batches.pendingCount == 3,
            "Error retried automatically or lost unsent speech")
        failed.askNow()
        try await waitFor { failed.requestCount == 2 && !failed.answering }
        try check(failed.answerError == nil && failed.batches.completedBlockCount == 3,
            "Manual retry did not restore the complete package")
        try check(failed.answerHistory.messages.count == 1, "Failed empty request left a blank history item")
        try check(failed.aiInteractions.requests.map(\.status) == [.failed, .completed] &&
            failed.aiInteractions.requests.map { $0.newBlocks.count } == [1, 3], "Journal lost a failed request or its retry")

        let stopping = model("/must-not-send")
        stopping.automatic = false
        stopping.acceptRecognizedLine(line(12))
        stopping.manualQuestion = "Подведи итог"
        stopping.askNow()
        stopping.state = .stopping
        stopping.cancelAnswer()
        stopping.acceptRecognizedLine(line(13))
        stopping.askNow()
        try await Task.sleep(nanoseconds: 100_000_000)
        try check(!stopping.answering && stopping.requestCount == 0 && stopping.batches.pendingCount == 2,
            "ASR tail restarted a cancelled manual request during Stop")
        try check(stopping.answerHistory.messages.isEmpty, "Cancelled empty request left a blank answer")
        try check(stopping.aiInteractions.requests.count == 1 &&
            stopping.aiInteractions.requests.first?.status == .cancelled &&
            stopping.aiInteractions.requests.first?.sentAt == nil, "Journal falsely marked a cancelled preparation as sent")
        if let journalFolder {
            for (name, value) in [("success", live), ("failure", failed), ("cancelled", stopping)] {
                let folder = journalFolder.appendingPathComponent(name, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try value.setExportFolder(folder)
                await value.saveMeeting()
                try check(value.exportedFiles?.urls.count == 4 && value.exportError == nil, "Journal export through model failed")
            }
        }
        live.state = .idle
        live.clear()
        try check(live.batches.pendingCount == 0 && live.batches.completedBlockCount == 0 && live.requestCount == 0,
            "Clear retained batching state")
        try check(live.answerHistory.messages.isEmpty && live.answer.isEmpty, "Clear retained answer history")
        try check(live.aiInteractions.requests.isEmpty && live.aiInteractions.activeID == nil, "Clear retained the AI journal")
        print("BATCHING_MODEL_OK: \(format.rawValue), 7 HTTP requests, exact AI journal, no lost blocks")
    }

    private static func check(_ condition: @autoclosure () -> Bool, _ failure: String) throws {
        if !condition() { throw AnswerAPIError.message(failure) }
    }

    private static func waitFor(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition() {
            if Date() >= deadline { throw AnswerAPIError.message("Timed out waiting for the batching fixture") }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}
