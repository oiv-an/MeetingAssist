import Foundation

public enum APIFormat: String, CaseIterable, Identifiable, Sendable {
    case chatCompletions, responses
    public var id: String { rawValue }
    public var label: String { self == .chatCompletions ? "Chat Completions" : "Responses" }
    public var path: String { self == .chatCompletions ? "chat/completions" : "responses" }
}

public enum ReasoningEffort: String, CaseIterable, Identifiable, Sendable {
    case serverDefault, none, minimal, low, medium, high, xhigh, max
    public var id: String { rawValue }
    public var apiValue: String? { self == .serverDefault ? nil : rawValue }
    public var enablesReasoning: Bool { self != .serverDefault && self != .none }
    public var label: String {
        switch self {
        case .serverDefault: return "По умолчанию сервера"
        case .none: return "Без размышлений"
        case .minimal: return "Минимальный"
        case .low: return "Низкий"
        case .medium: return "Средний"
        case .high: return "Высокий"
        case .xhigh: return "Очень высокий"
        case .max: return "Максимальный"
        }
    }
}

public enum AnswerAPIError: LocalizedError {
    case message(String)
    public var errorDescription: String? {
        if case let .message(text) = self { return text }
        return nil
    }
}

public struct APIConfiguration: Sendable {
    public var url: String
    public var format: APIFormat
    public var model: String
    public var key: String
    public var reasoningEffort: ReasoningEffort

    public init(url: String, format: APIFormat = .chatCompletions, model: String, key: String = "",
                reasoningEffort: ReasoningEffort = .serverDefault) {
        self.url = url.trimmingCharacters(in: .whitespacesAndNewlines)
        self.format = format
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        self.reasoningEffort = reasoningEffort
    }

    public func endpoint() throws -> URL {
        guard var parts = URLComponents(string: url),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.fragment == nil else {
            throw AnswerAPIError.message("Укажите URL API с http:// или https://. Ключ вводится в отдельное поле.")
        }
        let path = parts.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if path.isEmpty { parts.path = "/v1/\(format.path)" }
        else if path == "v1" || path.hasSuffix("/v1") { parts.path = "/\(path)/\(format.path)" }
        else if (path.hasSuffix("/chat/completions") && format != .chatCompletions) ||
                    (path.hasSuffix("/responses") && format != .responses) {
            throw AnswerAPIError.message("Формат API не совпадает с URL. Выберите соответствующий формат или укажите базовый URL до /v1.")
        }
        guard let endpoint = parts.url else { throw AnswerAPIError.message("Не удалось прочитать URL API.") }
        return endpoint
    }

    public func validate() throws {
        _ = try endpoint()
        guard !model.isEmpty else { throw AnswerAPIError.message("Укажите название модели на вашем API-сервере.") }
        guard !key.contains("\r"), !key.contains("\n") else {
            throw AnswerAPIError.message("API-ключ должен быть одной строкой.")
        }
    }

    public var credentialScope: String? {
        guard let endpoint = try? endpoint(), var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = parts.scheme?.lowercased(); parts.host = parts.host?.lowercased()
        parts.path = ""; parts.query = nil; parts.fragment = nil
        return parts.string
    }

    public func request(input: String, instructions: String = MeetingPrompt.instructions) throws -> URLRequest {
        try validate()
        var request = URLRequest(url: try endpoint(), timeoutInterval: reasoningEffort.enablesReasoning ? 300 : 60)
        request.httpMethod = "POST"
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        var body: [String: Any]
        switch format {
        case .chatCompletions:
            body = ["model": model, "stream": true, "messages": [
                ["role": "system", "content": instructions], ["role": "user", "content": input]
            ]]
            if let effort = reasoningEffort.apiValue { body["reasoning_effort"] = effort }
        case .responses:
            body = ["model": model, "instructions": instructions, "input": input,
                    "stream": true, "store": false]
            if let effort = reasoningEffort.apiValue { body["reasoning"] = ["effort": effort] }
            // This cap also counts internal reasoning. When reasoning is explicitly enabled,
            // use the server's generation limit so it can finish before producing the answer.
            if !reasoningEffort.enablesReasoning { body["max_output_tokens"] = 800 }
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }
}

public struct AnswerStreamEvent {
    public var text: String = ""
    public var completed = false
    public var failure: String?
}

public enum AnswerStreamDecoder {
    public static func decode(_ payload: String, format: APIFormat) throws -> AnswerStreamEvent {
        if payload == "[DONE]" { return .init(completed: format == .chatCompletions) }
        guard let data = payload.data(using: .utf8),
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AnswerAPIError.message("API вернул ответ в неизвестном формате. Проверьте URL и формат API.")
        }
        if object["error"] != nil {
            return .init(failure: "API сообщил об ошибке. Проверьте модель, ключ и настройки вашего сервера.")
        }
        switch format {
        case .chatCompletions:
            guard let choices = object["choices"] as? [[String: Any]],
                  let choice = choices.first(where: { ($0["index"] as? Int ?? 0) == 0 }) else { return .init() }
            let content = choice["delta"] as? [String: Any] ?? choice["message"] as? [String: Any] ?? [:]
            var event = AnswerStreamEvent(text: content["content"] as? String ?? content["refusal"] as? String ?? "")
            if let reason = choice["finish_reason"] as? String {
                if reason == "stop" { event.completed = true }
                else { event.failure = "Модель остановилась до завершения подсказки (\(reason)). Полученный текст может быть неполным." }
            } else if choice["message"] != nil { event.completed = true }
            return event
        case .responses:
            let type = object["type"] as? String ?? ""
            if ["response.output_text.delta", "response.refusal.delta"].contains(type) {
                return .init(text: object["delta"] as? String ?? "")
            }
            if type == "response.completed" { return .init(completed: true) }
            if ["response.failed", "response.incomplete", "error"].contains(type) {
                return .init(failure: "API не завершил подсказку. Полученный текст может быть неполным.")
            }
            if let output = object["output"] as? [[String: Any]] {
                let text = output.flatMap { $0["content"] as? [[String: Any]] ?? [] }
                    .compactMap { $0["text"] as? String ?? $0["refusal"] as? String }.joined()
                let complete = object["status"] as? String == "completed"
                return .init(text: text, completed: complete,
                    failure: complete ? nil : "API не завершил подсказку. Полученный текст может быть неполным.")
            }
            return .init()
        }
    }
}

public struct AnswerClient {
    public init() {}
    public func stream(configuration: APIConfiguration, input: String,
                       instructions: String = MeetingPrompt.instructions,
                       onDelta: @escaping @MainActor (String) -> Void) async throws {
        let request = try configuration.request(input: input, instructions: instructions)
        let session = URLSession(configuration: .ephemeral,
            delegate: APIRedirectPolicy(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let response = response as? HTTPURLResponse else {
            throw AnswerAPIError.message("API вернул неизвестный ответ.")
        }
        guard (200..<300).contains(response.statusCode) else {
            let message: String
            switch response.statusCode {
            case 301...308: message = "API перенаправляет запрос. Укажите конечный URL в настройках."
            case 400, 422: message = "API не принял параметры запроса. Проверьте модель и уровень размышлений. Если уровень не поддерживается, выберите «По умолчанию сервера»."
            case 401: message = "API не принял ключ. Проверьте его в настройках подключения."
            case 403: message = "API запретил доступ. Проверьте права ключа и доступность модели."
            case 404: message = "API не нашёл адрес или модель. Проверьте URL, формат API и название модели."
            case 429: message = "Достигнут лимит вашего API. Локальное распознавание продолжает работать."
            default: message = "Ошибка API (\(response.statusCode)). Проверьте настройки сервера."
            }
            throw AnswerAPIError.message(message)
        }
        var parser = SSEByteParser()
        var completed = false
        var receivedText = false
        func handle(_ payload: String) async throws {
            let event = try AnswerStreamDecoder.decode(payload, format: configuration.format)
            if !event.text.isEmpty { receivedText = true; await onDelta(event.text) }
            if let failure = event.failure { throw AnswerAPIError.message(failure) }
            completed = completed || event.completed
        }
        if response.mimeType?.lowercased() == "application/json" {
            var data = Data()
            for try await byte in bytes {
                try Task.checkCancellation()
                guard data.count < 2_000_000 else { throw AnswerAPIError.message("API вернул слишком большой ответ.") }
                data.append(byte)
            }
            guard let text = String(data: data, encoding: .utf8) else { throw AnswerAPIError.message("Не удалось прочитать ответ API.") }
            try await handle(text)
        } else {
            // AsyncBytes.lines drops blank separators on some macOS versions.
            // SSE needs those separators, so preserve them while decoding UTF-8 bytes.
            for try await byte in bytes {
                try Task.checkCancellation()
                if let payload = try parser.append(byte) { try await handle(payload) }
                if completed { break }
            }
            if !completed, let payload = try parser.finish() { try await handle(payload) }
        }
        guard completed else { throw AnswerAPIError.message("Соединение с API прервалось или формат ответа не совпадает с настройкой. Подсказка может быть неполной.") }
        guard receivedText else { throw AnswerAPIError.message("Модель вернула пустую подсказку. Проверьте модель и формат API.") }
    }
}

private final class APIRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // A configured endpoint must not forward the conversation or key to another address.
        completionHandler(nil)
    }
}
