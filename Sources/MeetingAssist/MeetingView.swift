import AppKit
import MeetingCore
import SwiftUI

private let cardColor = Color(red: 0.11, green: 0.13, blue: 0.16)
private let accent = Color(red: 0.39, green: 0.87, blue: 0.73)

struct MeetingView: View {
    @ObservedObject var model: MeetingModel
    var onPinChanged: (Bool) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("На встрече").font(.system(size: 26, weight: .semibold))
                    ProfileButtons(model: model)
                }
                Spacer()
                TranslationToggle(model: model)
                Button {
                    model.appearance.mode = .compact
                } label: {
                    Label("Компактный вид", systemImage: "circle.inset.filled")
                }.help("Плавающий кружок и прозрачные ответы поверх созвона")
                Button {
                    model.alwaysOnTop.toggle()
                } label: {
                    Image(systemName: model.alwaysOnTop ? "pin.fill" : "pin")
                }.help("Поверх окон созвона")
                Button {
                    model.showSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .help("URL API, контекст встречи, звук и разрешения")
            }

            sendingControls
            audioControls

            if let error = model.error { notice(error, color: .orange) }
            if let note = model.translationNotice { notice(note, color: .orange) }
            if !model.speechModel.installed && !model.isDemo && model.speechServerURL.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle").foregroundStyle(accent)
                    Text(
                        model.speechModel.downloading
                            ? "Загружаю локальную модель распознавания…"
                            : "Для распознавания скачайте Parakeet v3."
                    )
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                    Button(
                        model.speechModel.downloading ? "Показать загрузку" : "Установить модель",
                        action: model.openModelSettings
                    )
                    .controlSize(.small)
                }
            }
            if !model.hasAPI && !model.isDemo {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "sparkles").foregroundStyle(accent)
                    Text("Для ответов и конспекта укажите URL вашего API и модель в настройках.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Настроить API") {
                        model.settingsSection = .api
                        model.showSettings = true
                    }.controlSize(.small)
                }
            }

            HStack(alignment: .top, spacing: 14) {
                if model.showTranscript {
                    TranscriptPane(model: model).frame(
                        minWidth: 230, idealWidth: 300, maxWidth: 340)
                }
                AnswerPane(model: model).frame(maxWidth: .infinity, maxHeight: .infinity)
            }.frame(maxHeight: .infinity)

            if let error = model.exportError { notice(error, color: .orange) }
            HStack(spacing: 12) {
                Toggle("Расшифровка", isOn: $model.showTranscript).toggleStyle(.checkbox)
                Spacer()
                if let notice = model.exportNotice {
                    Text(notice).font(.system(size: 10)).foregroundStyle(accent).lineLimit(1)
                    Button(action: model.showExportedFiles) { Image(systemName: "folder") }.help(
                        "Показать сохранённые файлы")
                }
                if model.isExporting { ProgressView().controlSize(.small) }
                Button(model.isExporting ? "Сохраняю…" : "Сохранить встречу") {
                    Task { await model.saveMeeting() }
                }
                .disabled(!model.hasTextToExport || model.isExporting)
                .help("Встреча сохраняется автоматически. Кнопка сохраняет прямо сейчас.")
                Button("Очистить") { Task { await model.saveAndClear() } }.disabled(
                    !model.canStart || model.isExporting
                )
                .help("Сохранить встречу и начать новую")
            }.font(.system(size: 11))
        }
        .padding(22)
        .background(Color(red: 0.065, green: 0.077, blue: 0.092))
        .foregroundStyle(Color(red: 0.91, green: 0.93, blue: 0.95))
        .frame(minWidth: 780, minHeight: 700)
        .preferredColorScheme(.dark)
        .modifier(TranslationDownloadHost(model: model, enabled: model.appearance.mode != .compact))
        .onChange(of: model.alwaysOnTop) { _, value in onPinChanged(value) }
        .onChange(of: model.mode) { _, _ in model.saveCaptureMode() }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in
            model.permissions.refresh()
            model.speechModel.refresh()
        }
        .sheet(isPresented: $model.showSettings) {
            SettingsView(model: model, initialSection: model.settingsSection)
        }
    }

    private var sendingControls: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Toggle("Автоотправка в ИИ", isOn: $model.automatic)
                        .toggleStyle(.checkbox).fixedSize()
                        .help(
                            "После отключения текущий ответ завершится. Новые блоки останутся для ручной отправки."
                        )
                        .onChange(of: model.automatic) { _, _ in model.updateAutomaticSending() }
                    Text("Через").foregroundStyle(.secondary)
                    Stepper(value: $model.autoSendBlockCount, in: 1...100) {
                        Text(model.blockCountText(model.autoSendBlockCount))
                            .monospacedDigit().frame(minWidth: 65, alignment: .leading)
                    }.fixedSize().controlSize(.small)
                        .onChange(of: model.autoSendBlockCount) { _, _ in
                            model.updateAutomaticSending()
                        }
                        .help(
                            "Сколько готовых блоков накопить перед отправкой. Пока ИИ отвечает, новые блоки собираются в один пакет."
                        )
                }.frame(height: 28)
                Text(model.sendingStatus).font(.system(size: 10)).monospacedDigit()
                    .foregroundStyle(accent).lineLimit(1).help(model.sendingStatus)
            }.frame(maxWidth: .infinity, alignment: .leading)

            Divider().frame(height: 46)

            VStack(alignment: .leading, spacing: 6) {
                Button(action: model.askNow) {
                    Text("Отправить сейчас").frame(maxWidth: .infinity)
                }.frame(height: 28)
                    .disabled(!model.canSendNow)
                    .help(
                        "Отправить весь накопленный текст. Если ИИ ещё отвечает, пакет уйдёт после ответа."
                    )
                if let sentAt = model.lastRequestAt {
                    Text(
                        "№\(model.requestCount) · \(sentAt.formatted(.dateTime.hour().minute().second())) · \(model.blockCountText(model.lastRequestBlockCount))"
                    )
                    .font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary)
                    .lineLimit(1)
                } else {
                    Text("Запросов ещё нет").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }.frame(width: 156)

            Divider().frame(height: 46)

            VStack(alignment: .leading, spacing: 6) {
                Button(action: model.toggleListening) {
                    Label(
                        model.state == .listening ? "Стоп" : "Начать встречу",
                        systemImage: model.state == .listening ? "stop.fill" : "waveform"
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(accent, in: RoundedRectangle(cornerRadius: 6))
                }.frame(height: 28)
                    .buttonStyle(.plain).opacity(model.busy ? 0.5 : 1)
                    .foregroundStyle(.black).disabled(model.busy)
                    .keyboardShortcut(.return, modifiers: .command)
                HStack(spacing: 6) {
                    if model.busy {
                        ProgressView().controlSize(.mini).frame(width: 8, height: 8)
                    } else {
                        Circle().fill(model.state == .listening ? accent : Color.secondary).frame(
                            width: 6, height: 6)
                    }
                    Text(model.speechModel.downloading ? "Загружаю модель…" : model.status)
                        .font(.system(size: 10)).lineLimit(1).help(model.status)
                }.foregroundStyle(.secondary)
            }.frame(width: 178)
        }
        .font(.system(size: 11))
        .padding(12).background(cardColor, in: RoundedRectangle(cornerRadius: 12))
    }

    private var audioControls: some View {
        HStack(spacing: 12) {
            AudioSourcePicker(model: model, compact: true).controlSize(.small).fixedSize()
            Divider().frame(height: 18)
            if model.mode.usesSystemAudio { meter("Звук Mac", level: model.remoteLevel) }
            if model.mode.usesMicrophone { meter("Микрофон", level: model.micLevel) }
            Spacer(minLength: 0)
            Text("Parakeet v3 · локально").font(.system(size: 10)).foregroundStyle(.secondary)
                .fixedSize()
        }.padding(12).background(cardColor, in: RoundedRectangle(cornerRadius: 12))
    }

    private func meter(_ title: String, level: Float) -> some View {
        HStack(spacing: 7) {
            Text(title)
            HStack(spacing: 2) {
                ForEach(0..<9) { index in
                    Capsule().fill(Float(index) / 9 < level ? accent : Color.white.opacity(0.1))
                        .frame(width: 3, height: CGFloat(5 + index % 4 * 2))
                }
            }
        }.font(.system(size: 10)).foregroundStyle(.secondary).fixedSize()
    }

    private func empty(_ title: String, detail: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 25)).foregroundStyle(accent.opacity(0.7))
            Text(title).font(.system(size: 16, weight: .medium))
            Text(detail).font(.system(size: 12)).lineSpacing(4).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 26)
    }

    private func notice(_ text: String, color: Color) -> some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(.system(size: 12)).foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct AudioSourcePicker: View {
    @ObservedObject var model: MeetingModel
    var compact = false

    var body: some View {
        Picker("Источник звука", selection: $model.mode) {
            ForEach(CaptureMode.allCases) { mode in
                Text(label(for: mode)).tag(mode).help(mode.label).accessibilityLabel(mode.label)
            }
        }.pickerStyle(.segmented).labelsHidden().disabled(!model.canStart)
    }

    private func label(for mode: CaptureMode) -> String {
        guard compact else { return mode.label }
        switch mode {
        case .system: return "Звук Mac"
        case .both: return "Mac + микрофон"
        case .microphone: return "Микрофон"
        }
    }
}

struct PermissionRows: View {
    @ObservedObject var permissions: AudioPermissions
    var mode: CaptureMode

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if mode.usesSystemAudio {
                HStack(spacing: 8) {
                    Image(
                        systemName: permissions.access.systemAudio
                            ? "checkmark.circle.fill" : "speaker.wave.2"
                    )
                    .foregroundStyle(permissions.access.systemAudio ? accent : .secondary)
                    Text("Звук Mac").fontWeight(.medium)
                    Text(systemStatus).foregroundStyle(
                        permissions.access.systemAudioState == .denied ? .orange : Color.secondary)
                    Spacer(minLength: 4)
                    if permissions.requesting { ProgressView().controlSize(.mini) }
                    Button("Проверить доступ") { permissions.request(.systemAudio) }
                        .disabled(permissions.requesting)
                    Button("Настройки macOS") { permissions.openSettings(.systemAudio) }
                }.font(.system(size: 11)).controlSize(.small)
            }
            if mode.usesMicrophone {
                row(
                    "Микрофон", detail: "Доступ к выбранному микрофону",
                    allowed: permissions.access.microphone == .granted, kind: .microphone)
            }
            if mode.usesSystemAudio && permissions.access.systemAudioState == .unchecked {
                Text(
                    "Если разрешение уже включено, нажмите «Проверить доступ» или «Начать встречу»."
                )
                .font(.system(size: 10)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            if mode.usesMicrophone && permissions.access.microphone == .restricted {
                Text("Доступ к микрофону ограничен настройками этого Mac.")
                    .font(.caption).foregroundStyle(.orange)
            }
            if let message = permissions.message {
                Text(message).font(.caption).foregroundStyle(
                    permissions.access.systemAudio ? Color.secondary : .orange)
            }
        }
    }

    private var systemStatus: String {
        switch permissions.access.systemAudioState {
        case .unchecked: return "Пока не проверен"
        case .checking: return "Проверяю захват…"
        case .available: return "Доступен"
        case .denied: return "macOS не предоставила доступ"
        case .unavailable: return "Ошибка подключения"
        }
    }

    private func row(_ title: String, detail: String, allowed: Bool, kind: AudioPermissions.Kind)
        -> some View
    {
        HStack(spacing: 8) {
            Image(systemName: allowed ? "checkmark.circle.fill" : "lock.circle")
                .foregroundStyle(allowed ? accent : .orange)
            Text(title).fontWeight(.medium)
            Text(allowed ? "Разрешено" : "Нужен доступ").foregroundStyle(
                allowed ? Color.secondary : .orange)
            Spacer(minLength: 4)
            Button(allowed ? "Настройки macOS" : "Разрешить…") {
                if allowed { permissions.openSettings(kind) } else { permissions.request(kind) }
            }.controlSize(.small).disabled(permissions.requesting)
                .help("Открыть: Конфиденциальность и безопасность → \(detail)")
        }.font(.system(size: 11))
    }
}

struct SettingsView: View {
    @ObservedObject var model: MeetingModel
    enum Section: String, CaseIterable, Identifiable {
        case api = "Подключение API"
        case audio = "Звук и разрешения"
        case context = "Контекст встречи"
        case saving = "Сохранение"
        case appearance = "Отображение"
        var tabLabel: String {
            switch self {
            case .api: return "API"
            case .audio: return "Звук"
            case .context: return "Контекст"
            case .saving: return "Сохранение"
            case .appearance: return "Вид"
            }
        }
        var id: String { rawValue }
    }
    @State private var section: Section = .api
    @State private var draftURL = ""
    @State private var draftFormat: APIFormat = .chatCompletions
    @State private var draftReasoning: ReasoningEffort = .serverDefault
    @State private var draftKey = ""
    @State private var keyEdited = false
    @State private var draftAnswerModel = ""
    @State private var testTask: Task<Void, Never>?
    @State private var testing = false
    @State private var testMessage = ""
    @State private var testSucceeded = false
    @State private var testID = UUID()

    init(model: MeetingModel, initialSection: Section = .api) {
        self.model = model
        _section = State(initialValue: initialSection)
    }

    private var configuration: APIConfiguration {
        APIConfiguration(
            url: draftURL, format: draftFormat, model: draftAnswerModel, key: draftKey,
            reasoningEffort: draftReasoning)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Настройки встречи").font(.system(size: 22, weight: .semibold))
            Picker("Раздел", selection: $section) {
                ForEach(Section.allCases) { Text($0.tabLabel).tag($0).help($0.rawValue) }
            }.pickerStyle(.segmented).labelsHidden()
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    switch section {
                    case .api: apiFields
                    case .audio: audioFields
                    case .saving: savingFields
                    case .appearance: AppearanceSettingsView(model: model)
                    case .context: ProfileSettingsView(model: model)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 2)
            }
            if let error = model.settingsError {
                Text(error).font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Text("Распознавание речи · Parakeet на этом Mac").font(.caption).foregroundStyle(
                    .secondary)
                Spacer()
                if model.savingSettings { ProgressView().controlSize(.small) }
                Button("Готово") {
                    let configuration = configuration
                    let updateKey = keyEdited
                    Task {
                        await model.saveSettings(configuration: configuration, updateKey: updateKey)
                    }
                }.disabled(model.savingSettings)
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 600, height: 650)
            .background(Color(red: 0.065, green: 0.077, blue: 0.092))
            .foregroundStyle(Color(red: 0.91, green: 0.93, blue: 0.95))
            .preferredColorScheme(.dark)
            .onAppear {
                model.speechModel.refresh()
                draftURL = model.apiURL
                draftFormat = model.apiFormat
                draftKey = model.apiKey
                draftAnswerModel = model.answerModel
                draftReasoning = model.reasoningEffort
                keyEdited = false
                model.settingsError = nil
            }
            .onDisappear { cancelTest() }
            .onChange(of: draftURL) { oldURL, newURL in
                let oldScope = APIConfiguration(url: oldURL, model: "").credentialScope
                let newScope = APIConfiguration(url: newURL, model: "").credentialScope
                if oldScope != newScope {
                    draftKey =
                        newScope == model.apiConfiguration.credentialScope ? model.apiKey : ""
                    keyEdited = false
                }
                cancelTest()
            }
            .onChange(of: draftFormat) { _, _ in cancelTest() }
            .onChange(of: draftReasoning) { _, _ in cancelTest() }
            .onChange(of: draftAnswerModel) { _, _ in cancelTest() }
            .onChange(of: draftKey) { _, _ in cancelTest() }
    }

    private var apiFields: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Ваш сервер ИИ").font(.headline)
            Text("Любой сервер с совместимым API, в том числе локальный.")
                .font(.caption).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 5) {
                Text("URL API").font(.system(size: 12, weight: .medium))
                TextField("https://ваш-сервер/v1", text: $draftURL).textFieldStyle(.roundedBorder)
                Text(
                    "Базовый URL до /v1 или полный адрес запроса. Для локального сервера можно http://localhost:порт/v1."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
            Picker("Формат API", selection: $draftFormat) {
                ForEach(APIFormat.allCases) { Text($0.label).tag($0) }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Название модели").font(.system(size: 12, weight: .medium))
                TextField("Имя модели на вашем сервере", text: $draftAnswerModel).textFieldStyle(
                    .roundedBorder)
            }
            VStack(alignment: .leading, spacing: 5) {
                Picker("Уровень размышлений", selection: $draftReasoning) {
                    ForEach(ReasoningEffort.allCases) { Text($0.label).tag($0) }
                }
                Text(
                    draftReasoning == .serverDefault
                        ? "Режим выбирает ваш сервер. Доступные уровни зависят от модели и API."
                        : "Высокие уровни могут отвечать дольше. Модель и API должны поддерживать выбранный уровень."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("API-ключ · если требуется").font(.system(size: 12, weight: .medium))
                SecureField(
                    "API-ключ вашего сервера",
                    text: Binding(
                        get: { draftKey },
                        set: {
                            draftKey = $0
                            keyEdited = true
                        }
                    )
                ).textFieldStyle(.roundedBorder)
                HStack {
                    Text(
                        keyEdited
                            ? "Изменение ключа применится по кнопке «Готово»."
                            : "Сохранённый ключ не меняется, пока вы не редактируете это поле."
                    )
                    .font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button("Убрать ключ") {
                        draftKey = ""
                        keyEdited = true
                    }
                    .controlSize(.small)
                }
            }
            HStack(spacing: 10) {
                Button("Проверить API", action: testConnection).disabled(testing || model.isDemo)
                if testing { ProgressView().controlSize(.small) }
                Text("Короткий тест без текста встречи.").font(.caption).foregroundStyle(.secondary)
            }
            if !testMessage.isEmpty {
                Text(testMessage).font(.caption).foregroundStyle(testSucceeded ? accent : .orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let notice = model.credentialNotice {
                Text(notice).font(.caption).foregroundStyle(.orange)
            }
            Text(
                "Системные окна Связки ключей отключены. Ключ хранится защищённо и подготавливается при запуске, затем используется из памяти. Если доступ без пароля закрыт, можно вставить API-ключ здесь и продолжить встречу."
            )
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var audioFields: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Label("Сервер распознавания", systemImage: "server.rack")
                    .font(.system(size: 13, weight: .semibold))
                TextField("http://127.0.0.1:8791", text: $model.speechServerURL)
                    .textFieldStyle(.roundedBorder).disabled(!model.canStart)
                Picker("Модель", selection: $model.speechServerModel) {
                    ForEach(SpeechServerModel.allCases) { item in
                        Text(item.title).tag(item.rawValue)
                    }
                }.disabled(!model.canStart)
                Text(
                    "Речь отправляется на этот сервер (OpenAI-совместимый /v1/audio/transcriptions). Если он недоступен, используется встроенная модель Parakeet v3 ниже. Пустой адрес — только встроенная модель."
                )
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }.padding(12).background(cardColor, in: RoundedRectangle(cornerRadius: 12))
            SpeechModelSettingsView(installer: model.speechModel, canInstall: model.canStart)
            VStack(alignment: .leading, spacing: 10) {
                AudioSourcePicker(model: model)
                Text(model.mode.explanation).font(.system(size: 11)).foregroundStyle(.secondary)
                PermissionRows(permissions: model.permissions, mode: model.mode)
            }.padding(12).background(cardColor, in: RoundedRectangle(cornerRadius: 12))
            if model.mode.usesMicrophone {
                Picker("Микрофон", selection: $model.microphoneUID) {
                    Text("Системный по умолчанию").tag("")
                    ForEach(MeetingAudioCapture.microphones, id: \.uniqueID) { device in
                        Text(device.localizedName).tag(device.uniqueID)
                    }
                }.disabled(!model.canStart)
            }
            Toggle("Повышенная чувствительность для тихой речи", isOn: $model.highSensitivity)
                .disabled(!model.canStart)
            Text(
                "Системный звук захватывается напрямую, даже если вы слушаете созвон в наушниках. В режиме с микрофоном наушники помогают избежать повторов."
            )
            .font(.caption).foregroundStyle(.secondary)
            if model.mode.usesMicrophone {
                Button("Обновить сведения о микрофоне") { model.permissions.refresh() }
            }
        }
    }

    private var savingFields: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Папка для встреч").font(.headline)
            Text(
                "Встреча сохраняется автоматически: каждые 30 секунд во время прослушивания, при остановке, перед очисткой и при выходе. Четыре файла: беседа и отдельный журнал работы ИИ, каждый в Markdown и JSON."
            )
            .font(.system(size: 12)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 12) {
                Label(
                    model.exportFolder?.path
                        ?? (MeetingModel.defaultExportFolder.path + " (по умолчанию)"),
                    systemImage: "folder"
                )
                .font(.system(size: 12)).textSelection(.enabled)
                .lineLimit(4).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack {
                    Button("Выбрать папку…", action: model.chooseExportFolder).disabled(
                        model.isExporting)
                    if model.exportFolder != nil {
                        Button("Открыть папку", action: model.showExportFolder)
                    }
                }
            }.padding(14).background(cardColor, in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 10) {
                Label("Беседа · .md и .json", systemImage: "doc.text").font(
                    .system(size: 13, weight: .medium))
                Text("Контекст встречи, полная расшифровка и все ответы ИИ.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Label("Журнал ИИ · -ИИ.md и -ИИ.json", systemImage: "sparkles").font(
                    .system(size: 13, weight: .medium))
                Text(
                    "Разговор с запросами и ответами по времени. Видно, какие блоки вошли в каждый запрос, что ответил ИИ и завершился ли ответ. В JSON также сохранён полный текст запросов."
                )
                .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Text(
                "Внутри папки встречи раскладываются по датам: год/месяц/день, например 2026/12/11. Одна встреча — один комплект файлов, он обновляется по ходу разговора. Папка запоминается после выбора."
            )
            .font(.system(size: 12)).foregroundStyle(.secondary)
            if let error = model.exportError { Text(error).font(.caption).foregroundStyle(.orange) }
        }
    }

    private func cancelTest() {
        testID = UUID()
        testTask?.cancel()
        testTask = nil
        testing = false
        testMessage = ""
        testSucceeded = false
    }

    private func testConnection() {
        cancelTest()
        let configuration = configuration
        let useSavedKey = !keyEdited
        do { try configuration.validate() } catch {
            testMessage = error.localizedDescription
            return
        }
        testing = true
        let token = testID
        testTask = Task { @MainActor in
            do {
                let configuration = try await model.configurationWithKey(
                    configuration, useSavedKey: useSavedKey)
                try Task.checkCancellation()
                guard token == testID else { return }
                try await AnswerClient().stream(
                    configuration: configuration,
                    input: "Ответь одним словом: подключено.",
                    instructions: "Это проверка подключения API. Ответь кратко."
                ) { _ in }
                guard !Task.isCancelled, token == testID else { return }
                testSucceeded = true
                testMessage = "Подключено: модель ответила через ваш API."
            } catch {
                guard !Task.isCancelled, token == testID else { return }
                testMessage = error.localizedDescription
            }
            testing = false
            testTask = nil
        }
    }
}
