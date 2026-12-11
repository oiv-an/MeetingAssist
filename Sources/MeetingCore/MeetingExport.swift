import Foundation

/// A content-only snapshot. API configuration and credentials are never part of the archive.
public struct MeetingArchive: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let meetingID: UUID
    public let savedAt: Date
    public let context: String
    public let transcript: [TranscriptLine]
    public let answers: [AnswerMessage]

    public init(
        meetingID: UUID, savedAt: Date = Date(), context: String,
        transcript: [TranscriptLine], answersNewestFirst: [AnswerMessage]
    ) {
        schemaVersion = 1
        self.meetingID = meetingID
        self.savedAt = savedAt
        self.context = context
        self.transcript = transcript
        answers = answersNewestFirst.reversed()
    }

    public func jsonData() throws -> Data {
        try Self.encoder().encode(self)
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Self.timestamp(date))
        }
        return encoder
    }

    public var markdown: String {
        var sections = [
            "# Встреча\n\nСохранено: \(Self.timestamp(savedAt))\n\nID встречи: `\(meetingID.uuidString)`"
        ]
        if !context.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sections.append("## Контекст встречи\n\n\(context)")
        }
        let time = DateFormatter()
        time.locale = Locale(identifier: "ru_RU")
        time.dateFormat = "dd.MM.yyyy HH:mm:ss"
        if !transcript.isEmpty {
            let lines = transcript.map { line in
                let draft = line.isFinal ? "" : " · черновик"
                let text = line.text.components(separatedBy: "\n").map { "> " + $0 }.joined(
                    separator: "\n")
                return
                    "### \(time.string(from: line.startedAt)) · \(line.speaker.label)\(draft)\n\n\(text)"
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
                let question = answer.question.components(separatedBy: "\n").map { "> " + $0 }
                    .joined(separator: "\n")
                let text = answer.text.isEmpty ? "_Ответ ещё не получен._" : answer.text
                return
                    "### \(time.string(from: answer.createdAt)) · ИИ\(status)\n\n\(question)\n\n\(text)"
            }
            sections.append("## Ответы ИИ\n\n" + messages.joined(separator: "\n\n---\n\n"))
        }
        return sections.joined(separator: "\n\n") + "\n"
    }

    static func timestamp(_ date: Date) -> String {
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
        guard folder.isFileURL,
            FileManager.default.fileExists(atPath: folder.path, isDirectory: &directory),
            directory.boolValue
        else { throw MeetingExportError.folderUnavailable }
    }
}

public struct MeetingExportFiles: Sendable {
    public let markdown: URL
    public let json: URL
    public let aiMarkdown: URL
    public let aiJSON: URL
    public var urls: [URL] { [markdown, json, aiMarkdown, aiJSON] }
}

public enum MeetingFileExporter {
    /// Root/yyyy/MM/dd for the given moment, in the user's calendar.
    public static func datedFolder(in root: URL, for date: Date) -> URL {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return root.appendingPathComponent(
            String(format: "%04d", parts.year ?? 0), isDirectory: true
        )
        .appendingPathComponent(String(format: "%02d", parts.month ?? 0), isDirectory: true)
        .appendingPathComponent(String(format: "%02d", parts.day ?? 0), isDirectory: true)
    }

    /// Saves the meeting. With `existing` the same four files are updated in place
    /// (autosave of one meeting); otherwise a new set is created under root/yyyy/MM/dd.
    public static func save(
        _ archive: MeetingArchive, requests: [AIInteraction] = [],
        root: URL, existing: MeetingExportFiles? = nil
    ) throws -> MeetingExportFiles {
        try MeetingExportFolder.validate(root)
        let manager = FileManager.default
        if let existing,
            manager.fileExists(atPath: existing.markdown.deletingLastPathComponent().path)
        {
            let journal = MeetingAIJournal(archive: archive, requests: requests)
            let data = try [
                Data(archive.markdown.utf8), archive.jsonData(),
                Data(journal.markdown.utf8), journal.jsonData(),
            ]
            for (url, contents) in zip(existing.urls, data) {
                try contents.write(to: url, options: .atomic)
                try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            }
            return existing
        }
        let folder = datedFolder(in: root, for: archive.savedAt)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        return try write(archive, requests: requests, to: folder)
    }

    public static func write(
        _ archive: MeetingArchive, requests: [AIInteraction] = [],
        to folder: URL
    ) throws -> MeetingExportFiles {
        try MeetingExportFolder.validate(folder)
        let manager = FileManager.default
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let base = "Встреча-" + stamp.string(from: archive.savedAt)
        let suffixes = [".md", ".json", "-ИИ.md", "-ИИ.json"]
        var stem = base
        var copy = 1
        while suffixes.contains(where: {
            manager.fileExists(atPath: folder.appendingPathComponent(stem + $0).path)
        }) {
            copy += 1
            stem = base + " (\(copy))"
        }
        let files = MeetingExportFiles(
            markdown: folder.appendingPathComponent(stem + ".md"),
            json: folder.appendingPathComponent(stem + ".json"),
            aiMarkdown: folder.appendingPathComponent(stem + "-ИИ.md"),
            aiJSON: folder.appendingPathComponent(stem + "-ИИ.json"))
        let journal = MeetingAIJournal(archive: archive, requests: requests)
        let data = try [
            Data(archive.markdown.utf8), archive.jsonData(),
            Data(journal.markdown.utf8), journal.jsonData(),
        ]
        let staging = folder.appendingPathComponent(
            ".MeetingAssist-export-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(
            at: staging, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: staging) }
        // Prepare all four snapshots before publishing. Never replace an existing file.
        let staged = files.urls.map { staging.appendingPathComponent($0.lastPathComponent) }
        for (url, contents) in zip(staged, data) {
            try contents.write(to: url, options: .atomic)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        var published: [URL] = []
        do {
            for (source, destination) in zip(staged, files.urls) {
                try manager.moveItem(at: source, to: destination)
                published.append(destination)
            }
        } catch {
            for url in published { try? manager.removeItem(at: url) }
            throw error
        }
        return files
    }
}
