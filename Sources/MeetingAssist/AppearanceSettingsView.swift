import SwiftUI
import MeetingCore

struct AppearanceSettingsView: View {
    @ObservedObject var model: MeetingModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Поверх созвона").font(.headline)
            Picker("Вид окна", selection: $model.appearance.mode) {
                Text("Полное окно").tag(MeetingAppearance.Mode.full)
                Text("Кружок и ответы").tag(MeetingAppearance.Mode.compact)
            }.pickerStyle(.segmented)
            Text("Выбранный вид откроется после «Готово». Переключение не прерывает встречу.")
                .font(.caption).foregroundStyle(.secondary)

            ZStack {
                LinearGradient(colors: [Color(red: 0.16, green: 0.42, blue: 0.48),
                    Color(red: 0.5, green: 0.32, blue: 0.2)], startPoint: .topLeading, endPoint: .bottomTrailing)
                HStack(spacing: 8) {
                    ForEach(0..<5) { _ in RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.1)) }
                }.padding(10)
                VStack(alignment: .leading, spacing: 7) {
                    Text("ОТВЕТ ИИ").font(.system(size: 9, weight: .semibold)).foregroundStyle(.mint)
                    Text("Согласовать сроки. Зафиксировать задачи.")
                        .font(.system(size: model.appearance.fontSize)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.padding(14)
                    .background(Color(red: 0.075, green: 0.09, blue: 0.115).opacity(model.appearance.backgroundOpacity),
                        in: RoundedRectangle(cornerRadius: 14))
                    .padding(14)
            }.frame(height: 100).clipShape(RoundedRectangle(cornerRadius: 14))
                .accessibilityLabel("Предпросмотр прозрачности фона и размера текста")

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Прозрачность фона")
                    Spacer()
                    Text("\(Int(((1 - model.appearance.backgroundOpacity) * 100).rounded())) %").monospacedDigit()
                }
                Slider(value: Binding(get: { 1 - model.appearance.backgroundOpacity },
                    set: { model.appearance.backgroundOpacity = 1 - $0 }), in: 0.05...0.7, step: 0.05)
                    .accessibilityLabel("Прозрачность фона")
                Text("Меняется только фон. Текст остаётся непрозрачным.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Text("Размер текста")
                Slider(value: $model.appearance.fontSize, in: 12...24, step: 1)
                    .accessibilityLabel("Размер текста ответов и разговора")
                Text("\(Int(model.appearance.fontSize))").monospacedDigit().frame(width: 24)
            }
            Toggle("Показывать соседнее окно распознавания", isOn: $model.appearance.showsTranscript)
            Toggle("Показывать ответы под кружком", isOn: Binding(
                get: { !model.appearance.collapsed }, set: { model.appearance.collapsed = !$0 }))
            VStack(spacing: 10) {
                HStack {
                    Text("Ширина панели").frame(width: 110, alignment: .leading)
                    Slider(value: $model.appearance.width, in: 380...900, step: 10).accessibilityLabel("Ширина панели")
                    Text("\(Int(model.appearance.width))").monospacedDigit().frame(width: 40)
                }
                HStack {
                    Text("Высота панели").frame(width: 110, alignment: .leading)
                    Slider(value: $model.appearance.height, in: 390...1000, step: 10).accessibilityLabel("Высота панели")
                    Text("\(Int(model.appearance.height))").monospacedDigit().frame(width: 40)
                }
            }
            Text("Потяните кружок, чтобы передвинуть панель. Нажмите на его центр, чтобы раскрыть полное окно. Кнопка ▶ / ■ на кружке запускает и останавливает прослушивание. Стрелка скрывает ответы.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Вернуть стандартный вид") { model.appearance.resetStyle() }
        }.font(.system(size: 12))
    }
}
