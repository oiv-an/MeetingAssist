import Foundation
import MeetingCore
import SwiftUI
import Translation

/// On-device RU ↔ EN translation through Apple's Translation framework. No network services.
actor LocalTranslator {
    enum Failure: Error { case notInstalled(TranslationDirection) }

    static var isSupported: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    private var sessions: [String: AnyObject] = [:]

    func translate(_ text: String, direction: TranslationDirection) async throws -> String {
        guard #available(macOS 26.0, *) else {
            throw MeetingError.message("Локальный перевод доступен в macOS 26 и новее.")
        }
        let session: TranslationSession
        if let existing = sessions[direction.source] as? TranslationSession {
            session = existing
        } else {
            let source = Locale.Language(identifier: direction.source)
            let target = Locale.Language(identifier: direction.target)
            let status = await LanguageAvailability().status(from: source, to: target)
            guard status == .installed else { throw Failure.notInstalled(direction) }
            session = TranslationSession(installedSource: source, target: target)
            sessions[direction.source] = session
        }
        do {
            return try await session.translate(text).targetText
        } catch {
            if TranslationError.notInstalled ~= error {
                sessions[direction.source] = nil
                throw Failure.notInstalled(direction)
            }
            throw error
        }
    }

    func reset() { sessions = [:] }
}

/// Hosts the system download prompt for missing translation languages.
struct TranslationDownloadHost: ViewModifier {
    @ObservedObject var model: MeetingModel
    /// Only the visible window hosts the prompt, so it never appears twice.
    var enabled: Bool

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.translationTask(configuration) { session in
                do {
                    try await session.prepareTranslation()
                    await model.translationDownloadFinished(error: nil)
                } catch {
                    await model.translationDownloadFinished(error: error)
                }
            }
        } else {
            content
        }
    }

    @available(macOS 15.0, *)
    private var configuration: TranslationSession.Configuration? {
        guard enabled else { return nil }
        return model.translationDownload.map {
            TranslationSession.Configuration(
                source: Locale.Language(identifier: $0.source),
                target: Locale.Language(identifier: $0.target))
        }
    }
}
