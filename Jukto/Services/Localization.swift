import Foundation
import Observation

/// The languages of the interface. English is written in the code; Russian and Kyrgyz are in
/// Resources/translations.json, one file for the Mac and the Windows app.
enum AppLanguage: String, CaseIterable, Identifiable {
    case english = "en", russian = "ru", kyrgyz = "ky"
    var id: String { rawValue }
    /// Its own name, the same in every language.
    var name: String {
        switch self { case .english: "English"; case .russian: "Русский"; case .kyrgyz: "Кыргызча" }
    }
    /// For the small switch at the bottom of the window.
    var short: String {
        switch self { case .english: "EN"; case .russian: "РУ"; case .kyrgyz: "КЫ" }
    }
    var locale: Locale { Locale(identifier: rawValue) }
    var next: AppLanguage { let all = Self.allCases; return all[(all.firstIndex(of: self)! + 1) % all.count] }

    /// The first of the Mac's languages that Jukto speaks.
    static var system: AppLanguage {
        for code in Locale.preferredLanguages {
            if let l = allCases.first(where: { code.lowercased().hasPrefix($0.rawValue) }) { return l }
        }
        return .english
    }
}

/// The chosen language. Any view that shows a text made with `L` is drawn again when it changes.
@Observable
final class Localization: @unchecked Sendable {
    static let shared = Localization()
    static let key = "language"

    private(set) var language: AppLanguage

    @ObservationIgnored private let table: [String: [String: String]] = {
        guard let url = Bundle.main.url(forResource: "translations", withExtension: "json"), let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: [String: String]].self, from: data)) ?? [:]
    }()
    @ObservationIgnored private let siteKeys: [String]

    private init() {
        siteKeys = table.keys.filter { $0.hasPrefix("site:") }.sorted()
        language = UserDefaults.standard.string(forKey: Self.key).flatMap(AppLanguage.init) ?? .system
    }

    @MainActor func choose(_ l: AppLanguage) {
        guard l != language else { return }
        language = l
        UserDefaults.standard.set(l.rawValue, forKey: Self.key)
        // The menus and dialogs that macOS itself draws follow the next time Jukto starts. macOS has no Kyrgyz: Russian then.
        UserDefaults.standard.set(l == .kyrgyz ? ["ky", "ru", "en"] : [l.rawValue], forKey: "AppleLanguages")
    }

    /// `key` is the English text; "Cancel|dialog" tells apart two meanings of one English word.
    func text(_ key: String, _ args: [Any]) -> String {
        let row = table[key]
        let s = row?[language.rawValue] ?? row?["en"] ?? String(key.split(separator: "|", maxSplits: 1).first ?? "")
        return Self.fill(s, args.map { "\($0)" })
    }

    static func fill(_ s: String, _ args: [String]) -> String {
        guard !args.isEmpty else { return s }
        var out = "", rest = Substring(s)
        while let open = rest.firstIndex(of: "{") {
            out += rest[..<open]
            let after = rest.index(after: open)
            if let close = rest[after...].firstIndex(of: "}"), let i = Int(rest[after..<close]), args.indices.contains(i) {
                out += args[i]; rest = rest[rest.index(after: close)...]
            } else { out += "{"; rest = rest[after...] }
        }
        return out + rest
    }

    /// Sites answer in English (through yt-dlp). The common answers are shown translated; Jukto itself keeps and
    /// reads the English text, so this is only for showing.
    func siteError(_ raw: String) -> String {
        guard language != .english else { return raw }
        var parts = raw.components(separatedBy: "\n\n")
        let low = parts[0].lowercased()
        for key in siteKeys {
            for marker in key.dropFirst("site:00:".count).split(separator: "|") {
                guard let r = low.range(of: marker), let s = table[key]?[language.rawValue] else { continue }
                if s.contains("{0}") {
                    guard let t = time(low[r.upperBound...]) else { return raw }
                    parts[0] = Self.fill(s, [t])
                } else { parts[0] = s }
                return parts.joined(separator: "\n\n")
            }
        }
        return raw
    }

    /// "ru" → "Russian", "Русский", "Орусча"
    static func languageName(_ code: String) -> String {
        guard let n = shared.language.locale.localizedString(forIdentifier: code), let first = n.first else { return code }
        return first.uppercased() + n.dropFirst()
    }

    /// "2 hours." → "2 ч"
    private func time(_ s: Substring) -> String? {
        let w = s.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        guard w.count >= 2, let n = Int(w[0]) else { return nil }
        if w[1].hasPrefix("minute") { return text("{0} min", [n]) }
        if w[1].hasPrefix("hour") { return text("{0} h", [n]) }
        if w[1].hasPrefix("day") { return text("{0} d", [n]) }
        return nil
    }
}

/// The text in the chosen language: `L("Save to {0}", folder)`.
func L(_ key: String, _ args: Any...) -> String { Localization.shared.text(key, args) }

/// 1 400 000 000 → "1.4 GB", 248 000 000 → "248 MB" (the way Finder counts); in Russian "1,4 ГБ".
func sizeText(_ bytes: Double) -> String {
    bytes >= 999_500_000 ? oneDecimal(bytes / 1e9) + " " + L("GB") : "\(max(1, Int((bytes / 1e6).rounded()))) " + L("MB")
}

/// 18 400 000 → "18.4 MB/s"
func speedText(_ bps: Double) -> String {
    let v = bps.isFinite ? max(0, bps) : 0
    if v >= 999_500_000 { return oneDecimal(v / 1e9) + " " + L("GB/s") }
    if v >= 999_500 { return oneDecimal(v / 1e6) + " " + L("MB/s") }
    return "\(Int((v / 1e3).rounded())) " + L("KB/s")
}

private func oneDecimal(_ v: Double) -> String { String(format: "%.1f", locale: Localization.shared.language.locale, v) }
