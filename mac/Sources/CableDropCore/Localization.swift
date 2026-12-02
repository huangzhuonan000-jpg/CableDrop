import Foundation

enum Strings {
    static let language: String = {
        let preferred = UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first
            ?? Locale.preferredLanguages.first ?? "en"
        return preferred.lowercased().hasPrefix("zh") ? "zh-Hans" : "en"
    }()

    static let bundle: Bundle = {
        var source = Bundle.main
        #if SWIFT_PACKAGE
        if source.bundleURL.pathExtension != "app" { source = Bundle.module }
        #endif
        guard let url = source.url(forResource: language, withExtension: "lproj"),
              let localized = Bundle(url: url) else { return source }
        return localized
    }()

    static func render(_ key: String, _ arguments: [String]) -> String {
        let template = bundle.localizedString(forKey: key, value: key, table: nil)
        guard !arguments.isEmpty else { return template }
        let parts = template.components(separatedBy: "%@")
        guard parts.count == arguments.count + 1 else { return template }
        var text = parts[0]
        for (argument, suffix) in zip(arguments, parts.dropFirst()) { text += argument + suffix }
        return text
    }
}

func L(_ key: String, _ arguments: String...) -> String {
    Strings.render(key, arguments)
}

// Keep the key and substitutions on the wire so each end can use its own language.
struct DisplayMessage: Codable, Equatable {
    let key: String
    var arguments: [String] = []
    var text: String { Strings.render(key, arguments) }
}
