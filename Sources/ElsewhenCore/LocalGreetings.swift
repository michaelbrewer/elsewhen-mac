import Foundation

public struct LocalGreeting: Equatable, Sendable {
    public let text: String
    public let roman: String
    public let language: String

    public init(text: String, roman: String, language: String) {
        self.text = text
        self.roman = roman
        self.language = language
    }
}

/// Time-aware local-language greetings ported from Elsewhen's MIT-licensed Greetings.js.
public final class LocalGreetings: Sendable {
    public static let shared = LocalGreetings()

    private struct Band: Decodable, Sendable {
        let from: Int
        let text: String
        let roman: String
    }

    private struct LanguageEntry: Decodable, Sendable {
        let name: String
        let bands: [Band]
    }

    private struct GreetingPayload: Decodable, Sendable {
        let languages: [String: LanguageEntry]
        let countries: [String: String]
        let overrides: [String: String]
        let zoneCountry: [String: String]
        let aliasCountry: [String: String]
    }

    private let payload: GreetingPayload?

    public init() {
        self.payload = Self.loadPayload()
    }

    public func greeting(forZoneID zoneID: String, localHour: Int) -> LocalGreeting {
        let fallback = defaultEnglishGreeting(hour: localHour)
        guard let payload else { return fallback }

        let key = languageKey(for: zoneID, payload: payload)
        guard let lang = payload.languages[key], !lang.bands.isEmpty else { return fallback }

        let h = max(0, min(23, localHour))
        var chosen = lang.bands[0]
        for band in lang.bands.dropFirst() {
            if band.from > h { break }
            chosen = band
        }
        return LocalGreeting(text: chosen.text, roman: chosen.roman, language: lang.name)
    }

    public func greeting(forZoneID zoneID: String, at date: Date) -> LocalGreeting {
        let tz = TimeZone(identifier: zoneID) ?? .current
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let hour = cal.component(.hour, from: date)
        return greeting(forZoneID: zoneID, localHour: hour)
    }

    private func languageKey(for zoneID: String, payload: GreetingPayload) -> String {
        if let override = payload.overrides[zoneID], payload.languages[override] != nil {
            return override
        }
        let country = payload.aliasCountry[zoneID] ?? payload.zoneCountry[zoneID] ?? ""
        if let langKey = payload.countries[country], payload.languages[langKey] != nil {
            return langKey
        }
        return "en"
    }

    private func defaultEnglishGreeting(hour: Int) -> LocalGreeting {
        let text: String
        switch max(0, min(23, hour)) {
        case 5..<12: text = "Good morning"
        case 12..<18: text = "Good afternoon"
        case 18..<24: text = "Good evening"
        default: text = "Good night"
        }
        return LocalGreeting(text: text, roman: "", language: "English")
    }

    private static func loadPayload() -> GreetingPayload? {
        let url = Bundle.module.url(forResource: "greetings", withExtension: "json")
            ?? Bundle.main.url(forResource: "greetings", withExtension: "json")
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(GreetingPayload.self, from: data)
    }
}
