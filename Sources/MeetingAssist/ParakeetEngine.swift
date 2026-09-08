import Foundation
import FluidAudio
import MeetingCore
@preconcurrency import CoreML

enum MeetingError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

actor ParakeetEngine {
    private var manager: AsrManager?
    static var modelDirectory: URL {
        ParakeetModelFiles.installed() ?? ParakeetModelFiles.directory
    }
    static var installed: Bool {
        ParakeetModelFiles.installed() != nil
    }

    static func validate(at directory: URL) throws {
        guard ParakeetModelFiles.isPresent(at: directory) else {
            throw MeetingError.message("Скачаны не все файлы Parakeet v3.")
        }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly
        for name in ParakeetModelFiles.modelNames {
            try Task.checkCancellation()
            _ = try MLModel(contentsOf: directory.appendingPathComponent(name), configuration: configuration)
        }
    }

    func prepare() async throws {
        guard manager == nil else { return }
        guard Self.installed else {
            throw MeetingError.message("Модель Parakeet v3 не установлена. Откройте «Настройки → Звук → Скачать модель».")
        }
        // Capture only loads local files. Network installation is a separate explicit settings action.
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuAndNeuralEngine
        let cpu = MLModelConfiguration()
        cpu.computeUnits = .cpuOnly
        let root = Self.modelDirectory
        let preprocessor = try MLModel(contentsOf: root.appendingPathComponent("Preprocessor.mlmodelc"), configuration: cpu)
        let encoder = try MLModel(contentsOf: root.appendingPathComponent("Encoder.mlmodelc"), configuration: configuration)
        let decoder = try MLModel(contentsOf: root.appendingPathComponent("Decoder.mlmodelc"), configuration: configuration)
        let joint = try MLModel(contentsOf: root.appendingPathComponent("JointDecisionv3.mlmodelc"), configuration: configuration)
        let raw = try JSONDecoder().decode([String: String].self,
            from: Data(contentsOf: root.appendingPathComponent("parakeet_v3_vocab.json")))
        var vocabulary: [Int: String] = [:]
        for (key, value) in raw { if let index = Int(key) { vocabulary[index] = value } }
        let models = AsrModels(encoder: encoder, preprocessor: preprocessor, decoder: decoder,
            joint: joint, configuration: configuration, vocabulary: vocabulary, version: .v3)
        let asr = AsrManager(config: .default)
        try await asr.loadModels(models)
        manager = asr
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        try await prepare()
        guard let manager, !samples.isEmpty else { return "" }
        let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        let gain: Float = peak > 0.0002 && peak < 0.5 ? min(0.5 / peak, 40) : 1
        let normalized = gain == 1 ? samples : samples.map { $0 * gain }
        // Each snapshot is independent; decoder history must not duplicate previous words.
        var state = TdtDecoderState.make()
        let result = try await manager.transcribe(normalized, decoderState: &state)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func transcribeFile(_ url: URL) async throws -> String {
        try await prepare()
        guard let manager else { throw MeetingError.message("Модель не загружена") }
        var state = TdtDecoderState.make()
        return try await manager.transcribe(url, decoderState: &state).text
    }
}
