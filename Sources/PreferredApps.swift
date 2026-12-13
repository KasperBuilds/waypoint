import AppKit

enum PreferredApps {
    private static let installed: [(hit: Hit, prefixes: [String])] = {
        let definitions: [(identifiers: [String], prefixes: [String])] = [
            (["com.google.Chrome"], ["chrome", "google chrome"]),
            (["com.spotify.client"], ["spotify"]),
            (["com.apple.Terminal"], ["terminal"]),
            (["ru.keepcoder.Telegram", "org.telegram.desktop"], ["telegram"]),
            (["com.apple.FaceTime"], ["facetime"]),
            (["com.apple.mail"], ["mail"]),
            (["com.apple.iCal"], ["calendar"])
        ]
        return definitions.compactMap { app in
            guard let url = app.identifiers.lazy.compactMap(NSWorkspace.shared.urlForApplication(withBundleIdentifier:)).first
            else { return nil }
            return (Hit(url: url, folder: false), app.prefixes)
        }
    }()

    static func matches(_ text: String, scope: Scope, directory: URL?) -> [Hit] {
        let prefix = IndexedName.fold(text)
        guard !prefix.isEmpty, directory == nil, scope == .all || scope == .apps else { return [] }
        return installed.compactMap { app in
            app.prefixes.contains { $0.hasPrefix(prefix) } ? app.hit : nil
        }
    }

    static func boosts(_ history: [String: Int], for matches: [Hit]) -> [String: Int] {
        var result = history
        for match in matches { result[match.id, default: 0] += 65 }
        return result
    }
}
