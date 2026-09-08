import Foundation

/// A content-only snapshot. API configuration and credentials are never part of the archive.
public struct MeetingArchive: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let meetingID: UUID
    public let savedAt: Date
    public let context: String
    public let transcript: [TranscriptLine]
    public let answers: [AnswerMessage]

    public init(meetingID: UUID, savedAt: Date = Date(), context: String,
                transcript: [TranscriptLine], answersNewestFirst: [AnswerMessage]) {
        schemaVersion = 1
        self.meetingID = meetingID; self.savedAt = savedAt; self.context = context
        self.transcript = transcript
        answers = answersNewestFirst.reversed()
    }

    public func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Self.timestamp(date))
        }
        return try encoder.encode(self)
    }

    public var markdown: String {
        var sections = ["# Встреча\n\nСохранено: \(Self.timestamp(savedAt))\n\nID встречи: `\(meetingID.uuidString)`"]
        if !context.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sections.append("## Контекст встречи\n\n\(context)")
        }
        let time = DateFormatter()
        time.locale = Locale(identifier: "ru_RU")
        time.dateFormat = "dd.MM.yyyy HH:mm:ss"
        if !transcript.isEmpty {
            let lines = transcript.map { line in
                let draft = line.isFinal ? "" : " · черновик"
                let text = line.text.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n")
                return "### \(time.string(from: line.startedAt)) · \(line.speaker.label)\(draft)\n\n\(text)"
            }
            sections.append("## Разговор\n\n" + lines.joined(separator: "\n\n"))
        }
        if !answers.isEmpty {
            let messages = answers.map { answer in
                let status: String
                switch answer.status {
                case .completed: status = ""
                case .streaming: status = " · формируется"
                case .interrupted: status = " · не завершён"
                }
                let question = answer.question.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n")
                let text = answer.text.isEmpty ? "_Ответ ещё не получен._" : answer.text
                return "### \(time.string(from: answer.createdAt)) · ИИ\(status)\n\n\(question)\n\n\(text)"
            }
            sections.append("## Ответы ИИ\n\n" + messages.joined(separator: "\n\n---\n\n"))
        }
        return sections.joined(separator: "\n\n") + "\n"
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}

public enum MeetingExportError: LocalizedError {
    case folderUnavailable
    public var errorDescription: String? {
        "Папка для сохранения недоступна. Выберите существующую папку в настройках."
    }
}

public enum MeetingExportFolder {
    private static let key = "meetingExportFolder"

    public static func load(from defaults: UserDefaults) -> URL? {
        guard let path = defaults.string(forKey: key), path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    public static func save(_ folder: URL, to defaults: UserDefaults) throws {
        try validate(folder)
        defaults.set(folder.standardizedFileURL.path, forKey: key)
    }

    public static func validate(_ folder: URL) throws {
        var directory: ObjCBool = false
        guard folder.isFileURL, FileManager.default.fileExists(atPath: folder.path, isDirectory: &directory),
              directory.boolValue else { throw MeetingExportError.folderUnavailable }
    }
}

public struct MeetingExportFiles: Sendable {
    public let markdown: URL
    public let json: URL
    public var urls: [URL] { [markdown, json] }
}

public enum MeetingFileExporter {
    public static func write(_ archive: MeetingArchive, to folder: URL) throws -> MeetingExportFiles {
        try MeetingExportFolder.validate(folder)
        let manager = FileManager.default
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let base = "Встреча-" + stamp.string(from: archive.savedAt)
        var stem = base, copy = 1
        while manager.fileExists(atPath: folder.appendingPathComponent(stem + ".md").path) ||
              manager.fileExists(atPath: folder.appendingPathComponent(stem + ".json").path) {
            copy += 1; stem = base + " (\(copy))"
        }
        let files = MeetingExportFiles(markdown: folder.appendingPathComponent(stem + ".md"),
            json: folder.appendingPathComponent(stem + ".json"))
        let staging = folder.appendingPathComponent(".MeetingAssist-export-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: staging) }
        let stagedMarkdown = staging.appendingPathComponent("meeting.md")
        let stagedJSON = staging.appendingPathComponent("meeting.json")
        // Prepare both complete files before publishing. moveItem never replaces existing files.
        try Data(archive.markdown.utf8).write(to: stagedMarkdown, options: .atomic)
        try archive.jsonData().write(to: stagedJSON, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stagedMarkdown.path)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stagedJSON.path)
        try manager.moveItem(at: stagedMarkdown, to: files.markdown)
        do { try manager.moveItem(at: stagedJSON, to: files.json) }
        catch {
            try? manager.removeItem(at: files.markdown)
            throw error
        }
        return files
    }
}
