import Foundation

/// A separate audit document; the ordinary meeting archive keeps its original schema.
public struct MeetingAIJournal: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let kind: String
    public let meetingID: UUID
    public let savedAt: Date
    public let transcript: [TranscriptLine]
    public let requests: [AIInteraction]

    public init(archive: MeetingArchive, requests: [AIInteraction]) {
        schemaVersion = 1; kind = "meeting_ai_journal"
        meetingID = archive.meetingID; savedAt = archive.savedAt
        transcript = archive.transcript; self.requests = requests
    }

    public func jsonData() throws -> Data { try MeetingArchive.encoder().encode(self) }

    public var markdown: String {
        let time = DateFormatter()
        time.locale = Locale(identifier: "ru_RU")
        time.dateFormat = "dd.MM.yyyy HH:mm:ss"
        var numbers: [UUID: Int] = [:]
        for (index, line) in transcript.enumerated() { numbers[line.id] = index + 1 }
        func blockName(_ line: TranscriptLine) -> String {
            numbers[line.id].map { "Блок \($0)" } ?? "Блок \(line.id.uuidString.prefix(8))"
        }
        func blockLinks(_ request: AIInteraction) -> String {
            if request.newBlocks.isEmpty { return "нет новых блоков" }
            return request.newBlocks.map { line in
                let name = blockName(line)
                return numbers[line.id] == nil ? name : "[\(name)](#block-\(line.id.uuidString.lowercased()))"
            }.joined(separator: ", ")
        }
        var events: [(date: Date, order: Int, text: String)] = []
        for (index, line) in transcript.enumerated() {
            let draft = line.isFinal ? "" : " · черновик, не отправлен"
            let content = "<a id=\"block-\(line.id.uuidString.lowercased())\"></a>\n\n" +
                "### \(time.string(from: line.startedAt)) · \(line.speaker.label) · Блок \(index + 1)\(draft)\n\n" + quote(line.text)
            events.append((line.startedAt, index, content))
        }
        for request in requests {
            let sent = request.sentAt.map { "Попытка отправки: \(time.string(from: $0))." } ?? "Отправка в API не началась."
            let trigger = request.trigger == .manual ? "Ручной запрос" : "Автоотправка · порог: \(request.blockThreshold)"
            var start = "### \(time.string(from: request.createdAt)) · ИИ · Запрос \(request.number)\n\n" +
                "\(trigger). \(sent)\n\nНовые блоки: \(blockLinks(request))."
            if !request.manualInstructions.isEmpty {
                start += "\n\nЗадача:\n\n" + quote(request.manualInstructions.joined(separator: "\n"))
            }
            if !request.newBlocks.isEmpty {
                start += "\n\nНовые блоки в том виде, в котором они вошли в запрос:\n\n" + request.newBlocks.map { line in
                    "**\(blockName(line)) · \(line.speaker.label)**\n\n" + quote(line.text)
                }.joined(separator: "\n\n")
            }
            events.append((request.createdAt, transcript.count + request.number * 2, start))

            let state: String
            switch request.status {
            case .prepared: state = "подготовлен, ещё не отправлен"
            case .sending: state = "ожидание / ответ формируется"
            case .completed: state = "завершён"
            case .failed: state = "ошибка; блоки оставлены для повторной отправки"
            case .cancelled: state = "отменён; ответ может быть неполным"
            }
            let resultDate = request.finishedAt ?? savedAt
            var result = "### \(time.string(from: resultDate)) · ИИ · Результат запроса \(request.number)\n\n" +
                "Статус: \(state).\n\nНовые блоки этого запроса: \(blockLinks(request))."
            if let first = request.firstAnswerAt { result += "\n\nНачало ответа: \(time.string(from: first))." }
            result += "\n\n" + (request.answer.isEmpty ? "_Ответ не получен._" : request.answer)
            events.append((resultDate, transcript.count + request.number * 2 + 1, result))
        }
        events.sort { $0.date == $1.date ? $0.order < $1.order : $0.date < $1.date }
        var header = "# Разговор и работа ИИ\n\nСохранено: \(MeetingArchive.timestamp(savedAt))\n\nID встречи: `\(meetingID.uuidString)`\n\n" +
            "Реплики, запросы и результаты приведены по времени. У каждого запроса указаны именно его новые блоки; речь, появившаяся во время ответа, не входит в уже отправленный пакет.\n\n" +
            "Полный переданный контекст, история, предыдущий ответ и текст каждого запроса сохранены в одноимённом JSON."
        if requests.isEmpty { header += "\n\n_В этой встрече запросы к ИИ ещё не зафиксированы._" }
        return ([header] + events.map(\.text)).joined(separator: "\n\n---\n\n") + "\n"
    }

    private func quote(_ text: String) -> String {
        text.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n")
    }
}
