import AppKit
import Combine
import MeetingCore
import SwiftUI

@MainActor
final class MeetingModel: ObservableObject {
    enum State { case idle, preparing, listening, stopping }
    @Published var state: State = .idle
    @Published var status = "Готов к встрече"
    @Published var error: String?
    @Published var answerError: String?
    @Published var settingsError: String?
    @Published var savingSettings = false
    @Published private(set) var exportFolder: URL?
    @Published private(set) var isExporting = false
    @Published private(set) var exportNotice: String?
    @Published private(set) var exportError: String?
    @Published private(set) var exportedFiles: MeetingExportFiles?
    @Published var store = TranscriptStore()
    @Published var answerHistory = AnswerHistory()
    private(set) var aiInteractions = AIInteractionLog()
    @Published var answering = false
    @Published var remoteLevel: Float = 0
    @Published var micLevel: Float = 0
    @Published var showSettings = false
    @Published var settingsSection: SettingsView.Section = .api
    @Published var showTranscript = true
    @Published var appearance = MeetingAppearance() {
        didSet {
            if savesAppearance && !isDemo && appearance != oldValue {
                appearance.save(to: defaults)
            }
        }
    }
    @Published var isDemo = false
    @Published var profiles: [ConversationProfile] = ConversationProfileStore.defaults()
    @Published var activeProfileID = UUID()
    @Published private(set) var translationEnabled = false
    /// Non-nil while the system language download prompt should be shown.
    @Published private(set) var translationDownload: TranslationDirection?
    @Published private(set) var translationNotice: String?
    private let translator = LocalTranslator()
    private var pendingTranslations: [TranscriptLine] = []
    private var attemptedDownloads: Set<String> = []

    var activeProfile: ConversationProfile? { profiles.first { $0.id == activeProfileID } }
    /// Context of the active profile. Kept as a property so prompts and exports stay unchanged.
    var brief: String {
        get { activeProfile?.brief ?? "" }
        set {
            guard let index = profiles.firstIndex(where: { $0.id == activeProfileID }) else {
                return
            }
            profiles[index].brief = newValue
        }
    }
    @Published var mode: CaptureMode = .system
    @Published var microphoneUID = ""
    @Published var automatic = true
    @Published var autoSendBlockCount = 1
    @Published private(set) var batches = TranscriptBatcher()
    @Published private(set) var requestCount = 0
    @Published private(set) var lastRequestAt: Date?
    @Published private(set) var lastRequestBlockCount = 0
    @Published var alwaysOnTop = true
    @Published var highSensitivity = false
    @Published var apiURL = ""
    @Published var apiFormat: APIFormat = .chatCompletions
    @Published var reasoningEffort: ReasoningEffort = .serverDefault
    @Published var answerModel = ""
    @Published var apiKey = ""
    @Published private(set) var credentialNotice: String?
    @Published private(set) var credentialsReady = false
    @Published var manualQuestion = ""
    @Published var asrSeconds: Double?
    @Published var speechServerURL = SpeechServerClient.defaultURL
    @Published var speechServerModel = SpeechServerModel.defaultModel.rawValue
    @Published private(set) var speechBackend = ""
    let permissions: AudioPermissions
    let speechModel: SpeechModelInstaller

    private let engine = SpeechRecognizer()
    private var capture: MeetingAudioCapture?
    private var runID = UUID()
    private var timer: Timer?
    private var segmenters: [Speaker: SpeechSegmenter] = [:]
    private var finalJobs: [(Speaker, SpeechChunk)] = []
    private var previews: [Speaker: SpeechChunk] = [:]
    private var recognizing = false
    private var nextPreviewSpeaker: Speaker = .remote
    private var recognitionTask: Task<Void, Never>?
    private var answerTask: Task<Void, Never>?
    private var answerID = UUID()
    private var lastSuccessfulAnswer = ""
    private var startedAt: Date?
    private var lastLevelUpdate: [Speaker: Date] = [:]
    private var receivedSamples: [Speaker: Int] = [:]
    private var overloadReported = false
    private var permissionsObserver: AnyCancellable?
    private var speechModelObserver: AnyCancellable?
    private let defaults: UserDefaults
    private let savesAppearance: Bool
    private var credentialLoads: [String: Task<String, Error>] = [:]
    private var credentialFailure: String?
    private var meetingID = UUID()
    private var exportTask: Task<MeetingExportFiles, Error>?
    private var lastSavedSignature = ""
    private var lastAutosaveAt = Date.distantPast

    init(loadSettings: Bool = true, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        savesAppearance = loadSettings
        KeychainStore.disableUserInteraction()
        permissions = AudioPermissions(preview: !loadSettings)
        speechModel = SpeechModelInstaller(preview: !loadSettings)
        permissionsObserver = permissions.objectWillChange.sink { [weak self] in
            self?.objectWillChange.send()
        }
        speechModelObserver = speechModel.objectWillChange.sink { [weak self] in
            self?.objectWillChange.send()
        }
        guard loadSettings else { return }
        appearance = MeetingAppearance.load(from: defaults)
        exportFolder = MeetingExportFolder.load(from: defaults)
        let saved = ConversationProfileStore.load(from: defaults)
        profiles = saved.profiles
        activeProfileID = saved.activeID
        translationEnabled = activeProfile?.translate ?? false
        mode = CaptureMode(rawValue: defaults.string(forKey: "captureMode") ?? "") ?? .system
        microphoneUID = defaults.string(forKey: "microphoneUID") ?? ""
        automatic = defaults.object(forKey: "automatic") as? Bool ?? true
        autoSendBlockCount = min(
            100, max(1, defaults.object(forKey: "autoSendBlockCount") as? Int ?? 1))
        alwaysOnTop = defaults.object(forKey: "alwaysOnTop") as? Bool ?? true
        highSensitivity = defaults.bool(forKey: "highSensitivity")
        speechServerURL =
            defaults.string(forKey: "speechServerURL") ?? SpeechServerClient.defaultURL
        speechServerModel =
            defaults.string(forKey: "speechServerModel") ?? SpeechServerModel.defaultModel.rawValue
        answerModel = defaults.string(forKey: "answerModel") ?? ""
        apiURL = defaults.string(forKey: "apiURL") ?? ""
        apiFormat =
            APIFormat(rawValue: defaults.string(forKey: "apiFormat") ?? "") ?? .chatCompletions
        reasoningEffort =
            ReasoningEffort(rawValue: defaults.string(forKey: "reasoningEffort") ?? "")
            ?? .serverDefault
        let configuration = apiConfiguration
        Task { _ = try? await configurationWithKey(configuration) }
    }

    var canStart: Bool { state == .idle && !permissions.requesting && !speechModel.downloading }
    var busy: Bool {
        state == .preparing || state == .stopping || permissions.requesting
            || speechModel.downloading
    }
    var apiConfiguration: APIConfiguration {
        APIConfiguration(
            url: apiURL, format: apiFormat, model: answerModel, key: apiKey,
            reasoningEffort: reasoningEffort)
    }
    var hasAPI: Bool { (try? apiConfiguration.validate()) != nil }
    var answer: String { answerHistory.messages.first?.text ?? "" }
    var hasTextToExport: Bool {
        !store.lines.isEmpty || !aiInteractions.requests.isEmpty
            || answerHistory.messages.contains { !$0.text.isEmpty }
    }
    var canSendNow: Bool {
        let hasQuestion = !manualQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return !isDemo && state != .stopping
            && (hasQuestion || store.lines.contains(where: { $0.isFinal }))
            && (!answering || batches.pendingCount > 0 || hasQuestion)
    }
    var sendingStatus: String {
        if batches.waitingForRetry {
            return "Ждут повторной отправки: \(blockCountText(batches.pendingCount))"
        }
        if answering {
            return
                "В запросе: \(blockCountText(batches.inFlight?.lines.count ?? 0)) · накоплено новых: \(batches.pendingCount)"
        }
        if !automatic { return "Вручную · накоплено: \(blockCountText(batches.pendingCount))" }
        if !hasAPI && !isDemo { return "Накоплено: \(batches.pendingCount) · подключите API" }
        return
            "Накоплено: \(batches.pendingCount) / \(autoSendBlockCount) · обработано ИИ: \(batches.completedBlockCount)"
    }

    func blockCountText(_ count: Int) -> String {
        let lastTwo = count % 100
        let last = count % 10
        let word =
            (11...14).contains(lastTwo)
            ? "блоков" : (last == 1 ? "блок" : ((2...4).contains(last) ? "блока" : "блоков"))
        return "\(count) \(word)"
    }

    func updateAutomaticSending(persist: Bool = true) {
        autoSendBlockCount = min(100, max(1, autoSendBlockCount))
        guard !isDemo else { return }
        if persist {
            defaults.set(automatic, forKey: "automatic")
            defaults.set(autoSendBlockCount, forKey: "autoSendBlockCount")
        }
        sendNextBatchIfReady()
    }

    func saveCaptureMode() {
        guard !isDemo else { return }
        defaults.set(mode.rawValue, forKey: "captureMode")
        permissions.refresh()
        if state == .idle { status = "Готов к встрече" }
    }

    func configurationWithKey(_ configuration: APIConfiguration, useSavedKey: Bool = true)
        async throws -> APIConfiguration
    {
        guard useSavedKey, configuration.key.isEmpty, let scope = configuration.credentialScope
        else { return configuration }
        var resolved = configuration
        if scope == apiConfiguration.credentialScope && credentialsReady {
            if let credentialFailure { throw AnswerAPIError.message(credentialFailure) }
            resolved.key = apiKey
            return resolved
        }
        let task: Task<String, Error>
        if let existing = credentialLoads[scope] {
            task = existing
        } else {
            task = Task { try await KeychainStore.load(scope: scope) }
            credentialLoads[scope] = task
        }
        do {
            resolved.key = try await task.value
            if scope == apiConfiguration.credentialScope && !credentialsReady {
                apiKey = resolved.key
                credentialsReady = true
                credentialFailure = nil
                credentialNotice = nil
            }
            return resolved
        } catch {
            if scope == apiConfiguration.credentialScope && !credentialsReady {
                credentialsReady = true
                credentialFailure = error.localizedDescription
                credentialNotice = error.localizedDescription
            }
            throw error
        }
    }

    func saveSettings(configuration: APIConfiguration, updateKey: Bool) async {
        guard !isDemo else {
            showSettings = false
            return
        }
        guard !savingSettings else { return }
        savingSettings = true
        defer { savingSettings = false }
        do {
            if !configuration.url.isEmpty {
                try configuration.validate()
                if updateKey, let scope = configuration.credentialScope {
                    do {
                        try await KeychainStore.store(configuration.key, scope: scope)
                        credentialNotice = nil
                    } catch {
                        credentialNotice =
                            "Ключ работает до закрытия приложения. Сохранить его без системного пароля сейчас не удалось."
                    }
                }
            } else if !configuration.key.isEmpty {
                throw AnswerAPIError.message("Укажите URL API, к которому относится этот ключ.")
            }
            let sameServer = configuration.credentialScope == apiConfiguration.credentialScope
            if updateKey {
                apiKey = configuration.key
                credentialsReady = true
                credentialFailure = nil
                if let scope = configuration.credentialScope {
                    credentialLoads[scope] = Task { configuration.key }
                }
            } else if !sameServer {
                apiKey = ""
                credentialsReady = false
                credentialFailure = nil
            }
            apiURL = configuration.url
            apiFormat = configuration.format
            answerModel = configuration.model
            reasoningEffort = configuration.reasoningEffort
            if !sameServer && !updateKey {
                do { _ = try await configurationWithKey(apiConfiguration) } catch {
                    credentialNotice = error.localizedDescription
                }
            }
            saveProfiles()
            defaults.set(mode.rawValue, forKey: "captureMode")
            defaults.set(microphoneUID, forKey: "microphoneUID")
            defaults.set(automatic, forKey: "automatic")
            defaults.set(autoSendBlockCount, forKey: "autoSendBlockCount")
            defaults.set(alwaysOnTop, forKey: "alwaysOnTop")
            defaults.set(highSensitivity, forKey: "highSensitivity")
            defaults.set(speechServerURL, forKey: "speechServerURL")
            defaults.set(speechServerModel, forKey: "speechServerModel")
            defaults.set(answerModel, forKey: "answerModel")
            defaults.set(apiURL, forKey: "apiURL")
            defaults.set(apiFormat.rawValue, forKey: "apiFormat")
            defaults.set(reasoningEffort.rawValue, forKey: "reasoningEffort")
            settingsError = nil
            showSettings = false
            sendNextBatchIfReady()
        } catch { settingsError = error.localizedDescription }
    }

    // MARK: Conversation profiles

    func saveProfiles() {
        guard !isDemo, savesAppearance else { return }
        ConversationProfileStore.save(profiles, activeID: activeProfileID, to: defaults)
    }

    /// One click: choose the profile and start listening right away.
    func activate(_ profile: ConversationProfile) {
        activeProfileID = profile.id
        translationEnabled = profile.translate
        saveProfiles()
        if translationEnabled { translateRecentLines() }
        if state == .idle { start() } else { sendNextBatchIfReady() }
    }

    func addProfile() {
        let profile = ConversationProfile(name: "Новый профиль")
        profiles.append(profile)
        activeProfileID = profile.id
        saveProfiles()
    }

    func deleteProfile(_ id: UUID) {
        guard profiles.count > 1 else { return }
        profiles.removeAll { $0.id == id }
        if activeProfileID == id {
            activeProfileID = profiles[0].id
            translationEnabled = profiles[0].translate
        }
        saveProfiles()
    }

    // MARK: Local translation

    func toggleTranslation() {
        translationEnabled.toggle()
        translationNotice = nil
        if translationEnabled { translateRecentLines() }
    }

    private func translateRecentLines() {
        for line in store.lines.suffix(20) where line.isFinal && line.translation == nil {
            translate(line)
        }
    }

    private func translate(_ line: TranscriptLine) {
        guard translationEnabled, !isDemo else { return }
        guard LocalTranslator.isSupported else {
            translationNotice = "Локальный перевод доступен в macOS 26 и новее."
            return
        }
        guard let direction = TranslationDirection.detect(line.text) else { return }
        let translator = translator
        Task {
            do {
                let result = try await translator.translate(line.text, direction: direction)
                store.setTranslation(result, id: line.id, sourceText: line.text)
            } catch LocalTranslator.Failure.notInstalled(let missing) {
                pendingTranslations.append(line)
                let key = missing.source + missing.target
                if translationDownload == nil && !attemptedDownloads.contains(key) {
                    attemptedDownloads.insert(key)
                    translationNotice = "Скачайте языки перевода в системном окне."
                    translationDownload = missing
                } else if translationDownload == nil {
                    translationNotice =
                        "Языки перевода не установлены: Системные настройки → Основные → Язык и регион → Языки перевода."
                }
            } catch {
                translationNotice = "Ошибка перевода: \(error.localizedDescription)"
            }
        }
    }

    func translationDownloadFinished(error: Error?) async {
        translationDownload = nil
        if let error {
            translationNotice = "Языки перевода не скачаны: \(error.localizedDescription)"
            return
        }
        translationNotice = nil
        await translator.reset()
        let lines = pendingTranslations
        pendingTranslations = []
        for line in lines { translate(line) }
    }

    func toggleListening() {
        if state == .listening { Task { await stop() } } else if state == .idle { start() }
    }

    func openModelSettings() {
        settingsSection = .audio
        showSettings = true
    }

    private func start() {
        guard canStart else { return }
        if isDemo {
            clear()
            isDemo = false
            permissions.leavePreview()
        }
        speechModel.refresh()
        permissions.refresh()
        guard permissions.access.canAttemptCapture(mode) else {
            error = nil
            status = "Разрешите микрофон или выберите «Только звук Mac»"
            return
        }
        state = .preparing
        status = "Подключаю распознавание…"
        error = nil
        overloadReported = false
        runID = UUID()
        let token = runID
        let selectedMode = mode
        let selectedMic = microphoneUID
        let serverURL = speechServerURL
        let serverModel = speechServerModel
        let modelInstalled = speechModel.installed
        Task {
            do {
                await engine.configure(url: serverURL, model: serverModel)
                let backend: SpeechRecognizer.Backend
                do {
                    backend = try await engine.prepare()
                } catch  where !modelInstalled {
                    throw MeetingError.message(
                        "Сервер распознавания \(serverURL) недоступен, а встроенная модель Parakeet v3 не скачана. Запустите сервер или скачайте модель в «Настройки → Звук»."
                    )
                }
                guard token == runID else { return }
                speechBackend = Self.backendLabel(backend)
                status = "Подключаю звук…"
                let start = Date()
                startedAt = start
                segmenters = [:]
                receivedSamples = [:]
                lastLevelUpdate = [:]
                let input = MeetingAudioCapture()
                input.onSamples = { [weak self] speaker, samples in
                    DispatchQueue.main.async {
                        guard let self, self.runID == token else { return }
                        self.receive(speaker, samples)
                    }
                }
                input.onFailure = { [weak self] message in
                    DispatchQueue.main.async {
                        guard let self, self.runID == token else { return }
                        self.error = message
                        if self.state == .listening { Task { await self.stop() } }
                    }
                }
                capture = input
                try await input.start(mode: selectedMode, microphoneUID: selectedMic)
                guard token == runID else {
                    await input.stop()
                    return
                }
                state = .listening
                status =
                    (selectedMode == .system ? "Слушаю звук Mac" : "Слушаю") + " · \(speechBackend)"
                if selectedMode.usesSystemAudio { permissions.captureStarted() }
                permissions.refresh()
                let clock = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                    Task { @MainActor in self?.tick() }
                }
                timer = clock
                RunLoop.main.add(clock, forMode: .common)
                sendNextBatchIfReady()
            } catch {
                guard token == runID else { return }
                self.error = error.localizedDescription
                if let captureError = error as? SystemAudioCaptureError {
                    permissions.captureFailed(captureError)
                    self.error = nil
                }
                await capture?.stop()
                capture = nil
                state = .idle
                status = "Не удалось начать встречу"
                permissions.refresh()
            }
        }
    }

    private func receive(_ speaker: Speaker, _ samples: [Float]) {
        guard state == .listening || state == .preparing || state == .stopping else { return }
        receivedSamples[speaker, default: 0] += samples.count
        let now = Date()
        if now.timeIntervalSince(lastLevelUpdate[speaker] ?? .distantPast) > 0.1 {
            let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
            let level = min(1, sqrt(peak) * 2)
            if speaker == .remote { remoteLevel = level } else { micLevel = level }
            lastLevelUpdate[speaker] = now
        }
        let threshold: Float =
            speaker == .remote
            ? (highSensitivity ? 0.0003 : 0.001) : (highSensitivity ? 0.0002 : 0.0007)
        var segmenter =
            segmenters[speaker]
            ?? SpeechSegmenter(
                threshold: threshold,
                sessionStart: now.addingTimeInterval(-Double(samples.count) / 16000))
        let finished = segmenter.append(samples)
        segmenters[speaker] = segmenter
        for chunk in finished {
            finalJobs.append((speaker, chunk))
            if previews[speaker]?.id == chunk.id { previews.removeValue(forKey: speaker) }
        }
        pump()
        if finalJobs.count > 24 && !overloadReported {
            overloadReported = true
            error =
                "Распознавание отстаёт от разговора. Прослушивание остановлено; накопленные реплики будут обработаны."
            Task { await stop() }
        }
    }

    private func tick() {
        guard state == .listening else { return }
        if autosaves, needsSave, !isExporting, Date().timeIntervalSince(lastAutosaveAt) >= 30 {
            lastAutosaveAt = Date()
            Task { await saveMeeting() }
        }
        for speaker in Speaker.allCases {
            if var segmenter = segmenters[speaker] {
                if let chunk = segmenter.preview() { previews[speaker] = chunk }
                segmenters[speaker] = segmenter
            }
            if Date().timeIntervalSince(lastLevelUpdate[speaker] ?? .distantPast) > 1 {
                if speaker == .remote { remoteLevel = 0 } else { micLevel = 0 }
            }
        }
        if let start = startedAt, Date().timeIntervalSince(start) > 10,
            mode != .system, receivedSamples[.me, default: 0] == 0
        {
            error = "От микрофона не поступает звук. Проверьте разрешение и выбранное устройство."
            Task { await stop() }
        }
        pump()
    }

    private func pump() {
        guard !recognizing else { return }
        let job: (Speaker, SpeechChunk)
        if !finalJobs.isEmpty {
            job = finalJobs.removeFirst()
        } else if let preview = previews.removeValue(forKey: nextPreviewSpeaker) {
            job = (nextPreviewSpeaker, preview)
            nextPreviewSpeaker = nextPreviewSpeaker == .remote ? .me : .remote
        } else if let speaker = Speaker.allCases.first(where: { previews[$0] != nil }),
            let preview = previews.removeValue(forKey: speaker)
        {
            job = (speaker, preview)
        } else {
            return
        }
        recognizing = true
        let token = runID
        recognitionTask = Task {
            let start = Date()
            do {
                let text = try await engine.transcribe(job.1.samples)
                guard token == runID else { return }
                asrSeconds = Date().timeIntervalSince(start)
                let label = Self.backendLabel(await engine.backend)
                if label != speechBackend, state == .listening {
                    speechBackend = label
                    status = "Слушаю · \(label)"
                }
                if text.isEmpty && job.1.isFinal {
                    store.remove(id: job.1.id)
                } else if !text.isEmpty {
                    acceptRecognizedLine(
                        TranscriptLine(
                            id: job.1.id, speaker: job.0,
                            startedAt: job.1.startedAt, text: text, isFinal: job.1.isFinal))
                }
            } catch {
                guard token == runID else { return }
                self.error = "Ошибка локального распознавания: \(error.localizedDescription)"
                if state == .listening { Task { await stop() } }
            }
            guard token == runID else { return }
            recognizing = false
            pump()
        }
    }

    static func backendLabel(_ backend: SpeechRecognizer.Backend) -> String {
        switch backend {
        case .server(let model):
            return "сервер \(SpeechServerModel(rawValue: model)?.title ?? model)"
        case .parakeet:
            return "Parakeet v3 на Mac"
        }
    }

    func stop() async {
        guard state == .listening else { return }
        state = .stopping
        status = "Завершаю распознавание…"
        timer?.invalidate()
        timer = nil
        cancelAnswer()
        await capture?.stop()
        capture = nil
        permissions.captureStopped()
        // Capture callbacks use the main dispatch queue; let its final batch arrive.
        await Task.yield()
        previews.removeAll()
        for speaker in Speaker.allCases {
            if var segmenter = segmenters[speaker] {
                if let tail = segmenter.flush() { finalJobs.append((speaker, tail)) }
                segmenters[speaker] = segmenter
            }
        }
        pump()
        while recognizing || !finalJobs.isEmpty {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        state = .idle
        status = "Прослушивание остановлено"
        remoteLevel = 0
        micLevel = 0
        if autosaves { await saveMeeting() }
    }

    func acceptRecognizedLine(_ line: TranscriptLine) {
        store.upsert(line)
        if line.isFinal && translationEnabled { translate(line) }
        batches.enqueue(line)
        if line.isFinal { sendNextBatchIfReady() }
    }

    func askNow() {
        guard !isDemo, state != .stopping else { return }
        let manual = manualQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !manual.isEmpty || store.lines.contains(where: { $0.isFinal }) else {
            answerError = "Сначала дождитесь готового блока или введите задачу для ИИ."
            return
        }
        guard hasAPI else {
            settingsSection = .api
            showSettings = true
            return
        }
        manualQuestion = ""
        batches.requestManually(
            manual.isEmpty
                ? "Дай краткий результат по задаче пользователя с учётом накопленного разговора. Без вступлений."
                : manual)
        sendNextBatchIfReady()
    }

    private func sendNextBatchIfReady() {
        guard hasAPI, !isDemo, !answering, state != .stopping,
            let batch = batches.begin(
                threshold: autoSendBlockCount,
                allowAutomatic: automatic && (activeProfile?.useAI ?? true) && state == .listening)
        else { return }
        answering = true
        answerError = nil
        let token = UUID()
        answerID = token
        let configuration = apiConfiguration
        let history = store.history(excluding: Set(batch.lines.map(\.id)))
        let systemInstructions = MeetingPrompt.instructions
        let input = MeetingPrompt.batchInput(
            brief: brief, history: history,
            batch: batch, previousAnswer: lastSuccessfulAnswer)
        let question =
            batch.instructions.isEmpty
            ? "По разговору · \(blockCountText(batch.lines.count))"
            : batch.instructions.joined(separator: "\n")
        let createdAt = Date()
        aiInteractions.begin(
            id: token, batch: batch, threshold: autoSendBlockCount,
            context: String(brief.prefix(12_000)), history: history,
            previousAnswer: lastSuccessfulAnswer,
            systemInstructions: systemInstructions, input: input, at: createdAt)
        answerHistory.begin(id: token, question: question, at: createdAt)
        answerTask = Task {
            do {
                let configuration = try await configurationWithKey(configuration)
                try Task.checkCancellation()
                guard answerID == token else { return }
                let sentAt = Date()
                aiInteractions.markSent(id: token, at: sentAt)
                lastRequestAt = sentAt
                lastRequestBlockCount = batch.lines.count
                requestCount += 1
                try await AnswerClient().stream(
                    configuration: configuration, input: input,
                    instructions: systemInstructions
                ) { [weak self] delta in
                    guard let self, self.answerID == token else { return }
                    self.aiInteractions.append(delta, to: token)
                    self.answerHistory.append(delta, to: token)
                }
                guard !Task.isCancelled, answerID == token else { return }
                lastSuccessfulAnswer = answer
                aiInteractions.finish(id: token, status: .completed)
                answerHistory.finish(id: token)
                batches.complete(batch.id)
            } catch {
                if !Task.isCancelled && answerID == token {
                    batches.fail(batch.id)
                    aiInteractions.finish(id: token, status: .failed)
                    answerHistory.finish(id: token, interrupted: true)
                    answerError =
                        error.localizedDescription
                        + " Блоки сохранены. Нажмите «Отправить сейчас», чтобы повторить."
                }
            }
            guard answerID == token else { return }
            answering = false
            answerTask = nil
            sendNextBatchIfReady()
        }
    }

    func cancelAnswer() {
        aiInteractions.finish(id: answerID, status: .cancelled)
        answerHistory.finish(id: answerID, interrupted: true)
        answerID = UUID()
        answerTask?.cancel()
        answerTask = nil
        batches.cancel()
        answering = false
    }

    func clear() {
        guard state == .idle, !isExporting else { return }
        runID = UUID()
        cancelAnswer()
        batches = TranscriptBatcher()
        lastSuccessfulAnswer = ""
        requestCount = 0
        lastRequestAt = nil
        lastRequestBlockCount = 0
        store = TranscriptStore()
        answerHistory = AnswerHistory()
        aiInteractions = AIInteractionLog()
        error = nil
        answerError = nil
        asrSeconds = nil
        isDemo = false
        meetingID = UUID()
        lastSavedSignature = ""
        lastAutosaveAt = .distantPast
        exportNotice = nil
        exportError = nil
        exportedFiles = nil
    }

    /// Saves the current meeting first; clears only when nothing is lost.
    func saveAndClear() async {
        guard state == .idle else { return }
        if !isDemo, needsSave, !(await saveMeeting()) { return }
        clear()
    }

    /// Real meetings are saved automatically; demo and fixture models are not.
    private var autosaves: Bool { savesAppearance && !isDemo }

    private var exportSignature: String {
        let lastLine = store.lines.last
        return "\(store.lines.count)|\(lastLine?.id.uuidString ?? "")|\(lastLine?.text.count ?? 0)|"
            + "\(lastLine?.isFinal ?? false)|\(aiInteractions.requests.count)|"
            + "\(answerHistory.messages.count)|\(answerHistory.messages.first?.text.count ?? 0)|\(brief.count)"
    }

    /// True when the meeting has content that is not yet on disk.
    var needsSave: Bool { hasTextToExport && exportSignature != lastSavedSignature }

    static var defaultExportFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MeetingAssist", isDirectory: true)
    }

    /// The chosen folder, or ~/Documents/MeetingAssist when none is chosen or it disappeared.
    private func resolvedExportFolder() throws -> URL {
        if let exportFolder, (try? MeetingExportFolder.validate(exportFolder)) != nil {
            return exportFolder
        }
        let folder = Self.defaultExportFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try setExportFolder(folder)
        return folder.standardizedFileURL
    }

    func chooseExportFolder() {
        guard !isExporting else { return }
        let panel = NSOpenPanel()
        panel.title = "Папка для сохранения встреч"
        panel.prompt = "Выбрать"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = exportFolder
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        do { try setExportFolder(folder) } catch { exportError = error.localizedDescription }
    }

    func setExportFolder(_ folder: URL) throws {
        try MeetingExportFolder.validate(folder)
        if !isDemo { try MeetingExportFolder.save(folder, to: defaults) }
        if exportFolder != folder.standardizedFileURL { exportedFiles = nil }
        exportFolder = folder.standardizedFileURL
        exportError = nil
    }

    /// Writes the meeting to root/yyyy/MM/dd. Repeated saves of one meeting update the same files.
    @discardableResult
    func saveMeeting() async -> Bool {
        while isExporting { try? await Task.sleep(nanoseconds: 50_000_000) }
        guard hasTextToExport else { return true }
        let root: URL
        do { root = try resolvedExportFolder() } catch {
            exportError =
                "Не удалось сохранить встречу: \(error.localizedDescription) Текст остаётся в приложении."
            return false
        }
        let archive = MeetingArchive(
            meetingID: meetingID, context: brief,
            transcript: store.lines, answersNewestFirst: answerHistory.messages)
        let requests = aiInteractions.requests
        let existing = exportedFiles
        let signature = exportSignature
        isExporting = true
        exportError = nil
        let task = Task.detached(priority: .utility) {
            try MeetingFileExporter.save(
                archive, requests: requests, root: root, existing: existing)
        }
        exportTask = task
        defer {
            isExporting = false
            exportTask = nil
        }
        do {
            exportedFiles = try await task.value
            lastSavedSignature = signature
            let time = DateFormatter.localizedString(
                from: Date(), dateStyle: .none, timeStyle: .short)
            exportNotice = "Сохранено \(time) · беседа и журнал ИИ"
            return true
        } catch {
            exportError =
                "Не удалось сохранить встречу: \(error.localizedDescription) Текст остаётся в приложении."
            return false
        }
    }

    func waitForExportBeforeClosing() async -> Bool {
        if autosaves && needsSave { return await saveMeeting() }
        guard let exportTask else { return true }
        do {
            _ = try await exportTask.value
            return true
        } catch { return false }
    }

    var needsSaveBeforeClosing: Bool { isExporting || (autosaves && needsSave) }

    func showExportFolder() {
        guard let exportFolder else { return }
        if !NSWorkspace.shared.open(exportFolder) {
            exportError = MeetingExportError.folderUnavailable.localizedDescription
        }
    }

    func showExportedFiles() {
        guard let exportedFiles else { return }
        NSWorkspace.shared.activateFileViewerSelecting(exportedFiles.urls)
    }

    func loadDemo() {
        guard state == .idle else { return }
        clear()
        isDemo = true
        status = "Пример интерфейса · звук выключен"
        let now = Date()
        store.upsert(
            .init(
                id: UUID(), speaker: .me, startedAt: now,
                text: "Предлагаю сначала согласовать цель пилота и критерии приёмки.", isFinal: true
            ))
        store.upsert(
            .init(
                id: UUID(), speaker: .remote, startedAt: now.addingTimeInterval(1),
                text: "Как нам понять, что пилот действительно принёс пользу?", isFinal: true))
        let examples = [
            (
                "Веди конспект встречи",
                "- Задача: согласовать цель пилота.\n- Критерии приёмки пока не определены."
            ),
            ("Что согласовать до запуска?", "Цель, метрику успеха, срок и ответственного."),
            (
                "Как понять, что пилот принёс пользу?",
                "Сравнить выбранную метрику до и после пилота. Критерий успеха согласовать до запуска."
            ),
        ]
        for (index, example) in examples.enumerated() {
            let id = UUID()
            answerHistory.begin(
                id: id, question: example.0, at: now.addingTimeInterval(Double(index * 30)))
            answerHistory.append(example.1, to: id)
            answerHistory.finish(id: id)
        }
    }
}
