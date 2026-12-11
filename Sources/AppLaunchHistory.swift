import Foundation

struct AppLaunchHistory: Codable {
    private struct Launch: Codable {
        let path: String
        let query: String?
        let date: Date
    }

    private static let day: TimeInterval = 86_400
    private static let historyDuration = 28 * day
    private static let maximumLaunches = 2_048
    private var launches: [Launch] = []

    mutating func record(_ url: URL, query: String?, now: Date = .now) {
        guard url.isFileURL, url.pathExtension.lowercased() == "app" else { return }
        launches = Array(recentLaunches(now: now).suffix(Self.maximumLaunches - 1))
        launches.append(Launch(path: url.path, query: query.flatMap(Self.queryKey), date: now))
    }

    func boosts(for query: String, now: Date = .now) -> [String: Int] {
        let key = Self.queryKey(query)
        var scores: [String: Int] = [:]
        var picks: [String] = []
        for launch in recentLaunches(now: now).reversed() {
            let age = now.timeIntervalSince(launch.date)
            let weight = age < 7 * Self.day ? 3 : age < 14 * Self.day ? 2 : 1
            scores[launch.path] = min(36, scores[launch.path, default: 0] + weight)
            if let key, launch.query == key, picks.count < 5 { picks.append(launch.path) }
        }

        // Use the last few choices so a stray selection does not replace an established match.
        var votes: [String: Int] = [:]
        for path in picks { votes[path, default: 0] += 1 }
        if let highest = votes.values.max(), highest >= 2,
           let preferred = picks.first(where: { votes[$0] == highest }) {
            scores[preferred, default: 0] += 200
        }
        return scores
    }

    private func recentLaunches(now: Date) -> [Launch] {
        let cutoff = now.addingTimeInterval(-Self.historyDuration)
        return launches.filter { $0.date >= cutoff && $0.date <= now }
    }

    private static func queryKey(_ query: String) -> String? {
        let key = IndexedName.fold(query).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !key.isEmpty, key.count <= 128, !key.hasPrefix("/"), !key.hasPrefix("~") else { return nil }
        return key
    }
}
