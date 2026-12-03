import Foundation

/// Keys and defaults for everything the user can change in Settings.
/// Views bind to these with `@AppStorage(SettingKey.x)`; non-view code reads `AppSettings.current`.
enum SettingKey {
    static let callsign = "callsign"
    static let aircraft = "aircraft"
    static let vocabulary = "vocabulary"
    static let cardFontSize = "cardFontSize"
    static let tapToReveal = "tapToReveal"
    static let sensitivityDB = "sensitivityDB"
    static let modelID = "modelID"
    static let keepScreenOn = "keepScreenOn"
}

enum Defaults {
    static let callsign = "N473VL"
    static let aircraft = "N473VL"
    /// Primes the model with local names and phrasing. Keep it short: a long prompt slows decoding
    /// and can leak words into silent clips.
    static let vocabulary = """
    Concord Ground, Concord Tower, Buchanan, Travis Approach, NorCal Approach. \
    Sling 473 Victor Lima. Runway 19 Right, 32 Left. Taxi via Alpha, hold short. \
    Squawk 0423. Altimeter 2992. Information Bravo. Niner, tree, fife.
    """
    static let cardFontSize: Double = 34
    static let tapToReveal = false
    /// How far above the background noise (in dB) audio must rise to count as a transmission.
    static let sensitivityDB: Double = 10
    static let modelID = ModelCatalog.defaultModel.id
    static let keepScreenOn = true
}

struct AppSettings {
    var callsign: String
    var aircraft: String
    var vocabulary: String
    var cardFontSize: Double
    var tapToReveal: Bool
    var sensitivityDB: Double
    var modelID: String
    var keepScreenOn: Bool

    static var current: AppSettings {
        let d = UserDefaults.standard
        return AppSettings(
            callsign: d.string(forKey: SettingKey.callsign) ?? Defaults.callsign,
            aircraft: d.string(forKey: SettingKey.aircraft) ?? Defaults.aircraft,
            vocabulary: d.string(forKey: SettingKey.vocabulary) ?? Defaults.vocabulary,
            cardFontSize: d.object(forKey: SettingKey.cardFontSize) as? Double ?? Defaults.cardFontSize,
            tapToReveal: d.object(forKey: SettingKey.tapToReveal) as? Bool ?? Defaults.tapToReveal,
            sensitivityDB: d.object(forKey: SettingKey.sensitivityDB) as? Double ?? Defaults.sensitivityDB,
            modelID: d.string(forKey: SettingKey.modelID) ?? Defaults.modelID,
            keepScreenOn: d.object(forKey: SettingKey.keepScreenOn) as? Bool ?? Defaults.keepScreenOn
        )
    }
}
