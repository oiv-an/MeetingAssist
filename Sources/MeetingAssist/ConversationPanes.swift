import AppKit
import MeetingCore
import SwiftUI

private let accent = Color(red: 0.39, green: 0.87, blue: 0.73)

private struct ConversationSurface: ViewModifier {
    var opacity: Double
    var compact: Bool
    func body(content: Content) -> some View {
        content
            .foregroundStyle(Color(red: 0.94, green: 0.96, blue: 0.98))
            .background(
                (compact
                    ? Color(red: 0.075, green: 0.09, blue: 0.115)
                    : Color(red: 0.11, green: 0.13, blue: 0.16)).opacity(opacity),
                in: RoundedRectangle(cornerRadius: compact ? 18 : 14)
            )
            .overlay {
                if compact {
                    RoundedRectangle(cornerRadius: 18).strokeBorder(
                        .white.opacity(0.18), lineWidth: 1
                    )
                    .allowsHitTesting(false)
                }
            }
    }
}

struct TranscriptPane: View {
    @ObservedObject var model: MeetingModel
    var compact = false
    var backgroundOpacity: Double = 1
    var fontSize: Double = 13
    var onClose: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(onClose == nil ? "РАЗГОВОР" : "РАСПОЗНАВАНИЕ")
                    .font(.system(size: 10, weight: .semibold)).tracking(1.5).allowsHitTesting(
                        false)
                Spacer()
                Text(model.blockCountText(model.store.lines.filter(\.isFinal).count))
                    .font(.system(size: 10)).foregroundStyle(.secondary).allowsHitTesting(false)
                if let onClose {
                    Button(action: onClose) { Image(systemName: "xmark") }
                        .buttonStyle(.plain).help("Скрыть окно распознавания")
                        .accessibilityLabel("Скрыть окно распознавания")
                        .accessibilityIdentifier("close-transcript-panel")
                }
            }
            .frame(height: onClose == nil ? nil : 22)
            .background {
                if onClose != nil {
                    WindowDragArea(label: "Перетащить окно распознавания")
                        .padding(.horizontal, -14).padding(.top, -14).padding(.bottom, -7)
                }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if model.store.lines.isEmpty {
                            empty(
                                "Речь появится здесь",
                                detail:
                                    "Нажмите «Начать встречу». Приложение продолжит слушать до нажатия «Стоп».",
                                symbol: "waveform")
                        }
                        ForEach(model.store.newestFirst()) { line in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(line.speaker.label)
                                        .foregroundStyle(
                                            line.speaker == .remote ? accent : .secondary)
                                    Spacer()
                                    Text(
                                        line.isFinal
                                            ? line.startedAt.formatted(
                                                date: .omitted, time: .shortened) : "сейчас…"
                                    )
                                    .foregroundStyle(.secondary)
                                }.font(.system(size: 10, weight: .medium))
                                Text(line.text).font(.system(size: fontSize)).lineSpacing(4)
                                    .textSelection(.enabled).opacity(line.isFinal ? 1 : 0.65)
                                if model.translationEnabled, let translation = line.translation {
                                    HStack(alignment: .top, spacing: 6) {
                                        Image(systemName: "character.bubble")
                                            .font(.system(size: max(9, fontSize - 3)))
                                            .foregroundStyle(accent)
                                        Text(translation).font(.system(size: fontSize)).lineSpacing(
                                            4
                                        )
                                        .foregroundStyle(accent).textSelection(.enabled)
                                    }
                                    .accessibilityLabel("Перевод: \(translation)")
                                }
                            }.id(line.id)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: model.store.lines.last?.id) { _, _ in showNewestTranscript(proxy) }
                .onAppear { showNewestTranscript(proxy) }
                .accessibilityIdentifier(compact ? "compact-transcript" : "full-transcript")
            }
            if !compact {
                Text("Аудио обрабатывается на этом Mac")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }.padding(compact ? 14 : 16).modifier(
            ConversationSurface(opacity: backgroundOpacity, compact: compact))
    }

    private func showNewestTranscript(_ proxy: ScrollViewProxy) {
        // New speech starts in the same place. Growing previews push history down without scrolling.
        guard let newestID = model.store.lines.last?.id else { return }
        DispatchQueue.main.async {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { proxy.scrollTo(newestID, anchor: .top) }
        }
    }

    private func empty(_ title: String, detail: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 25)).foregroundStyle(accent.opacity(0.7))
            Text(title).font(.system(size: 16, weight: .medium))
            Text(detail).font(.system(size: 12)).lineSpacing(4).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 26)
    }

}

struct AnswerPane: View {
    @ObservedObject var model: MeetingModel
    var compact = false
    var backgroundOpacity: Double = 1
    var fontSize: Double = 15

    var body: some View {
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("ОТВЕТЫ ИИ", systemImage: "sparkles")
                        .font(.system(size: 10, weight: .semibold)).tracking(1.5).foregroundStyle(
                            accent
                        )
                        .allowsHitTesting(false)
                    Spacer()
                    if compact {
                        Button {
                            model.showSettings = true
                        } label: {
                            Image(systemName: "gearshape")
                        }
                        .buttonStyle(.plain).help("Настройки встречи")
                        .accessibilityLabel("Настройки встречи")
                        .accessibilityIdentifier("compact-answer-settings")
                        Button {
                            model.appearance.showsTranscript.toggle()
                        } label: {
                            Image(systemName: "waveform")
                                .foregroundStyle(
                                    model.appearance.showsTranscript ? accent : .secondary)
                        }
                        .buttonStyle(.plain)
                        .help(
                            model.appearance.showsTranscript
                                ? "Скрыть окно распознавания"
                                : "Показать распознавание в соседнем окне"
                        )
                        .accessibilityLabel("Показать окно распознавания")
                        .accessibilityValue(
                            model.appearance.showsTranscript ? "Показано" : "Скрыто"
                        )
                        .accessibilityIdentifier("compact-transcript-toggle")
                    }
                    if model.isDemo {
                        Text("ПРИМЕР").font(.system(size: 9, weight: .bold)).foregroundStyle(
                            .orange
                        )
                        .allowsHitTesting(false)
                    }
                    if model.answering {
                        ProgressView().controlSize(.small).allowsHitTesting(false)
                    }
                    if model.answerHistory.messages.count > 1 {
                        Button {
                            showNewestAnswer(proxy)
                        } label: {
                            Label("К последнему", systemImage: "arrow.up")
                        }.font(.system(size: 10)).controlSize(.small)
                    }
                }.frame(height: 22)
                    .background {
                        if compact {
                            WindowDragArea()
                                .padding(.horizontal, -14).padding(.top, -14).padding(.bottom, -7)
                        }
                    }
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        Color.clear.frame(height: 0).id("answer-top")
                        if model.answerHistory.messages.isEmpty {
                            empty(
                                "Ответы и конспект",
                                detail:
                                    "Новые ответы появятся сверху. Предыдущие останутся ниже. Напишите задачу или произнесите её при включённом микрофоне.",
                                symbol: "text.bubble")
                        }
                        ForEach(model.answerHistory.messages) { message in
                            answerMessage(message)
                        }
                    }
                }
                .onChange(of: model.answerHistory.messages.first?.id) { _, _ in
                    showNewestAnswer(proxy)
                }
                .frame(maxHeight: .infinity)
                if let error = model.answerError { notice(error, color: .orange) }
                Divider()
                HStack {
                    TextField(
                        compact ? "Задача для ИИ…" : "Задача для ИИ или вопрос…",
                        text: $model.manualQuestion
                    )
                    .textFieldStyle(.plain).font(.system(size: 12)).onSubmit(model.askNow)
                    if compact {
                        Divider().frame(height: 16)
                        Button(action: model.toggleListening) {
                            Image(systemName: model.state == .listening ? "stop.fill" : "play.fill")
                                .foregroundStyle(accent)
                        }
                        .controlSize(.small).disabled(model.busy)
                        .accessibilityLabel(
                            model.state == .listening
                                ? "Остановить распознавание" : "Запустить распознавание сейчас"
                        )
                        .accessibilityIdentifier("compact-start-recognition")
                        .help(
                            model.state == .listening
                                ? "Остановить прослушивание и завершить распознавание"
                                : "Запустить прослушивание и распознавание звука")
                        Stepper(
                            value: Binding(
                                get: { model.autoSendBlockCount },
                                set: {
                                    model.autoSendBlockCount = $0
                                    model.updateAutomaticSending()
                                }
                            ), in: 1...100
                        ) {
                            HStack(spacing: 4) {
                                if !model.automatic {
                                    Image(systemName: "pause.circle").foregroundStyle(.orange)
                                        .accessibilityLabel("Автоотправка выключена")
                                }
                                Text(model.blockCountText(model.autoSendBlockCount))
                                    .monospacedDigit()
                            }
                        }
                        .font(.system(size: 11)).controlSize(.small).fixedSize()
                        .accessibilityLabel("Блоков перед автоотправкой в ИИ")
                        .accessibilityIdentifier("compact-auto-send-blocks")
                        .help(
                            model.automatic
                                ? "Отправлять в ИИ через указанное число готовых блоков. Пока ИИ отвечает, новые блоки собираются вместе."
                                : "Автоотправка выключена в полном окне. Выбранный порог сохранится для следующего включения."
                        )
                    }
                    Button(action: model.askNow) { Image(systemName: "arrow.up") }
                        .help("Отправить задачу вместе со всем накопленным разговором")
                        .disabled(!model.canSendNow)
                }
                if !compact {
                    Text("ИИ получает текст. Факты без источников могут требовать проверки.")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }.padding(compact ? 14 : 18).modifier(
                ConversationSurface(opacity: backgroundOpacity, compact: compact))
        }
    }

    private func answerMessage(_ message: AnswerMessage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(message.createdAt.formatted(.dateTime.hour().minute().second()))
                    .monospacedDigit()
                if message.status == .interrupted { Text("Не завершён").foregroundStyle(.orange) }
                Spacer()
                if !message.text.isEmpty {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(message.text, forType: .string)
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .buttonStyle(.plain).help("Скопировать этот ответ")
                }
            }.font(.system(size: 10)).foregroundStyle(.secondary)
            Text(message.question).font(.system(size: 11)).foregroundStyle(.secondary)
                .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            if message.text.isEmpty {
                Text("Готовлю ответ…").font(.system(size: fontSize)).foregroundStyle(.secondary)
            } else {
                Text(.init(message.text)).font(.system(size: fontSize)).lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(12).background(
                Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
    }

    private func showNewestAnswer(_ proxy: ScrollViewProxy) {
        // Scroll once per message; streamed fragments must not move the reader's position.
        DispatchQueue.main.async {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { proxy.scrollTo("answer-top", anchor: .top) }
        }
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
