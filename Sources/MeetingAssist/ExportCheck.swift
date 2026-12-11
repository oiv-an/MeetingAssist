import Foundation
import MeetingCore

/// Explicit fixture export only: no real preferences, API requests, audio, or saved keys.
@MainActor
enum ExportCheck {
    static func run(folder: URL) async throws {
        let suite = "MeetingAssist.ExportCheck." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else {
            throw CheckError.failed("Fixture defaults unavailable")
        }
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = MeetingModel(loadSettings: false, defaults: defaults)
        model.automatic = false
        model.apiURL = "https://fixture.invalid/v1"
        model.answerModel = "fixture-model"
        model.apiKey = "FIXTURE_KEY_MUST_NOT_BE_EXPORTED"
        model.brief = "Контекст тестовой встречи"
        model.store.upsert(
            .init(
                id: UUID(), speaker: .me, startedAt: Date(), text: "Тестовая реплика", isFinal: true
            ))
        let id = UUID()
        model.answerHistory.begin(id: id, question: "Тестовая задача")
        model.answerHistory.append("**Краткий ответ.**", to: id)
        model.answerHistory.finish(id: id)
        try model.setExportFolder(folder)
        try check(
            MeetingExportFolder.load(from: defaults)?.path == folder.standardizedFileURL.path,
            "Folder was not persisted")
        await model.saveMeeting()
        guard let first = model.exportedFiles else {
            throw CheckError.failed(model.exportError ?? "Missing first export")
        }
        try check(
            !model.isExporting && model.exportError == nil && model.exportNotice != nil,
            "Save state did not complete")
        let firstJSON = try Data(contentsOf: first.json)
        let jsonText = String(decoding: firstJSON, as: UTF8.self)
        try check(
            jsonText.contains("Тестовая реплика") && jsonText.contains("Краткий ответ."),
            "Export lost conversation content")
        try check(
            !jsonText.contains(model.apiKey) && !jsonText.contains(model.apiURL),
            "Export leaked API configuration")
        try check(first.urls.count == 4, "Export omitted the separate AI journal")
        for url in first.urls {
            let text = try String(contentsOf: url, encoding: .utf8)
            try check(text.contains("Тестовая реплика"), "One export lost the full conversation")
            try check(
                !text.contains(model.apiKey) && !text.contains(model.apiURL),
                "An export leaked API configuration")
        }
        let dated = MeetingFileExporter.datedFolder(in: folder.standardizedFileURL, for: Date())
        try check(
            first.json.deletingLastPathComponent().standardizedFileURL.path
                == dated.standardizedFileURL.path,
            "Export is not inside year/month/day folder")
        model.store.upsert(
            .init(
                id: UUID(), speaker: .remote, startedAt: Date(), text: "Новая реплика",
                isFinal: false))
        await model.saveMeeting()
        guard let second = model.exportedFiles else {
            throw CheckError.failed("Missing second export")
        }
        try check(
            first.json == second.json && model.exportError == nil,
            "Repeated save of one meeting created a new set")
        try check(
            try String(contentsOf: second.markdown, encoding: .utf8).contains("Новая реплика"),
            "Update missed new speech")
        try check(
            try FileManager.default.contentsOfDirectory(atPath: dated.path).filter {
                !$0.hasPrefix(".")
            }.count == 4,
            "Update left extra files")
        print(
            "EXPORT_MODEL_OK: conversation + AI journal in Markdown and JSON, dated folder, one set updated in place, credentials excluded"
        )
    }

    private enum CheckError: LocalizedError {
        case failed(String)
        var errorDescription: String? {
            switch self {
            case .failed(let message): return message
            }
        }
    }

    private static func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws
    {
        if try !condition() { throw CheckError.failed(message) }
    }
}
