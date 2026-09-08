import XCTest
import MeetingCore
@testable import MeetingAssist

private actor DownloadProbe {
    var starts = 0
    var callbacks: [@Sendable (SpeechModelProgress) -> Void] = []
    private var continuation: CheckedContinuation<Void, Error>?
    private var startWaiters: [(Int, CheckedContinuation<Void, Never>)] = []

    func run(progress: @escaping @Sendable (SpeechModelProgress) -> Void) async throws {
        starts += 1
        callbacks.append(progress)
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let ready = startWaiters.filter { $0.0 <= starts }
            startWaiters.removeAll { $0.0 <= starts }
            ready.forEach { $0.1.resume() }
        }
    }
    func waitForStart(_ count: Int = 1) async {
        guard starts < count else { return }
        await withCheckedContinuation { startWaiters.append((count, $0)) }
    }
    func finish(error: Error? = nil) {
        if let error { continuation?.resume(throwing: error) }
        else { continuation?.resume() }
        continuation = nil
    }
    func emit(_ fraction: Double, from index: Int = 0) {
        callbacks[index](SpeechModelProgress(fraction: fraction, message: "Downloading"))
    }
}

@MainActor
final class SpeechModelInstallerTests: XCTestCase {
    private func temporaryFolder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("InstallerTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testDuplicateClickDoesNotStartAnotherDownloadAndCancellationCanRetry() async throws {
        let root = try temporaryFolder(), probe = DownloadProbe()
        let installer = SpeechModelInstaller(destination: root, candidates: [root]) { _, progress in
            try await probe.run(progress: progress)
        }
        installer.download(); installer.download()
        await probe.waitForStart()
        let starts = await probe.starts
        XCTAssertEqual(starts, 1)
        XCTAssertTrue(installer.downloading)
        installer.cancel()
        XCTAssertTrue(installer.cancelling)
        XCTAssertTrue(installer.downloading, "Wait for the transfer to acknowledge cancellation before allowing another one")
        await probe.finish(error: CancellationError())
        await installer.waitForDownload()
        XCTAssertFalse(installer.downloading)
        XCTAssertFalse(installer.cancelling)
        XCTAssertFalse(installer.installed)
        XCTAssertNil(installer.error)
        XCTAssertTrue(installer.progress.message.hasPrefix("Загрузка отменена"))

        installer.download()
        await probe.waitForStart(2)
        await probe.emit(0.9, from: 0)
        await Task.yield()
        XCTAssertEqual(installer.progress.fraction, 0, "A callback from the cancelled transfer must not affect its replacement")
        await probe.finish(error: URLError(.notConnectedToInternet))
        await installer.waitForDownload()
        XCTAssertFalse(installer.installed)
        XCTAssertNotNil(installer.error)
        XCTAssertFalse(installer.downloading)
    }

    func testSuccessfulTransferWithoutCompleteFilesIsAnError() async throws {
        let root = try temporaryFolder()
        let installer = SpeechModelInstaller(destination: root, candidates: [root]) { _, progress in
            progress(.init(fraction: 1, message: "Done"))
        }
        installer.download()
        await installer.waitForDownload()
        await Task.yield()
        XCTAssertFalse(installer.installed)
        XCTAssertFalse(installer.downloading)
        XCTAssertNotNil(installer.error)
        XCTAssertLessThan(installer.progress.fraction, 1)
    }

    func testDemoNeverStartsNetworkInstallation() async throws {
        let root = try temporaryFolder(), probe = DownloadProbe()
        let installer = SpeechModelInstaller(destination: root, candidates: [root], preview: true) { _, progress in
            try await probe.run(progress: progress)
        }
        installer.download()
        await installer.waitForDownload()
        let starts = await probe.starts
        XCTAssertEqual(starts, 0)
        XCTAssertFalse(installer.downloading)
    }
}

@MainActor
final class RealModelDownloadTests: XCTestCase {
    func testDownloadAndValidateRealModelWhenExplicitlyEnabled() async throws {
        guard let path = ProcessInfo.processInfo.environment["MEETING_MODEL_DOWNLOAD_TEST_DIR"] else {
            throw XCTSkip("Set MEETING_MODEL_DOWNLOAD_TEST_DIR to test a real download outside the user's model cache")
        }
        let destination = URL(fileURLWithPath: path, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            XCTFail("Use a new destination so this check exercises the real transfer"); return
        }
        let installer = SpeechModelInstaller(destination: destination, candidates: [destination])
        installer.download()
        await installer.waitForDownload()
        XCTAssertNil(installer.error, installer.error ?? "")
        XCTAssertTrue(installer.installed)
        XCTAssertEqual(installer.installedDirectory, destination)
        XCTAssertEqual(installer.progress.fraction, 1)
        XCTAssertFalse(installer.downloading)
        try ParakeetEngine.validate(at: destination)
        // A later click must reuse the valid installation, without starting a second transfer.
        installer.download()
        XCTAssertFalse(installer.downloading)
    }
}
