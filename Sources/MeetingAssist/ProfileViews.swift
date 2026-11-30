import MeetingCore
import SwiftUI

private let profileAccent = Color(red: 0.39, green: 0.87, blue: 0.73)

/// Quick buttons under the title: one click selects the profile and starts listening.
struct ProfileButtons: View {
    @ObservedObject var model: MeetingModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(model.profiles) { profile in
                    let active = profile.id == model.activeProfileID
                    let running = active && model.state == .listening
                    Button {
                        model.activate(profile)
                    } label: {
                        HStack(spacing: 5) {
                            Image(
                                systemName: running
                                    ? "waveform"
                                    : (profile.translate && !profile.useAI
                                        ? "character.bubble" : "play.fill")
                            )
                            .font(.system(size: 9, weight: .bold))
                            Text(profile.name.isEmpty ? "Без названия" : profile.name)
                                .font(.system(size: 11, weight: .medium)).lineLimit(1)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .foregroundStyle(active ? Color.black : Color.white)
                        .background(
                            active ? profileAccent : Color.white.opacity(0.08), in: Capsule()
                        )
                        .overlay(
                            Capsule().strokeBorder(.white.opacity(active ? 0 : 0.18), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(model.busy)
                    .help(
                        model.state == .listening
                            ? "Переключить разговор на профиль «\(profile.name)»"
                            : "Начать разговор с профилем «\(profile.name)»"
                    )
                    .accessibilityLabel("Профиль \(profile.name)")
                    .accessibilityValue(active ? "Выбран" : "")
                }
            }
        }
        .frame(maxWidth: 460, alignment: .leading)
    }
}

/// RU ↔ EN local translation switch.
struct TranslationToggle: View {
    @ObservedObject var model: MeetingModel

    var body: some View {
        Button(action: model.toggleTranslation) {
            Label("Перевод RU ↔ EN", systemImage: "character.bubble")
                .foregroundStyle(model.translationEnabled ? profileAccent : .primary)
        }
        .help(
            LocalTranslator.isSupported
                ? (model.translationEnabled
                    ? "Выключить локальный перевод"
                    : "Переводить каждую фразу локально на этом Mac")
                : "Локальный перевод доступен в macOS 26 и новее"
        )
        .accessibilityValue(model.translationEnabled ? "Включён" : "Выключен")
    }
}

/// Settings → Context: create and edit conversation profiles.
struct ProfileSettingsView: View {
    @ObservedObject var model: MeetingModel
    @State private var editingID: UUID?

    private var index: Int? {
        let id = editingID ?? model.activeProfileID
        return model.profiles.firstIndex { $0.id == id }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Профили разговора").font(.headline)
            Text(
                "Каждый профиль — отдельная кнопка на главном экране. Нажатие выбирает профиль и сразу начинает разговор."
            )
            .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(model.profiles) { profile in
                    let selected = profile.id == (editingID ?? model.activeProfileID)
                    Button(profile.name.isEmpty ? "Без названия" : profile.name) {
                        editingID = profile.id
                    }
                    .buttonStyle(.bordered)
                    .tint(selected ? profileAccent : nil)
                }
                Button {
                    model.addProfile()
                    editingID = model.activeProfileID
                } label: {
                    Image(systemName: "plus")
                }
                .help("Добавить профиль")
            }
            if let index {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("Название", text: $model.profiles[index].name)
                        .textFieldStyle(.roundedBorder)
                    Toggle(
                        "Перевод RU ↔ EN (локально на Mac)", isOn: $model.profiles[index].translate)
                    Toggle(
                        "Автоматически отправлять разговор в ИИ", isOn: $model.profiles[index].useAI
                    )
                    Text("Контекст для ИИ: ваша роль, цель и важные факты").font(
                        .system(size: 12, weight: .medium))
                    TextEditor(text: $model.profiles[index].brief).font(.system(size: 13))
                        .frame(height: 200).border(Color.secondary.opacity(0.2))
                    Text(
                        "Например: обсуждаем пилот; моя роль — разработчик; не обещать сроки до оценки."
                    )
                    .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Spacer()
                        Button("Удалить профиль", role: .destructive) {
                            let id = model.profiles[index].id
                            editingID = nil
                            model.deleteProfile(id)
                        }
                        .disabled(model.profiles.count < 2)
                    }
                }
            }
        }
        .onDisappear { model.saveProfiles() }
    }
}
