import Foundation

/// A saved conversation setup: AI context plus which helpers are active.
public struct ConversationProfile: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var brief: String
    /// Show local RU ↔ EN translation under every finished line.
    public var translate: Bool
    /// Automatically send finished blocks to the AI.
    public var useAI: Bool

    public init(
        id: UUID = UUID(), name: String, brief: String = "", translate: Bool = false,
        useAI: Bool = true
    ) {
        self.id = id
        self.name = name
        self.brief = brief
        self.translate = translate
        self.useAI = useAI
    }
}

public enum ConversationProfileStore {
    static let profilesKey = "conversationProfiles"
    static let activeKey = "activeConversationProfileID"

    public static func defaults(legacyBrief: String = "") -> [ConversationProfile] {
        [
            ConversationProfile(name: "Встреча", brief: legacyBrief, translate: false, useAI: true),
            ConversationProfile(
                name: "Переводчик",
                brief: "Быстрый разговор. Нужен только перевод между русским и английским.",
                translate: true, useAI: false),
        ]
    }

    /// Loads saved profiles. The first launch migrates the single legacy meeting brief.
    public static func load(from defaults: UserDefaults) -> (
        profiles: [ConversationProfile], activeID: UUID
    ) {
        var profiles: [ConversationProfile] = []
        if let data = defaults.data(forKey: profilesKey),
            let decoded = try? JSONDecoder().decode([ConversationProfile].self, from: data)
        {
            profiles = decoded
        }
        if profiles.isEmpty {
            profiles = Self.defaults(legacyBrief: defaults.string(forKey: "meetingBrief") ?? "")
        }
        let saved = defaults.string(forKey: activeKey).flatMap(UUID.init(uuidString:))
        let active = profiles.first { $0.id == saved }?.id ?? profiles[0].id
        return (profiles, active)
    }

    public static func save(
        _ profiles: [ConversationProfile], activeID: UUID, to defaults: UserDefaults
    ) {
        if let data = try? JSONEncoder().encode(profiles) {
            defaults.set(data, forKey: profilesKey)
        }
        defaults.set(activeID.uuidString, forKey: activeKey)
    }
}

public enum TranslationDirection: Equatable, Sendable {
    case russianToEnglish, englishToRussian

    public var source: String { self == .russianToEnglish ? "ru" : "en" }
    public var target: String { self == .russianToEnglish ? "en" : "ru" }

    /// Cheap script-based detection: Cyrillic majority means Russian, Latin majority means English.
    public static func detect(_ text: String) -> TranslationDirection? {
        var cyrillic = 0
        var latin = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0400...0x04FF: cyrillic += 1
            case 0x41...0x5A, 0x61...0x7A: latin += 1
            default: break
            }
        }
        guard cyrillic + latin > 0 else { return nil }
        return cyrillic >= latin ? .russianToEnglish : .englishToRussian
    }
}
