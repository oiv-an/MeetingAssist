import Foundation

/// Models served by the local VoiceCapture server (OpenAI-compatible transcription API).
enum SpeechServerModel: String, CaseIterable, Identifiable {
    case gigaamV4 = "gigaam-v4"
    case gigaamV3 = "gigaam-v3"
    case parakeetV3 = "parakeet-v3"
    case fluidSpeechPro = "fluid-speech-pro"

    static let defaultModel = SpeechServerModel.gigaamV4
    var id: String { rawValue }
    var title: String {
        switch self {
        case .gigaamV4: "GigaAM v4 (русский, пунктуация)"
        case .gigaamV3: "GigaAM v3 (русский, пунктуация)"
        case .parakeetV3: "Parakeet v3 (25 языков)"
        case .fluidSpeechPro: "Fluid Speech Pro (25 языков)"
        }
    }
}

/// Local speech server client: POST {base}/v1/audio/transcriptions, multipart file+model → {"text": "..."}.
struct SpeechServerClient: Sendable {
    static let defaultURL = "http://127.0.0.1:8791"
    var baseURL: String
    var model: String

    private var base: URL? {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return URL(string: trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed)
    }

    func isAvailable() async -> Bool {
        guard let url = base?.appendingPathComponent("health") else { return false }
        var request = URLRequest(url: url, timeoutInterval: 1.5)
        request.httpMethod = "GET"
        guard let (_, response) = try? await Self.session.data(for: request),
            let http = response as? HTTPURLResponse
        else { return false }
        return (200..<300).contains(http.statusCode)
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        guard let url = base?.appendingPathComponent("v1/audio/transcriptions") else {
            throw MeetingError.message("Не указан адрес сервера распознавания.")
        }
        let boundary = "MeetingAssist-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(
                "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n"
            )
        }
        field("model", model)
        field("response_format", "json")
        body.append(
            "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"chunk.wav\"\r\nContent-Type: audio/wav\r\n\r\n"
        )
        body.append(Self.wav(samples))
        body.append("\r\n--\(boundary)--\r\n")
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue(
            "multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await Self.session.upload(for: request, from: body)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let text = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw MeetingError.message("Сервер распознавания ответил \(code): \(text)")
        }
        struct Reply: Decodable { let text: String }
        return try JSONDecoder().decode(Reply.self, from: data).text
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        configuration.connectionProxyDictionary = [:]
        return URLSession(configuration: configuration)
    }()

    /// 16 kHz mono 16-bit PCM WAV.
    static func wav(_ samples: [Float], sampleRate: Int = 16000) -> Data {
        var pcm = Data(capacity: samples.count * 2)
        for sample in samples {
            var value = Int16(max(-1, min(1, sample)) * Float(Int16.max)).littleEndian
            withUnsafeBytes(of: &value) { pcm.append(contentsOf: $0) }
        }
        var header = Data()
        func u32(_ v: UInt32) {
            var x = v.littleEndian
            withUnsafeBytes(of: &x) { header.append(contentsOf: $0) }
        }
        func u16(_ v: UInt16) {
            var x = v.littleEndian
            withUnsafeBytes(of: &x) { header.append(contentsOf: $0) }
        }
        header.append("RIFF")
        u32(UInt32(36 + pcm.count))
        header.append("WAVEfmt ")
        u32(16)
        u16(1)
        u16(1)
        u32(UInt32(sampleRate))
        u32(UInt32(sampleRate * 2))
        u16(2)
        u16(16)
        header.append("data")
        u32(UInt32(pcm.count))
        return header + pcm
    }
}

extension Data {
    fileprivate mutating func append(_ string: String) { append(Data(string.utf8)) }
}

/// Uses the local speech server when it answers; otherwise the built-in Parakeet v3 model.
actor SpeechRecognizer {
    enum Backend: Equatable {
        case server(String)
        case parakeet
    }

    private let parakeet = ParakeetEngine()
    private var client = SpeechServerClient(
        baseURL: SpeechServerClient.defaultURL, model: SpeechServerModel.defaultModel.rawValue)
    private var serverDownUntil: Date = .distantPast
    private(set) var backend: Backend = .parakeet

    func configure(url: String, model: String) {
        if client.baseURL != url || client.model != model { serverDownUntil = .distantPast }
        client = SpeechServerClient(baseURL: url, model: model)
    }

    /// Picks the backend before listening. Throws only when neither is usable.
    func prepare() async throws -> Backend {
        if await client.isAvailable() {
            serverDownUntil = .distantPast
            backend = .server(client.model)
            return backend
        }
        try await parakeet.prepare()
        backend = .parakeet
        return backend
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        guard !samples.isEmpty else { return "" }
        if Date() >= serverDownUntil {
            do {
                let text = try await client.transcribe(normalized(samples))
                backend = .server(client.model)
                return text
            } catch {
                // Server gone: use the built-in model and re-check the server in 15 seconds.
                serverDownUntil = Date().addingTimeInterval(15)
                guard ParakeetEngine.installed else { throw error }
            }
        }
        backend = .parakeet
        return try await parakeet.transcribe(samples)
    }

    private func normalized(_ samples: [Float]) -> [Float] {
        let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        let gain: Float = peak > 0.0002 && peak < 0.5 ? min(0.5 / peak, 40) : 1
        return gain == 1 ? samples : samples.map { $0 * gain }
    }
}
