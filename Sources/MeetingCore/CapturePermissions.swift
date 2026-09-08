import Foundation

public enum CaptureMode: String, CaseIterable, Identifiable {
    case system, both, microphone
    public var id: String { rawValue }
    public var usesSystemAudio: Bool { self != .microphone }
    public var usesMicrophone: Bool { self != .system }
    public var label: String {
        switch self {
        case .system: return "Только звук Mac"
        case .both: return "Звук Mac + микрофон"
        case .microphone: return "Только микрофон"
        }
    }
    public var explanation: String {
        switch self {
        case .system: return "Слушаю то, что воспроизводит Mac: Zoom, Meet, Telegram и другие приложения."
        case .both: return "Слушаю звук приложений и ваш голос через выбранный микрофон."
        case .microphone: return "Слушаю только выбранный микрофон. Звук приложений сюда не поступает."
        }
    }
}

public enum MicrophoneAccess: Equatable {
    case notDetermined, denied, restricted, granted
}

public enum SystemAudioAccess: String, Equatable {
    case unchecked, checking, available, denied, unavailable
}

public struct CapturePermissions: Equatable {
    public var systemAudioState: SystemAudioAccess
    public var systemAudio: Bool { systemAudioState == .available }
    public var microphone: MicrophoneAccess
    public init(systemAudio: Bool = false, microphone: MicrophoneAccess = .notDetermined) {
        self.systemAudioState = systemAudio ? .available : .unchecked
        self.microphone = microphone
    }
    public func allows(_ mode: CaptureMode) -> Bool {
        (!mode.usesSystemAudio || systemAudio) && (!mode.usesMicrophone || microphone == .granted)
    }

    // A negative preflight is inconclusive after a grant or app update.
    // ScreenCaptureKit makes the final access decision when capture starts.
    public func canAttemptCapture(_ mode: CaptureMode) -> Bool {
        !mode.usesMicrophone || (microphone != .denied && microphone != .restricted)
    }
}

public enum SystemAudioFailure {
    public static func isPermissionDenied(domain: String, code: Int) -> Bool {
        domain == "com.apple.ScreenCaptureKit.SCStreamErrorDomain" && code == -3801
    }
}
