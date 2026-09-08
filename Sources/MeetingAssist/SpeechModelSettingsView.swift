import AppKit
import SwiftUI

struct SpeechModelSettingsView: View {
    @ObservedObject var installer: SpeechModelInstaller
    var canInstall: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Локальное распознавание · Parakeet v3", systemImage: "waveform")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if installer.installed { Image(systemName: "checkmark.circle.fill").foregroundStyle(.mint) }
            }
            if installer.installed {
                Text("Модель установлена. Распознавание готово к работе на этом Mac.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            } else if installer.downloading {
                HStack {
                    Text(installer.progress.message).font(.system(size: 12))
                    Spacer()
                    Text("\(Int((installer.progress.fraction * 100).rounded())) %")
                        .font(.system(size: 12)).monospacedDigit()
                }
                ProgressView(value: installer.progress.fraction).progressViewStyle(.linear)
                HStack {
                    Text("Настройки можно закрыть — загрузка продолжится.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(installer.cancelling ? "Отменяю…" : "Отменить", action: installer.cancel)
                        .disabled(installer.cancelling)
                }
            } else {
                Text("Скачайте модель один раз. После установки речь распознаётся без интернета.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                HStack {
                    Button(installer.error == nil ? "Скачать модель" : "Повторить загрузку", action: installer.download)
                        .buttonStyle(.borderedProminent).disabled(!canInstall)
                    Text("Источник: Hugging Face · FluidInference")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if installer.progress.message.hasPrefix("Загрузка отменена") {
                    Text(installer.progress.message).font(.caption).foregroundStyle(.secondary)
                }
            }
            if let error = installer.error {
                Text(error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(14)
            .background(Color(red: 0.11, green: 0.13, blue: 0.16), in: RoundedRectangle(cornerRadius: 12))
    }
}
