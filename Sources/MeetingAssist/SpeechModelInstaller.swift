import Foundation
import Combine
import FluidAudio
import MeetingCore

struct SpeechModelProgress: Sendable {
    var fraction: Double
    var message: String
}

@MainActor
final class SpeechModelInstaller: ObservableObject {
    typealias Operation = @Sendable (URL, @escaping @Sendable (SpeechModelProgress) -> Void) async throws -> Void
    @Published private(set) var installedDirectory: URL?
    @Published private(set) var downloading = false
    @Published private(set) var cancelling = false
    @Published private(set) var progress = SpeechModelProgress(fraction: 0, message: "Модель не установлена")
    @Published private(set) var error: String?

    private let destination: URL
    private let candidates: [URL]
    private let preview: Bool
    private let operation: Operation
    private var task: Task<Void, Never>?
    private var generation = UUID()
    var installed: Bool { installedDirectory != nil }

    init(destination: URL = ParakeetModelFiles.directory, candidates: [URL] = ParakeetModelFiles.candidates,
         preview: Bool = false, operation: @escaping Operation = { destination, progress in
             try await ParakeetModelDownload.install(to: destination, progress: progress)
         }) {
        self.destination = destination; self.candidates = candidates; self.preview = preview; self.operation = operation
        refresh()
    }

    func refresh() {
        guard !downloading, !preview else { return }
        installedDirectory = ParakeetModelFiles.installed(in: candidates)
    }

    func download() {
        guard !preview, !downloading else { return }
        refresh()
        guard !installed else { return }
        downloading = true; cancelling = false; error = nil
        progress = SpeechModelProgress(fraction: 0, message: "Подключаюсь к хранилищу модели…")
        let id = UUID(); generation = id
        let operation = operation, destination = destination
        task = Task { [weak self] in
            guard let self else { return }
            do {
                try await operation(destination) { [weak self] update in
                    guard let self else { return }
                    Task { @MainActor in
                        guard self.generation == id, self.downloading, !self.cancelling else { return }
                        let fraction = update.fraction.isFinite ? min(0.99, max(0, update.fraction)) : 0
                        self.progress = SpeechModelProgress(fraction: max(self.progress.fraction, fraction), message: update.message)
                    }
                }
                guard self.generation == id else { return }
                self.installedDirectory = ParakeetModelFiles.installed(in: self.candidates)
                guard self.installed else { throw MeetingError.message("Не удалось проверить установленную модель. Попробуйте скачать ещё раз.") }
                self.progress = SpeechModelProgress(fraction: 1, message: "Модель установлена")
            } catch {
                guard self.generation == id else { return }
                self.installedDirectory = ParakeetModelFiles.installed(in: self.candidates)
                if self.installed {
                    self.progress = SpeechModelProgress(fraction: 1, message: "Модель установлена")
                } else if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                    self.progress = SpeechModelProgress(fraction: 0, message: "Загрузка отменена. Можно продолжить позже.")
                } else {
                    self.error = "Не удалось скачать модель: \(error.localizedDescription)"
                }
            }
            guard self.generation == id else { return }
            self.downloading = false; self.cancelling = false; self.task = nil
        }
    }

    func cancel() {
        guard downloading, !cancelling else { return }
        cancelling = true
        progress.message = "Останавливаю загрузку…"
        task?.cancel()
    }

    func waitForDownload() async { await task?.value }
}

enum ParakeetModelDownload {
    static func install(to destination: URL, progress: @escaping @Sendable (SpeechModelProgress) -> Void) async throws {
        if ParakeetModelFiles.isPresent(at: destination) { return }
        let stagingRoot = destination.deletingLastPathComponent().appendingPathComponent(".parakeet-v3-download", isDirectory: true)
        let staged = stagingRoot.appendingPathComponent(Repo.parakeetV3.folderName, isDirectory: true)
        try Task.checkCancellation()
        // Download-only avoids FluidAudio's load-error cache purge and keeps partial files for resume.
        try await ModelHub.download(.parakeetV3, to: stagingRoot, variant: ParakeetEncoderPrecision.int8.rawValue) { update in
            let message: String
            switch update.phase {
            case .listing: message = "Получаю список файлов модели…"
            case .downloading: message = "Скачиваю Parakeet v3…"
            case .compiling: message = "Подготавливаю модель…"
            }
            // ModelHub.download reserves its second half for a caller's Core ML validation.
            progress(SpeechModelProgress(fraction: min(0.9, update.fractionCompleted * 1.8), message: message))
        }
        try Task.checkCancellation()
        progress(SpeechModelProgress(fraction: 0.92, message: "Проверяю модель на этом Mac…"))
        do {
            try ParakeetEngine.validate(at: staged)
        } catch {
            // A cancelled check preserves resumable files. A failed Core ML check must
            // not leave an invalid cache that every subsequent retry would reuse.
            if !Task.isCancelled && !(error is CancellationError) {
                try? FileManager.default.removeItem(at: staged)
            }
            throw error
        }
        try Task.checkCancellation()
        progress(SpeechModelProgress(fraction: 0.98, message: "Устанавливаю модель…"))
        try ParakeetModelFiles.publish(staged: staged, to: destination)
        // Only our staging cache is removed after a successful install; existing FluidAudio models are untouched.
        try? FileManager.default.removeItem(at: stagingRoot)
    }
}
