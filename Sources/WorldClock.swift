import Foundation

enum WorldClock {
    static let defaults = ["UTC", "Europe/London", "America/New_York", "Asia/Singapore"]
    static let available = (["UTC"] + TimeZone.knownTimeZoneIdentifiers).filter { $0 != "Etc/UTC" }

    private static let fixedHours = ["UTC": 0, "GMT": 0, "EST": -5, "EDT": -4, "CST": -6, "CDT": -5,
                                     "MST": -7, "MDT": -6, "PST": -8, "PDT": -7, "SGT": 8, "HKT": 8,
                                     "JST": 9, "KST": 9, "CET": 1, "CEST": 2]
    private static let aliases = ["ET": "America/New_York", "CT": "America/Chicago", "MT": "America/Denver",
                                  "PT": "America/Los_Angeles", "LISBON": "Europe/Lisbon", "LONDON": "Europe/London",
                                  "SINGAPORE": "Asia/Singapore", "TOKYO": "Asia/Tokyo", "SYDNEY": "Australia/Sydney"]
    private static let identifiers = Dictionary(uniqueKeysWithValues: available.map { ($0.lowercased(), $0) })
    private static let pattern = #/(?i)([0-9]{1,2})(?::([0-9]{2}))?\s*(am|pm)?\s+([a-z][a-z0-9_/+-]*)/#

    struct Input {
        let hour: Int
        let minute: Int
        let label: String
        let zone: TimeZone

        func instant(on reference: Date) -> Date? {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let start = calendar.startOfDay(for: reference)
            guard let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: start,
                                           matchingPolicy: .strict, repeatedTimePolicy: .first),
                  calendar.isDate(date, inSameDayAs: reference) else { return nil }
            return date
        }
    }

    static func parse(_ text: String) -> [Input] {
        var end = text.startIndex
        var results: [Input] = []
        for match in text.matches(of: pattern) {
            guard text[end..<match.range.lowerBound].allSatisfy({ $0.isWhitespace || $0 == "," || $0 == ";" }) else { break }
            let (_, hours, minutes, suffix, name) = match.output
            guard var hour = Int(hours), let minute = Int(minutes ?? "0"), minute < 60 else { break }
            if let suffix {
                guard (1...12).contains(hour) else { break }
                hour = hour % 12 + (suffix.lowercased() == "pm" ? 12 : 0)
            } else {
                guard hour < 24 else { break }
            }
            let key = name.uppercased()
            let zone: TimeZone?
            if let offset = fixedHours[key] {
                zone = TimeZone(secondsFromGMT: offset * 3600)
            } else if let id = aliases[key] ?? identifiers[name.lowercased()] {
                zone = TimeZone(identifier: id)
            } else {
                zone = nil
            }
            guard let zone else { break }
            results.append(Input(hour: hour, minute: minute, label: String(name).uppercased(), zone: zone))
            end = match.range.upperBound
        }
        return results
    }

    static func name(_ id: String) -> String {
        id.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? id
    }

    static func time(_ date: Date, zone: TimeZone) -> String {
        format(date, zone: zone, template: "jm")
    }

    static func day(_ date: Date, zone: TimeZone) -> String {
        format(date, zone: zone, template: "EEE MMM d")
    }

    private static func format(_ date: Date, zone: TimeZone, template: String) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = zone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }
}
