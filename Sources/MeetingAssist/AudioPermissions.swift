import AppKit
import AVFoundation
import CoreGraphics
import SwiftUI
import MeetingCore

private final class ProbeSamples {
    private let lock = NSLock()
    private var count = 0
    private var peak: Float = 0
    private var failure: String?
    func append(_ samples: [Float]) {
        lock.lock(); defer { lock.unlock() }
        count += samples.count
        peak = max(peak, samples.reduce(Float(0)) { max($0, abs($1)) })
    }
    func fail(_ message: String) { lock.lock(); defer { lock.unlock() }; failure = message }
    var result: (samples: Int, peak: Float, failure: String?) {
        lock.lock(); defer { lock.unlock() }; return (count, peak, failure)
    }
}

@MainActor
final class AudioPermissions: ObservableObject {
    enum Kind { case systemAudio, microphone }
    @Published private(set) var access = CapturePermissions()
    @Published private(set) var requesting = false
    @Published private(set) var message: String?
    @Published private(set) var probeSamples = 0
    @Published private(set) var probePeak: Float = 0
    private var preview: Bool
    private var confirmedByCapture = false
    private var captureInUse = false

    init(preview: Bool = false) {
        self.preview = preview
        refresh()
    }

    func leavePreview() { preview = false; refresh() }

    func refresh() {
        guard !preview else { return }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: access.microphone = .granted
        case .denied: access.microphone = .denied
        case .restricted: access.microphone = .restricted
        case .notDetermined: access.microphone = .notDetermined
        @unknown default: access.microphone = .denied
        }
        if access.systemAudioState != .checking {
            if CGPreflightScreenCaptureAccess() { access.systemAudioState = .available }
            else if !confirmedByCapture && access.systemAudioState == .available { access.systemAudioState = .unchecked }
        }
    }

    func captureStarted() {
        captureInUse = true
        confirmedByCapture = true
        access.systemAudioState = .available
        message = nil
    }

    func captureStopped() { captureInUse = false }

    func captureFailed(_ error: SystemAudioCaptureError) {
        captureInUse = false; confirmedByCapture = false
        access.systemAudioState = error.isPermissionDenied ? .denied : .unavailable
        message = error.localizedDescription
    }

    func checkSystemAudio() async {
        guard !preview, !requesting else { return }
        if captureInUse { captureStarted(); return }
        requesting = true
        access.systemAudioState = .checking
        message = nil; probeSamples = 0; probePeak = 0
        let input = MeetingAudioCapture()
        let metrics = ProbeSamples()
        input.onSamples = { _, samples in metrics.append(samples) }
        input.onFailure = { metrics.fail($0) }
        do {
            try await input.start(mode: .system, microphoneUID: "")
            try await Task.sleep(nanoseconds: 800_000_000)
            await input.stop()
            let result = metrics.result
            if let failure = result.failure { throw SystemAudioCaptureError.unavailable(failure, 0) }
            probeSamples = result.samples; probePeak = result.peak
            confirmedByCapture = true
            access.systemAudioState = .available
            message = "Доступ подтверждён захватом звука. Можно начинать встречу."
        } catch {
            await input.stop()
            captureFailed((error as? SystemAudioCaptureError) ?? .classify(error))
        }
        requesting = false
    }

    func request(_ kind: Kind) {
        guard !requesting, !preview else { return }
        message = nil
        switch kind {
        case .systemAudio:
            Task { await checkSystemAudio() }
        case .microphone:
            refresh()
            guard access.microphone == .notDetermined else { openSettings(.microphone); return }
            lowerAppWindows()
            requesting = true
            Task {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                requesting = false
                refresh()
                if access.microphone != .granted { openSettings(.microphone) }
            }
        }
    }

    func openSettings(_ kind: Kind) {
        guard !preview else { return }
        lowerAppWindows()
        let pane = kind == .systemAudio ? "Privacy_ScreenCapture" : "Privacy_Microphone"
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
        if !NSWorkspace.shared.open(url) {
            message = "Откройте Системные настройки → Конфиденциальность и безопасность → " +
                (kind == .systemAudio ? "Запись экрана и системного аудио." : "Микрофон.")
        }
    }

    private func lowerAppWindows() {
        for window in NSApp.windows where window.isVisible { window.level = .normal }
    }
}
