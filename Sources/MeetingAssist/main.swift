import AppKit
import Combine
import CoreGraphics
import Foundation
import MeetingCore
import SwiftUI

let arguments = CommandLine.arguments
if let index = arguments.firstIndex(of: "--test-export"), arguments.count > index + 1 {
    let folder = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
    Task { @MainActor in
        do {
            try await ExportCheck.run(folder: folder)
            exit(0)
        } catch {
            fputs("EXPORT_MODEL_FAILED: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
    dispatchMain()
}
if let index = arguments.firstIndex(of: "--test-batching"), arguments.count > index + 1 {
    let format: APIFormat = arguments.contains("--responses") ? .responses : .chatCompletions
    let journalFolder = arguments.firstIndex(of: "--journal-fixture").flatMap {
        arguments.count > $0 + 1 ? URL(fileURLWithPath: arguments[$0 + 1], isDirectory: true) : nil
    }
    Task { @MainActor in
        do {
            try await BatchingCheck.run(
                baseURL: arguments[index + 1], format: format, journalFolder: journalFolder)
            exit(0)
        } catch {
            fputs("BATCHING_MODEL_FAILED: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
    dispatchMain()
}
if let index = arguments.firstIndex(of: "--test-api"), arguments.count > index + 1 {
    let format: APIFormat = arguments.contains("--responses") ? .responses : .chatCompletions
    var effort: ReasoningEffort = .serverDefault
    if let effortIndex = arguments.firstIndex(of: "--reasoning") {
        guard arguments.count > effortIndex + 1,
            let value = ReasoningEffort(rawValue: arguments[effortIndex + 1])
        else {
            fputs("Unknown reasoning effort\n", stderr)
            exit(2)
        }
        effort = value
    }
    let configuration = APIConfiguration(
        url: arguments[index + 1], format: format, model: "fixture-model",
        reasoningEffort: effort)
    Task {
        do {
            try await AnswerClient().stream(
                configuration: configuration,
                input: "Тестовый вопрос.", instructions: "Проверка подключения."
            ) { print("API_DELTA: \($0)") }
            print("API_TEST_OK")
            exit(0)
        } catch {
            fputs("API_TEST_FAILED: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
    dispatchMain()
}
if let index = arguments.firstIndex(of: "--transcribe"), arguments.count > index + 1 {
    let file = URL(fileURLWithPath: arguments[index + 1])
    Task {
        do {
            let engine = ParakeetEngine()
            let start = Date()
            let text = try await engine.transcribeFile(file)
            print("LOCAL_TRANSCRIPT: \(text)")
            print(String(format: "TOTAL_SECONDS: %.2f", Date().timeIntervalSince(start)))
            if arguments.contains("--benchmark") {
                for index in 1...3 {
                    let passStart = Date()
                    let repeated = try await engine.transcribeFile(file)
                    print(
                        String(
                            format: "WARM_PASS_%d_SECONDS: %.3f", index,
                            Date().timeIntervalSince(passStart)))
                    guard repeated == text else {
                        fputs("Transcript changed between passes\n", stderr)
                        exit(3)
                    }
                }
            }
            exit(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 2 : 0)
        } catch {
            fputs("Local transcription failed: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
    dispatchMain()
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private var model: MeetingModel?
    private var presentation: MeetingWindowController?
    private var launchReportPath: String?
    private var permissionObserver: AnyCancellable?
    private var credentialObserver: AnyCancellable?
    private var modelDownloadObserver: AnyCancellable?
    private var appearanceObserver: AnyCancellable?
    private var reportTask: DispatchWorkItem?
    private var demonstration = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let snapshot = arguments.firstIndex(of: "--snapshot").flatMap {
            arguments.count > $0 + 1 ? arguments[$0 + 1] : nil
        }
        let demo =
            snapshot != nil || arguments.contains("--demo") || arguments.contains("--test-overlay")
            || arguments.contains("--test-transcript")
        demonstration = demo
        let model = MeetingModel(loadSettings: !demo)
        self.model = model
        if demo { model.loadDemo() }
        if demo
            && (arguments.contains("--overlay-preview")
                || arguments.contains("--overlay-transcript-preview"))
        {
            model.appearance.mode = .compact
            model.appearance.showsTranscript = arguments.contains("--overlay-transcript-preview")
            if arguments.contains("--overlay-small-preview") {
                model.appearance.width = 380
                model.appearance.height = 390
            }
            if arguments.contains("--overlay-collapsed-preview") {
                model.appearance.collapsed = true
            }
            if arguments.contains("--overlay-large-text-preview") { model.appearance.fontSize = 24 }
        }
        if demo && arguments.contains("--audio-settings-preview") { model.mode = .both }
        if demo && arguments.contains("--compact-controls-preview") {
            model.mode = .both
            model.autoSendBlockCount = 100
            model.status = "Прослушивание остановлено"
        }
        if arguments.contains("--system-audio") && !demo {
            model.mode = .system
            model.saveCaptureMode()
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered,
            defer: false)
        self.window = window
        let version =
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? "0.10.0"
        window.title = "На встрече · MeetingAssist \(version)"
        window.minSize = NSSize(width: 800, height: 740)
        if demo && arguments.contains("--narrow-preview") {
            window.setContentSize(NSSize(width: 800, height: 740))
        }
        window.appearance = NSAppearance(named: .darkAqua)
        window.level = model.alwaysOnTop ? .floating : .normal
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.delegate = self
        let settingsPreview =
            demo
            && (arguments.contains("--settings-preview")
                || arguments.contains("--audio-settings-preview")
                || arguments.contains("--export-settings-preview")
                || arguments.contains("--appearance-settings-preview"))
        if settingsPreview {
            window.setContentSize(NSSize(width: 600, height: 650))
            window.contentView = NSHostingView(
                rootView: SettingsView(
                    model: model,
                    initialSection: arguments.contains("--appearance-settings-preview")
                        ? .appearance
                        : (arguments.contains("--export-settings-preview")
                            ? .saving
                            : (arguments.contains("--audio-settings-preview") ? .audio : .api))))
        } else {
            window.contentView = NSHostingView(
                rootView: MeetingView(model: model) { [weak window] pinned in
                    window?.level = pinned ? .floating : .normal
                })
        }
        window.center()
        if settingsPreview {
            window.makeKeyAndOrderFront(nil)
        } else {
            let presentation = MeetingWindowController(model: model, fullWindow: window)
            self.presentation = presentation
            presentation.presentCurrent()
        }
        NSApp.activate(ignoringOtherApps: true)
        let menu = NSMenu()
        let item = NSMenuItem()
        menu.addItem(item)
        let appMenu = NSMenu()
        let settingsItem = NSMenuItem(
            title: "Настройки…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        let displayItem = NSMenuItem(
            title: "Переключить вид окна", action: #selector(toggleDisplay), keyEquivalent: "m")
        displayItem.keyEquivalentModifierMask = [.command, .shift]
        displayItem.target = self
        appMenu.addItem(displayItem)
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Завершить MeetingAssist", action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q")
        item.submenu = appMenu
        let editItem = NSMenuItem(title: "Правка", action: nil, keyEquivalent: "")
        let edit = NSMenu(title: "Правка")
        edit.addItem(
            withTitle: "Копировать", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(
            withTitle: "Выбрать всё", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        menu.addItem(editItem)
        NSApp.mainMenu = menu
        if arguments.contains("--open-settings") && !demo {
            DispatchQueue.main.async { model.showSettings = true }
        }
        if let index = arguments.firstIndex(of: "--launch-report"), arguments.count > index + 1 {
            launchReportPath = arguments[index + 1]
            permissionObserver = model.permissions.objectWillChange.sink { [weak self] in
                self?.scheduleLaunchReport()
            }
            credentialObserver = model.$credentialsReady.sink { [weak self] _ in
                self?.scheduleLaunchReport()
            }
            modelDownloadObserver = model.speechModel.objectWillChange.sink { [weak self] in
                self?.scheduleLaunchReport()
            }
            appearanceObserver = model.$appearance.sink { [weak self] _ in
                self?.scheduleLaunchReport()
            }
            scheduleLaunchReport()
        }
        if arguments.contains("--probe-system-audio") && !demo {
            Task { await model.permissions.checkSystemAudio() }
        }
        if arguments.contains("--test-overlay"), let presentation {
            Task { @MainActor in
                do {
                    try await OverlayCheck.run(controller: presentation)
                    NSApp.terminate(nil)
                } catch {
                    fputs("OVERLAY_CHECK_FAILED: \(error.localizedDescription)\n", stderr)
                    exit(2)
                }
            }
        }
        if let index = arguments.firstIndex(of: "--test-transcript"), arguments.count > index + 1 {
            window.orderOut(nil)
            Task { @MainActor in
                do {
                    try await TranscriptScrollCheck.run(
                        folder: URL(fileURLWithPath: arguments[index + 1], isDirectory: true))
                    NSApp.terminate(nil)
                } catch {
                    fputs("TRANSCRIPT_SCROLL_FAILED: \(error.localizedDescription)\n", stderr)
                    exit(2)
                }
            }
        }
        if let snapshot {
            if arguments.contains("--streaming-answer-preview") {
                Task { await previewAnswerScrolling(model: model, snapshot: snapshot) }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                    do {
                        try self?.writeSnapshot(snapshot)
                        NSApp.terminate(nil)
                    } catch {
                        fputs("Snapshot failed\n", stderr)
                        exit(2)
                    }
                }
            }
        }
    }

    private func writeSnapshot(_ path: String) throws {
        try captureWindow(presentation?.visibleWindow ?? window, to: path)
        if let transcript = presentation?.transcriptPanel, transcript.isVisible {
            let sibling =
                URL(fileURLWithPath: path).deletingPathExtension().path + "-распознавание.png"
            try captureWindow(transcript, to: sibling)
        }
    }

    private func captureWindow(_ window: NSWindow?, to path: String) throws {
        guard let view = window?.contentView,
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else {
            throw CocoaError(.fileWriteUnknown)
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: URL(fileURLWithPath: path))
        print("UI_SNAPSHOT_OK: \(path)")
    }

    private func previewAnswerScrolling(model: MeetingModel, snapshot: String) async {
        // Synthetic streaming fixture only; no API calls, credentials, or audio.
        do {
            for index in 1...12 {
                let id = UUID()
                model.answerHistory.begin(id: id, question: "Предыдущая задача №\(index)")
                model.answerHistory.append(
                    "Решение №\(index): согласовать критерий приёмки.", to: id)
                model.answerHistory.finish(id: id)
            }
            let first = UUID()
            model.answering = true
            model.answerHistory.begin(id: first, question: "Что нужно сделать?")
            for line in [
                "- Выбрать метрику.\n", "- Зафиксировать исходный результат.\n",
                "- Согласовать критерий успеха.",
            ] {
                model.answerHistory.append(line, to: first)
                try await Task.sleep(nanoseconds: 180_000_000)
            }
            model.answerHistory.finish(id: first)
            model.answering = false
            try await Task.sleep(nanoseconds: 300_000_000)
            try writeSnapshot(snapshot)
            let second = UUID()
            model.answering = true
            model.answerHistory.begin(id: second, question: "Когда замерять результат?")
            model.answerHistory.append("До запуска и после завершения пилота.", to: second)
            model.answerHistory.finish(id: second)
            model.answering = false
            try await Task.sleep(nanoseconds: 300_000_000)
            let next = URL(fileURLWithPath: snapshot).deletingPathExtension().path + "-новый.png"
            try writeSnapshot(next)
            NSApp.terminate(nil)
        } catch {
            fputs("Scrolling preview failed\n", stderr)
            exit(2)
        }
    }

    // A floating NSPanel is not counted as an ordinary application window by AppKit.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        presentation == nil
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.needsSaveBeforeClosing else { return .terminateNow }
        Task {
            let saved = await model.waitForExportBeforeClosing()
            if !saved { window?.makeKeyAndOrderFront(nil) }
            sender.reply(toApplicationShouldTerminate: saved)
        }
        return .terminateLater
    }

    @objc private func openSettings() { model?.showSettings = true }
    @objc private func toggleDisplay() {
        guard let model else { return }
        model.appearance.mode = model.appearance.mode == .full ? .compact : .full
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool)
        -> Bool
    {
        presentation?.presentCurrent()
        return true
    }

    private func scheduleLaunchReport() {
        reportTask?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.writeLaunchReport() }
        reportTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: task)
    }

    private func writeLaunchReport() {
        guard let path = launchReportPath, let window, let model else { return }
        let report: [String: Any] = [
            "pid": ProcessInfo.processInfo.processIdentifier,
            "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
                as? String ?? "",
            "reasoningEffort": model.reasoningEffort.rawValue,
            "credentialDialogsDisabled": KeychainStore.disableUserInteraction(),
            "credentialsReady": model.credentialsReady,
            "speechModelInstalled": model.speechModel.installed,
            "speechModelDownloading": model.speechModel.downloading,
            "apiKeyAvailable": !model.apiKey.isEmpty,
            "credentialNotice": model.credentialNotice ?? "",
            "autoSendBlockCount": model.autoSendBlockCount,
            "automaticSending": model.automatic,
            "windowTitle": window.title,
            "displayMode": model.appearance.mode.rawValue,
            "compactWindowVisible": presentation?.panel?.isVisible == true,
            "compactWindowOpaque": presentation?.panel?.isOpaque ?? false,
            "transcriptWindowVisible": presentation?.transcriptPanel?.isVisible == true,
            "transcriptWindowOpaque": presentation?.transcriptPanel?.isOpaque ?? false,
            "settingsRequested": model.showSettings,
            "settingsSheetVisible": window.sheets.contains(where: { $0.isVisible }),
            "demo": demonstration,
            "screenPreflight": demonstration ? false : CGPreflightScreenCaptureAccess(),
            "systemAudioState": model.permissions.access.systemAudioState.rawValue,
            "probeSamples": model.permissions.probeSamples,
            "probePeak": model.permissions.probePeak,
            "captureMessage": model.permissions.message ?? "",
        ]
        if let data = try? JSONSerialization.data(
            withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        {
            try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model?.permissions.refresh()
        model?.speechModel.refresh()
        window?.level = model?.alwaysOnTop == true ? .floating : .normal
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
