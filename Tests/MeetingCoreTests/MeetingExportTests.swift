import XCTest

@testable import MeetingCore

final class MeetingExportTests: XCTestCase {
    private func archive(context: String = "Цель: согласовать пилот") -> MeetingArchive {
        let date = Date(timeIntervalSince1970: 1_700_000_000.125)
        var history = AnswerHistory()
        for (index, text) in ["Первый ответ **важно**", "Второй ответ", "Третий ответ"].enumerated()
        {
            let id = UUID()
            history.begin(
                id: id, question: "Задача \(index + 1)", at: date.addingTimeInterval(Double(index)))
            history.append(text, to: id)
            if index < 2 { history.finish(id: id, interrupted: index == 1) }
        }
        return MeetingArchive(
            meetingID: UUID(), savedAt: date, context: context,
            transcript: [
                .init(
                    id: UUID(), speaker: .remote, startedAt: date,
                    text: "Реплика собеседника\nВторая строка", isFinal: true),
                .init(
                    id: UUID(), speaker: .me, startedAt: date.addingTimeInterval(1),
                    text: "Моя реплика", isFinal: false),
            ], answersNewestFirst: history.messages)
    }

    private func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return try XCTUnwrap(formatter.date(from: value))
        }
        return decoder
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            "MeetingExportTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testJSONRoundTripPreservesContentSpeakersIDsAndPartialStatuses() throws {
        let source = archive()
        let data = try source.jsonData()
        let restored = try decoder().decode(MeetingArchive.self, from: data)
        XCTAssertEqual(restored, source)
        XCTAssertEqual(restored.answers.map(\.status), [.completed, .interrupted, .streaming])
        XCTAssertEqual(restored.transcript.map(\.speaker), [.remote, .me])
        XCTAssertEqual(restored.transcript.map(\.isFinal), [true, false])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(
            Set(object.keys),
            Set(["schemaVersion", "meetingID", "savedAt", "context", "transcript", "answers"]))
        XCTAssertTrue((object["savedAt"] as? String)?.hasSuffix(".125Z") == true)
    }

    func testMarkdownContainsContextConversationAndAnswersInChronologicalOrder() {
        let text = archive().markdown
        XCTAssertTrue(text.hasPrefix("# Встреча\n"))
        XCTAssertTrue(text.contains("## Контекст встречи\n\nЦель: согласовать пилот"))
        XCTAssertTrue(text.contains("> Реплика собеседника\n> Вторая строка"))
        XCTAssertTrue(text.contains("Вы · черновик"))
        XCTAssertTrue(text.contains("ИИ · не завершён"))
        XCTAssertTrue(text.contains("ИИ · формируется"))
        XCTAssertLessThan(
            text.range(of: "Первый ответ **важно**")!.lowerBound,
            text.range(of: "Второй ответ")!.lowerBound)
        XCTAssertLessThan(
            text.range(of: "Второй ответ")!.lowerBound,
            text.range(of: "Третий ответ")!.lowerBound)
    }

    func testExportIncludesAllLinesBeyondScreenAndPromptLimits() throws {
        let longText = String(repeating: "Длинная реплика. ", count: 3000) + "КОНЕЦ"
        var store = TranscriptStore()
        for index in 0..<350 {
            store.upsert(
                .init(
                    id: UUID(), speaker: .me, startedAt: Date(timeIntervalSince1970: Double(index)),
                    text: index == 0 ? longText : "Блок \(index)", isFinal: true))
        }
        let source = MeetingArchive(
            meetingID: UUID(), context: "", transcript: store.lines, answersNewestFirst: [])
        let restored = try decoder().decode(MeetingArchive.self, from: source.jsonData())
        XCTAssertEqual(restored.transcript.count, 350)
        XCTAssertEqual(restored.transcript.first?.text, longText)
        XCTAssertTrue(source.markdown.contains(longText))
        XCTAssertTrue(source.markdown.contains("Блок 349"))
        let journal = MeetingAIJournal(archive: source, requests: [])
        XCTAssertEqual(
            try decoder().decode(MeetingAIJournal.self, from: journal.jsonData()).transcript,
            store.lines)
        XCTAssertTrue(journal.markdown.contains(longText))
    }

    func testSaveCreatesFourMatchingFilesAndRepeatedSavePreservesPreviousFiles() throws {
        let folder = try temporaryFolder()
        let firstArchive = archive()
        let first = try MeetingFileExporter.write(firstArchive, to: folder)
        let originalJSON = try Data(contentsOf: first.json)
        let secondArchive = archive(context: "Обновлённый контекст")
        let second = try MeetingFileExporter.write(secondArchive, to: folder)
        XCTAssertNotEqual(first.markdown, second.markdown)
        XCTAssertEqual(second.markdown.deletingPathExtension(), second.json.deletingPathExtension())
        XCTAssertEqual(try Data(contentsOf: first.json), originalJSON)
        XCTAssertEqual(
            try String(contentsOf: first.markdown, encoding: .utf8), firstArchive.markdown)
        XCTAssertEqual(
            try decoder().decode(MeetingArchive.self, from: Data(contentsOf: second.json)),
            secondArchive)
        let journal = try decoder().decode(
            MeetingAIJournal.self, from: Data(contentsOf: first.aiJSON))
        XCTAssertEqual(journal, MeetingAIJournal(archive: firstArchive, requests: []))
        XCTAssertEqual(try String(contentsOf: first.aiMarkdown, encoding: .utf8), journal.markdown)
        XCTAssertEqual(
            first.aiJSON.deletingPathExtension(), first.aiMarkdown.deletingPathExtension())
        for url in first.urls + second.urls {
            let permissions =
                try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions]
                as? Int
            XCTAssertEqual(permissions, 0o600)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 8)
    }

    func testExistingJournalAloneReservesStemForAllFourFiles() throws {
        let folder = try temporaryFolder()
        let source = archive()
        let first = try MeetingFileExporter.write(source, to: folder)
        for url in first.urls where url != first.aiJSON {
            try FileManager.default.removeItem(at: url)
        }
        let original = try Data(contentsOf: first.aiJSON)
        let second = try MeetingFileExporter.write(source, to: folder)
        XCTAssertTrue(second.markdown.lastPathComponent.contains(" (2).md"))
        XCTAssertTrue(second.aiJSON.lastPathComponent.contains(" (2)-ИИ.json"))
        XCTAssertEqual(try Data(contentsOf: first.aiJSON), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 5)
    }

    func testSaveUsesDatedFoldersAndUpdatesOneMeetingInPlace() throws {
        let root = try temporaryFolder()
        let first = try MeetingFileExporter.save(archive(), root: root)
        let dated = MeetingFileExporter.datedFolder(in: root, for: archive().savedAt)
        XCTAssertEqual(first.json.deletingLastPathComponent().path, dated.path)
        let updated = archive(context: "Обновлённый контекст")
        let second = try MeetingFileExporter.save(updated, root: root, existing: first)
        XCTAssertEqual(first.urls, second.urls)
        XCTAssertEqual(try String(contentsOf: second.markdown, encoding: .utf8), updated.markdown)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dated.path).count, 4)
    }

    func testUnavailableFolderFailsWithoutCreatingAnAlternativeLocation() throws {
        let root = try temporaryFolder()
        let missing = root.appendingPathComponent("missing")
        XCTAssertThrowsError(try MeetingFileExporter.write(archive(), to: missing))
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
        let file = root.appendingPathComponent("file")
        try Data("original".utf8).write(to: file)
        XCTAssertThrowsError(try MeetingFileExporter.write(archive(), to: file))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "original")
    }

    func testSelectedFolderSurvivesReloadAndInvalidChoiceKeepsPreviousFolder() throws {
        let name = "MeetingExportTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let folder = try temporaryFolder()
        XCTAssertNil(MeetingExportFolder.load(from: defaults))
        try MeetingExportFolder.save(folder, to: defaults)
        let reloaded = try XCTUnwrap(UserDefaults(suiteName: name))
        XCTAssertEqual(
            MeetingExportFolder.load(from: reloaded)?.path, folder.standardizedFileURL.path)
        XCTAssertThrowsError(
            try MeetingExportFolder.save(folder.appendingPathComponent("missing"), to: defaults))
        XCTAssertEqual(
            MeetingExportFolder.load(from: defaults)?.path, folder.standardizedFileURL.path)
    }
}
