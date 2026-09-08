import AppKit
@preconcurrency import AVFoundation
import ScreenCaptureKit
import MeetingCore

enum SystemAudioCaptureError: LocalizedError {
    case denied
    case unavailable(String, Int)

    static func classify(_ error: Error) -> SystemAudioCaptureError {
        let ns = error as NSError
        if SystemAudioFailure.isPermissionDenied(domain: ns.domain, code: ns.code) { return .denied }
        return .unavailable(ns.localizedDescription, ns.code)
    }

    var isPermissionDenied: Bool { if case .denied = self { return true }; return false }
    var errorDescription: String? {
        switch self {
        case .denied:
            return "macOS пока не предоставила доступ этой копии MeetingAssist. Если переключатель уже включён, перезапустите приложение и нажмите «Проверить доступ»."
        case .unavailable(let detail, let code):
            return "Не удалось подключить системный звук (\(code)): \(detail)"
        }
    }
}

final class MeetingAudioCapture: NSObject, SCStreamOutput, SCStreamDelegate,
    AVCaptureAudioDataOutputSampleBufferDelegate {
    var onSamples: ((Speaker, [Float]) -> Void)?
    var onFailure: (@Sendable (String) -> Void)?
    private var screenStream: SCStream?
    private var microphoneSession: AVCaptureSession?
    private var microphoneErrorObserver: NSObjectProtocol?
    private let callbackQueue = DispatchQueue(label: "pro.ivol.meeting.audio")
    private let sessionQueue = DispatchQueue(label: "pro.ivol.meeting.session")
    private var systemConverter: AVAudioConverter?
    private var conversionFailed = false

    static var microphones: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external],
            mediaType: .audio, position: .unspecified).devices.filter {
                !$0.uniqueID.hasPrefix("CADefaultDeviceAggregate")
            }
    }

    func start(mode: CaptureMode, microphoneUID: String) async throws {
        conversionFailed = false
        if mode.usesMicrophone {
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            guard allowed else {
                throw MeetingError.message("Разрешите микрофон для MeetingAssist в Системных настройках → Конфиденциальность и безопасность → Микрофон.")
            }
        }
        do {
            if mode.usesSystemAudio { try await startSystemAudio() }
            if mode.usesMicrophone { try await startMicrophone(uid: microphoneUID) }
        } catch {
            await stop()
            throw error
        }
    }

    func stop() async {
        if let observer = microphoneErrorObserver {
            NotificationCenter.default.removeObserver(observer)
            microphoneErrorObserver = nil
        }
        if let stream = screenStream {
            screenStream = nil
            try? await stream.stopCapture()
        }
        if let session = microphoneSession {
            microphoneSession = nil
            await withCheckedContinuation { continuation in
                sessionQueue.async { session.stopRunning(); continuation.resume() }
            }
        }
        // Drain callbacks before the controller commits the remaining utterances.
        await withCheckedContinuation { continuation in
            callbackQueue.async(execute: DispatchWorkItem {
                self.systemConverter = nil
                continuation.resume()
            })
        }
    }

    private func startMicrophone(uid: String) async throws {
        let devices = Self.microphones
        let selected = devices.first { $0.uniqueID == uid }
        let system = AVCaptureDevice.default(for: .audio)
        guard let device = selected ?? devices.first(where: { $0.uniqueID == system?.uniqueID }) ?? devices.first else {
            throw MeetingError.message("Микрофон не найден. Подключите его или выберите другой вход.")
        }
        let session = AVCaptureSession()
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw MeetingError.message("Не удалось подключить выбранный микрофон.") }
        session.addInput(input)
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        output.setSampleBufferDelegate(self, queue: callbackQueue)
        guard session.canAddOutput(output) else { throw MeetingError.message("Не удалось настроить звук микрофона.") }
        session.addOutput(output)
        let failureCallback = onFailure
        microphoneErrorObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil
        ) { notification in
            let error = notification.userInfo?[AVCaptureSessionErrorKey] as? Error
            failureCallback?("Микрофон остановился: \(error?.localizedDescription ?? "проверьте подключение устройства")")
        }
        microphoneSession = session
        await withCheckedContinuation { continuation in
            sessionQueue.async { session.startRunning(); continuation.resume() }
        }
        guard session.isRunning else { throw MeetingError.message("Микрофон не начал передавать звук.") }
    }

    private func startSystemAudio() async throws {
        let content: SCShareableContent
        do { content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) }
        catch { throw SystemAudioCaptureError.classify(error) }
        guard let display = content.displays.first else { throw MeetingError.message("Не найден дисплей для захвата звука Mac.") }
        let ownApps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48000
        config.channelCount = 1
        config.width = 2; config.height = 2
        config.minimumFrameInterval = CMTime(seconds: 1, preferredTimescale: 600)
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        // Only subscribe to audio; screen frames are neither received nor saved.
        do {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: callbackQueue)
            screenStream = stream
            try await stream.startCapture()
        } catch { throw SystemAudioCaptureError.classify(error) }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        do {
            let buffer = try pcmBuffer(sampleBuffer)
            guard buffer.format.sampleRate == 16000, buffer.format.channelCount == 1,
                  let data = buffer.floatChannelData else {
                throw MeetingError.message("Микрофон передал неподдерживаемый формат звука.")
            }
            onSamples?(.me, Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength))))
        } catch { reportConversion(error) }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                of outputType: SCStreamOutputType) {
        guard outputType == .audio, sampleBuffer.isValid else { return }
        do {
            let buffer = try pcmBuffer(sampleBuffer)
            guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000,
                                            channels: 1, interleaved: false) else { return }
            if systemConverter == nil || systemConverter?.inputFormat != buffer.format {
                systemConverter = AVAudioConverter(from: buffer.format, to: format)
            }
            guard let converter = systemConverter,
                  let converted = AVAudioPCMBuffer(pcmFormat: format,
                    frameCapacity: AVAudioFrameCount(ceil(Double(buffer.frameLength) * 16000 / buffer.format.sampleRate)) + 256) else {
                throw MeetingError.message("Не удалось преобразовать звук Mac.")
            }
            var used = false
            var conversionError: NSError?
            let status = converter.convert(to: converted, error: &conversionError) { _, inputStatus in
                if used { inputStatus.pointee = .noDataNow; return nil }
                used = true; inputStatus.pointee = .haveData
                return buffer
            }
            if let conversionError { throw conversionError }
            guard status != .error, let data = converted.floatChannelData else {
                throw MeetingError.message("Ошибка преобразования системного аудио.")
            }
            if converted.frameLength > 0 {
                onSamples?(.remote, Array(UnsafeBufferPointer(start: data[0], count: Int(converted.frameLength))))
            }
        } catch { reportConversion(error) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onFailure?("Захват звука Mac остановился: \(error.localizedDescription)")
    }

    private func reportConversion(_ error: Error) {
        guard !conversionFailed else { return }
        conversionFailed = true
        onFailure?(error.localizedDescription)
    }

    private func pcmBuffer(_ sample: CMSampleBuffer) throws -> AVAudioPCMBuffer {
        guard let description = sample.formatDescription else {
            throw MeetingError.message("Неизвестный формат аудио.")
        }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        var size = 0
        let firstStatus = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(sample,
            bufferListSizeNeededOut: &size, bufferListOut: nil, bufferListSize: 0,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, blockBufferOut: nil)
        guard size > 0, firstStatus == noErr || firstStatus == kCMSampleBufferError_ArrayTooSmall else {
            throw MeetingError.message("Пустой аудиобуфер.")
        }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        defer { raw.deallocate() }
        let list = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
        var block: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(sample,
            bufferListSizeNeededOut: nil, bufferListOut: list, bufferListSize: size,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, blockBufferOut: &block)
        guard status == noErr,
              let copy = AVAudioPCMBuffer(pcmFormat: format,
                frameCapacity: AVAudioFrameCount(sample.numSamples)) else {
            throw MeetingError.message("Не удалось прочитать аудиобуфер.")
        }
        copy.frameLength = AVAudioFrameCount(sample.numSamples)
        let sources = UnsafeMutableAudioBufferListPointer(list)
        let destinations = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        guard sources.count == destinations.count else { throw MeetingError.message("Ошибка каналов аудио.") }
        for index in sources.indices {
            guard let source = sources[index].mData, let destination = destinations[index].mData,
                  sources[index].mDataByteSize <= destinations[index].mDataByteSize else {
                throw MeetingError.message("Повреждённый аудиобуфер.")
            }
            memcpy(destination, source, Int(sources[index].mDataByteSize))
        }
        return copy
    }
}
