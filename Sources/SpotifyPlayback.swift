import AppKit
import Combine

enum SpotifyDesktop {
    enum Status: Equatable {
        case checking, closed, stopped, denied, unavailable
        case track(Track)
    }

    struct Track: Equatable {
        let title: String
        let artist: String
        let paused: Bool
        let artworkURL: URL?
        let duration: TimeInterval?
        let position: TimeInterval?
        let sampledAt: Date

        func elapsed(at date: Date) -> TimeInterval? {
            guard let position else { return nil }
            let advance = paused ? 0 : max(0, date.timeIntervalSince(sampledAt))
            let elapsed = position + advance
            return duration.map { min(elapsed, $0) } ?? elapsed
        }
    }

    static let bundleID = "com.spotify.client"

    static let statusScript = """
        if application id "com.spotify.client" is not running then return "closed"
        with timeout of 5 seconds
            tell application id "com.spotify.client"
                if player state is stopped then return "stopped"
                set playbackState to "playing"
                if player state is paused then set playbackState to "paused"
                set song to current track
                set separator to character id 31
                set coverURL to ""
                set trackDuration to ""
                set trackPosition to ""
                try
                    set coverURL to (artwork url of song) as text
                end try
                try
                    set trackDuration to (duration of song) as text
                end try
                try
                    set trackPosition to player position as text
                end try
                return playbackState & separator & (name of song) & separator & (artist of song) & separator & coverURL & separator & trackDuration & separator & trackPosition
            end tell
        end timeout
        """

    enum Command: String {
        case previous = "previous track"
        case next = "next track"
        case togglePlayback = "playpause"

        var script: String {
            """
            if application id "com.spotify.client" is not running then return "closed"
            with timeout of 5 seconds
                tell application id "com.spotify.client" to \(rawValue)
            end timeout
            """
        }
    }

    static let playTrackScript = """
        on run arguments
            set trackURI to item 1 of arguments
            with timeout of 10 seconds
                tell application id "com.spotify.client"
                    play track trackURI
                end tell
            end timeout
        end run
        """

    @MainActor static func playTrack(id: String) async throws {
        guard !id.isEmpty, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            throw PlaybackError.unavailable
        }
        if !isRunning {
            guard let application = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                throw PlaybackError.notInstalled
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.hides = true
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                NSWorkspace.shared.openApplication(at: application, configuration: configuration) { runningApp, error in
                    if let error { continuation.resume(throwing: error) }
                    else if runningApp != nil { continuation.resume() }
                    else { continuation.resume(throwing: PlaybackError.unavailable) }
                }
            }
        }
        _ = try await run(playTrackScript, arguments: ["spotify:track:\(id)"])
    }

    static func parseStatus(_ output: String, sampledAt: Date = .now) -> Status {
        let response = output.trimmingCharacters(in: .newlines)
        if response == "closed" { return .closed }
        if response == "stopped" { return .stopped }
        let fields = response.split(separator: "\u{1f}", omittingEmptySubsequences: false)
        guard fields.count == 6, fields[0] == "playing" || fields[0] == "paused", !fields[1].isEmpty else {
            return .unavailable
        }
        let artworkURL = URL(string: String(fields[3])).flatMap { url -> URL? in
            url.scheme == "https" && url.host != nil ? url : nil
        }
        // Spotify's desktop scripting interface reports duration in milliseconds and position in seconds.
        let duration = Int32(fields[4]).flatMap { $0 > 0 ? Double($0) / 1000 : nil }
        let position = Double(fields[5].replacingOccurrences(of: ",", with: ".")).flatMap { value -> Double? in
            (0...Double(Int32.max)).contains(value) ? value : nil
        }
        return .track(Track(title: String(fields[1]), artist: String(fields[2]), paused: fields[0] == "paused",
                            artworkURL: artworkURL, duration: duration, position: position, sampledAt: sampledAt))
    }

    @MainActor static var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    static func run(_ script: String, arguments: [String] = []) async throws -> String {
        try await Task.detached(priority: .utility) {
            let process = Process()
            let output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script] + arguments
            process.standardOutput = output
            process.standardError = output
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let response = String(decoding: data, as: UTF8.self)
            guard process.terminationStatus == 0 else {
                if response.contains("(-1743)") { throw PlaybackError.denied }
                throw PlaybackError.unavailable
            }
            return response
        }.value
    }

    enum PlaybackError: Error {
        case denied, unavailable, notInstalled
    }
}

@MainActor
final class SpotifyPlayback: ObservableObject {
    @Published private(set) var status = SpotifyDesktop.Status.checking
    @Published private var sendingCommand = false
    private var readID: UUID?

    var canControlPlayback: Bool {
        guard case .track = status else { return false }
        return !sendingCommand
    }

    func monitor() async {
        while !Task.isCancelled {
            if !sendingCommand {
                await refresh()
                if status == .denied { return }
            }
            do { try await Task.sleep(for: .seconds(3)) }
            catch { return }
        }
    }

    func perform(_ command: SpotifyDesktop.Command) async {
        guard !sendingCommand, command == .togglePlayback || canControlPlayback else { return }
        guard SpotifyDesktop.isRunning else { status = .closed; return }
        sendingCommand = true
        readID = nil
        defer { sendingCommand = false }
        do {
            _ = try await SpotifyDesktop.run(command.script)
            try await Task.sleep(for: .milliseconds(200))
            await refresh()
        } catch SpotifyDesktop.PlaybackError.denied {
            status = .denied
        } catch {
            if !Task.isCancelled { status = .unavailable }
        }
    }

    func synchronizeTrack(title: String) async {
        readID = nil
        for delay in [100, 200, 400, 700] {
            try? await Task.sleep(for: .milliseconds(delay))
            await refresh()
            if case .track(let track) = status, track.title == title { return }
        }
    }

    func playTrack(id: String) async throws -> Bool {
        guard !sendingCommand else { return false }
        sendingCommand = true
        readID = nil
        defer { sendingCommand = false }
        try await SpotifyDesktop.playTrack(id: id)
        return true
    }

    private func refresh() async {
        guard readID == nil else { return }
        guard SpotifyDesktop.isRunning else { status = .closed; return }
        let id = UUID()
        readID = id
        defer {
            if readID == id { readID = nil }
        }

        let updated: SpotifyDesktop.Status
        do {
            updated = SpotifyDesktop.parseStatus(try await SpotifyDesktop.run(SpotifyDesktop.statusScript))
        } catch SpotifyDesktop.PlaybackError.denied {
            updated = .denied
        } catch {
            updated = .unavailable
        }
        if !Task.isCancelled, readID == id { status = updated }
    }
}
