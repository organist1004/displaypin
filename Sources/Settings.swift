import Foundation

final class Settings {
    static let shared = Settings()

    private let defaults = UserDefaults.standard

    private enum Key {
        static let language = "appLanguage"
        static let lastAppliedProfileID = "lastAppliedProfileID"
    }

    private init() {}

    var language: AppLanguage {
        get {
            guard let raw = defaults.string(forKey: Key.language),
                  let lang = AppLanguage(rawValue: raw) else {
                return .auto
            }
            return lang
        }
        set {
            defaults.set(newValue.rawValue, forKey: Key.language)
        }
    }

    var lastAppliedProfileID: UUID? {
        get {
            guard let raw = defaults.string(forKey: Key.lastAppliedProfileID) else {
                return nil
            }
            return UUID(uuidString: raw)
        }
        set {
            defaults.set(newValue?.uuidString, forKey: Key.lastAppliedProfileID)
        }
    }
}
