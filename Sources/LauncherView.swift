import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

enum Mode: String {
    case search = "Search", saved = "Saved", clipboard = "Clipboard", snippets = "Snippets", workflows = "Workflows", spotify = "Spotify"

    var icon: String {
        switch self {
        case .search: "magnifyingglass"
        case .saved: "bookmark"
        case .clipboard: "clipboard"
        case .snippets: "text.quote"
        case .workflows: "bolt"
        case .spotify: "music.note"
        }
    }
}

struct Row: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    var hit: Hit?
    var process: RunningProcess?
    var applicationIcon: NSImage?
    var flag: String?
    var artworkURL: URL?
    var action: () -> Void
}

struct LauncherView: View {
    @ObservedObject var launcher: Launcher
    @ObservedObject var spotifyPlayback: SpotifyPlayback
    @AppStorage("worldClockZones") private var clockData = Data()
    @State private var editingClock = false
    @State private var editingSpotify = false
    @StateObject private var spotify = SpotifyIntegration()
    @State private var pendingTrack: SpotifyDesktop.Track?
    private var startingSpotifyTrack: Bool { pendingTrack != nil }
    @AppStorage("spotifyPlaybackEnabled") private var spotifyPlaybackEnabled = false
    @State private var clockTick = Date()
    @AppStorage("appLaunchHistory") private var launchHistoryData = Data()
    @State private var rankingVersion = 0
    @AppStorage("savedPaths") private var savedData = Data()
    @AppStorage("snippets") private var snippetData = Data()
    @AppStorage("workflows") private var workflowData = Data()
    @AppStorage("captureClipboard") private var captureClipboard = false
    @FocusState private var searchFocused: Bool
    @AppStorage("processSort") private var processSort = ProcessSort.cpu
    @State private var processes: [RunningProcess] = []
    @State private var processListLoaded = false
    @State private var processListFailed = false
    @StateObject private var speed = InternetSpeed()
    @StateObject private var miniCamera = MiniCamera()
    @State private var permissionPending = false
    @State private var calendarDate = Date()
    @State private var speedDetails = false
    @State private var mode = Mode.search
    @State private var scope = Scope.all
    @State private var query = ""
    @State private var directory: URL?
    @State private var hits: [Hit] = []
    @State private var hitsTerm = ""
    @State private var droppedHits: [Hit] = []
    @State private var index = 0
    @State private var searching = false
    @State private var status = ""
    @State private var editingSnippet: Snippet?
    @State private var editingWorkflow: Workflow?
    @State private var actions = false
    @State private var monitor: Any?

    private let accent = Color.accentColor

    private var saved: [String] { LocalLibrary.decode([String].self, from: savedData, fallback: []) }
    private var snippets: [Snippet] { LocalLibrary.decode([Snippet].self, from: snippetData, fallback: []) }
    private var workflows: [Workflow] { LocalLibrary.decode([Workflow].self, from: workflowData, fallback: []) }
    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var taskKey: [String] { [mode.rawValue, scope.rawValue, term, directory?.path ?? "", String(rankingVersion)] }
    private var launchHistory: AppLaunchHistory {
        LocalLibrary.decode(AppLaunchHistory.self, from: launchHistoryData, fallback: AppLaunchHistory())
    }

    private var clockZones: Binding<[String]> {
        Binding(get: { LocalLibrary.decode([String].self, from: clockData, fallback: WorldClock.defaults) },
                set: { if let data = try? JSONEncoder().encode($0) { clockData = data } })
    }

    private var utility: LauncherUtility? {
        guard mode == .search, directory == nil else { return nil }
        return LauncherUtility.matching(term)
    }

    private func showUtility(_ item: LauncherUtility) {
        resetSearch()
        query = item.keyword
    }

    private static let calculatorIcon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.calculator")
        .map { NSWorkspace.shared.icon(forFile: $0.path) }

    @State private var currencyRates: CurrencyConversion.Rates?
    @State private var ratesUnavailable = false

    private var conversion: CurrencyConversion? {
        guard mode == .search, directory == nil, scope == .all else { return nil }
        return CurrencyConversion(term)
    }

    private func refreshRates() async {
        while !Task.isCancelled {
            if let currencyRates, !ratesUnavailable {
                let remaining = 60 - Date.now.timeIntervalSince(currencyRates.fetched)
                if remaining > 0 {
                    do { try await Task.sleep(for: .seconds(remaining)) }
                    catch { return }
                }
            }
            do {
                let latest = try await CurrencyConversion.Rates.fetch()
                guard !Task.isCancelled else { return }
                currencyRates = latest
                ratesUnavailable = false
            } catch {
                guard !Task.isCancelled else { return }
                ratesUnavailable = true
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    private var calculation: Calculator.Result? {
        guard mode == .search, directory == nil, scope == .all else { return nil }
        return Calculator.evaluate(term)
    }

    private var resetOnDismiss: Bool {
        mode == .spotify || isSpotifyCommand || utility == .calendar || showsToday
    }

    private var showsToday: Bool {
        mode == .search && scope == .all && directory == nil && term.lowercased() == "today"
    }

    private var showsSpeedTest: Bool {
        mode == .search && directory == nil && term.lowercased() == "speedtest"
    }

    private var hasSpeedReadings: Bool { speed.progress != nil || speed.result != nil }

    private var speedStart: some View {
        VStack(spacing: 8) {
            if let error = speed.error {
                Text(error).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            Button("Run Speed Test") { startSpeedTest(.apple) }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var speedMeters: some View {
        let live = speed.progress != nil
        let download = speed.result?.download ?? (live ? speed.downloadSamples.last : nil)
        let upload = speed.result?.upload ?? (live ? speed.uploadSamples.last : nil)
        let peak = max(speed.downloadSamples.max() ?? 0, speed.uploadSamples.max() ?? 0,
                       download ?? 0, upload ?? 0)
        let maximum = [100.0, 250, 500, 1000, 2500, 5000, 10_000].first { $0 >= peak } ?? 25_000
        return VStack(spacing: 11) {
            HStack(spacing: 11) {
                SpeedMeter(title: "Download", icon: "arrow.down", color: .blue, value: download,
                           samples: speed.downloadSamples, maximum: maximum)
                SpeedMeter(title: "Upload", icon: "arrow.up", color: .teal, value: upload,
                           samples: speed.uploadSamples, maximum: maximum)
            }
            .animation(.easeOut(duration: 0.28), value: download)
            .animation(.easeOut(duration: 0.28), value: upload)
            if live {
                Text(download == nil && upload == nil ? "Waiting for live readings…" : "Live network traffic")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let result = speed.result {
                let metrics = result.metrics.filter {
                    ["Idle latency", "Jitter", "Packet loss", "Responsiveness under load"].contains($0.label)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) {
                        ForEach(metrics, id: \.label) { metric in
                            Text("\(metric.label)  \(metric.value)").fixedSize()
                        }
                    }
                    VStack(spacing: 4) {
                        ForEach(metrics, id: \.label) { metric in
                            Text("\(metric.label)  \(metric.value)")
                        }
                    }
                }.font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }

    private var speedRows: [Row] {
        if let provider = speed.progress {
            return [Row(id: "speed-progress", title: "Testing connection…", subtitle: provider.rawValue,
                        icon: "gauge.with.dots.needle.67percent") { }]
        }
        guard let result = speed.result else {
            return [Row(id: "speed-start", title: "Run Speed Test",
                        subtitle: speed.error ?? SpeedProvider.apple.rawValue, icon: "gauge.with.dots.needle.67percent") {
                startSpeedTest(.apple)
            }]
        }
        var rows = result.metrics.map { label, value in
            Row(id: "speed-\(label)", title: value, subtitle: label, icon: "speedometer") { copy("\(label): \(value)") }
        }
        if let url = result.resultURL {
            rows.append(Row(id: "speed-result-link", title: "View Speedtest Result", subtitle: url.host ?? result.provider.rawValue,
                            icon: "link") { open(url) })
        }
        return rows
    }

    private func toggleSpeedDetails() {
        speedDetails.toggle()
        index = 0
        actions = false
    }

    private func startSpeedTest(_ provider: SpeedProvider) {
        index = 0
        status = ""
        actions = false
        if speed.progress == nil { speedDetails = false }
        speed.start(provider)
    }

    private var processFilter: String? {
        guard mode == .search, directory == nil else { return nil }
        let words = term.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard words.first?.lowercased() == "kill" else { return nil }
        return words.count == 2 ? String(words[1]) : ""
    }

    private var processResults: [RunningProcess] {
        guard let filter = processFilter else { return [] }
        return processes.filter { $0.matches(filter) }.sorted(by: processSort.precedes)
    }

    private func processRow(_ process: RunningProcess) -> Row {
        let memory = ByteCountFormatter.string(fromByteCount: process.memoryKiB * 1024, countStyle: .memory)
        let cpu = process.cpu.formatted(.number.precision(.fractionLength(1)))
        return Row(id: process.id, title: process.name, subtitle: "PID \(process.pid) · \(cpu)% CPU · \(memory)",
                   icon: "waveform.path", process: process) { confirmStop(process, force: false) }
    }

    private var showsClock: Bool { mode == .search && directory == nil && term.lowercased() == "now" }

    private var clockInputs: [WorldClock.Input] {
        guard mode == .search, directory == nil else { return [] }
        return conversion == nil ? WorldClock.parse(term) : []
    }

    private func clockRow(id: String, date: Date, zone: TimeZone, label: String) -> Row {
        let time = WorldClock.time(date, zone: zone)
        let day = WorldClock.day(date, zone: zone)
        return Row(id: id, title: time, subtitle: "\(label) · \(day)", icon: "clock") {
            copy("\(time) · \(day) · \(label)")
        }
    }

    private var clockRows: [Row] {
        let local = TimeZone.autoupdatingCurrent
        if showsClock {
            let now = clockTick
            let localRow = clockRow(id: "clock-local", date: now, zone: local,
                                    label: "Local · \(WorldClock.name(local.identifier))")
            let cities = clockZones.wrappedValue.compactMap { id -> Row? in
                guard let zone = TimeZone(identifier: id), zone.identifier != local.identifier else { return nil }
                return clockRow(id: id, date: now, zone: zone, label: WorldClock.name(id))
            }
            return [localRow] + cities
        }
        return clockInputs.enumerated().map { position, input in
            let id = "clock-input-\(position)"
            guard let date = input.instant(on: clockTick) else {
                return Row(id: id, title: "Time does not occur today", subtitle: input.label, icon: "clock") { }
            }
            let source = WorldClock.time(date, zone: input.zone)
            return clockRow(id: id, date: date, zone: local,
                            label: "\(source) \(input.label) → \(WorldClock.name(local.identifier))")
        }
    }

    private func matches(_ text: String) -> Bool { term.isEmpty || text.localizedStandardContains(term) }

    private func fileRow(_ hit: Hit) -> Row {
        Row(id: hit.id, title: hit.app ? hit.url.deletingPathExtension().lastPathComponent : hit.name,
            subtitle: hit.location, icon: hit.folder ? "folder.fill" : hit.app ? "app" : "doc",
            hit: hit) { open(hit.url) }
    }

    private var isSpotifyCommand: Bool {
        mode == .search && scope == .all && directory == nil
            && ["sp", "spotify search"].contains(term.lowercased())
    }

    private var spotifyPreview: Bool { isSpotifyCommand || (mode == .spotify && term.isEmpty) }

    private var monitorsSpotify: Bool {
        (isSpotifyCommand || mode == .spotify) && launcher.panelVisible && spotifyPlaybackEnabled
    }

    private static let spotifyPlayerHeight: CGFloat = 76

    private var nowPlaying: some View {
        HStack(spacing: 10) {
            if spotifyPlaybackEnabled {
                switch pendingTrack.map(SpotifyDesktop.Status.track) ?? spotifyPlayback.status {
                case .track(let track):
                    spotifyTrack(track)
                    HStack(spacing: 10) {
                        Button("Previous Track", systemImage: "backward.end.fill") {
                            Task { await spotifyPlayback.perform(.previous) }
                        }
                        .help("Previous track (⌘←)")
                        Button {
                            Task { await spotifyPlayback.perform(.togglePlayback) }
                        } label: {
                            Label(track.paused ? "Play" : "Pause", systemImage: track.paused ? "play.fill" : "pause.fill")
                                .frame(width: 16)
                        }
                        .help(track.paused ? "Play (⌘P)" : "Pause (⌘P)")
                        Button("Next Track", systemImage: "forward.end.fill") {
                            Task { await spotifyPlayback.perform(.next) }
                        }
                        .help("Next track (⌘→)")
                    }
                    .labelStyle(.iconOnly)
                    .disabled(startingSpotifyTrack || !spotifyPlayback.canControlPlayback)
                case .closed:
                    spotifyPlayerMessage("Open Spotify to see what’s playing")
                case .stopped:
                    spotifyPlayerMessage("Nothing is playing")
                case .checking:
                    spotifyPlayerMessage("Checking Spotify…")
                case .denied:
                    spotifyPlayerMessage("Spotify automation access is off")
                    Button("Automation Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"),
                           NSWorkspace.shared.open(url) { launcher.hide() }
                    }
                case .unavailable:
                    spotifyPlayerMessage("Spotify playback is unavailable")
                }
            } else {
                spotifyPlayerMessage("Spotify")
                Button("Now Playing") { spotifyPlaybackEnabled = true }
            }
            if spotifyPreview {
                Button(spotify.connected ? "Spotify Settings" : "Connect Spotify", systemImage: "gearshape") {
                    editingSpotify = true
                }
                .labelStyle(.iconOnly)
                .help(spotify.connected ? "Spotify Settings" : "Connect Spotify")
            }
        }
        .buttonStyle(.borderless)
        .font(.system(size: 14))
        .padding(.horizontal, 19)
        .frame(height: spotifyPlaybackEnabled ? Self.spotifyPlayerHeight : 48)
    }

    private func spotifyPlayerMessage(_ message: String) -> some View {
        Label(message, systemImage: "music.note")
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func spotifyTrack(_ track: SpotifyDesktop.Track) -> some View {
        let subtitle = [track.artist, track.paused ? "Paused" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(spacing: 12) {
            AsyncImage(url: track.artworkURL) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Image(systemName: "music.note")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.primary.opacity(0.06))
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).fontWeight(.medium).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                TimelineView(.periodic(from: track.sampledAt, by: 1)) { context in
                    spotifyProgress(elapsed: track.elapsed(at: context.date), duration: track.duration)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func spotifyProgress(elapsed: TimeInterval?, duration: TimeInterval?) -> some View {
        let elapsedText = playbackTime(elapsed)
        let durationText = playbackTime(duration)
        return HStack(spacing: 8) {
            Text(elapsedText)
            if let elapsed, let duration {
                ProgressView(value: elapsed, total: duration)
                    .progressViewStyle(.linear)
                    .controlSize(.mini)
            } else {
                Spacer()
            }
            Text(durationText)
        }
        .font(.system(size: 11).monospacedDigit())
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(elapsedText) of \(durationText)")
    }

    private func playbackTime(_ seconds: TimeInterval?) -> String {
        guard let seconds else { return "—" }
        return Duration.seconds(seconds.rounded(.down))
            .formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }

    private var spotifyRows: [Row] {
        let query = term
        guard !query.isEmpty, let web = SpotifyCatalog.webSearchURL(query) else { return [] }
        var rows: [Row] = []
        if spotify.connected && spotify.resultsQuery == query {
            rows = spotify.results.map { item in
                Row(id: "spotify-\(item.type)-\(item.id)", title: item.name, subtitle: item.subtitle,
                    icon: "music.note", applicationIcon: SpotifyIntegration.applicationIcon, artworkURL: item.artworkURL) {
                    openSpotifyItem(item)
                }
            }
        }
        let subtitle = spotify.resultsQuery == query ? spotify.searchMessage ?? query : query
        rows.append(Row(id: "spotify-web", title: "Search on Spotify", subtitle: subtitle,
                        icon: "music.note", applicationIcon: SpotifyIntegration.applicationIcon) { open(web) })
        return rows
    }

    private func openSpotifyItem(_ item: SpotifyItem) {
        guard item.type == "track" else {
            if NSWorkspace.shared.urlForApplication(withBundleIdentifier: SpotifyDesktop.bundleID) != nil,
               let desktop = URL(string: "spotify:\(item.type):\(item.id)"), NSWorkspace.shared.open(desktop) {
                finishOpen()
            } else { open(item.url) }
            return
        }
        guard !startingSpotifyTrack else { return }
        pendingTrack = SpotifyDesktop.Track(
            title: item.name, artist: item.artists?.map(\.name).joined(separator: ", ") ?? "",
            paused: false, artworkURL: item.artworkURL,
            duration: item.duration_ms.flatMap { $0 > 0 ? Double($0) / 1000 : nil },
            position: 0, sampledAt: .now
        )
        status = ""
        let selectedQuery = term
        let maintainFocus = launcher.panel.isKeyWindow
        Task {
            defer { pendingTrack = nil }
            do {
                if await spotify.playOnMac(id: item.id) {
                    if mode == .spotify && term == selectedQuery { query = "" }
                    await spotifyPlayback.synchronizeTrack(title: item.name)
                    return
                }

                let workspace = NSWorkspace.shared
                let observer = workspace.notificationCenter.addObserver(
                    forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
                ) { notification in
                    guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                          app.bundleIdentifier == SpotifyDesktop.bundleID else { return }
                    MainActor.assumeIsolated {
                        if maintainFocus && mode == .spotify && term == selectedQuery {
                            refocusSpotifyPlayer()
                        }
                    }
                }
                defer { workspace.notificationCenter.removeObserver(observer) }
                let started = try await spotifyPlayback.playTrack(id: item.id)
                guard started else { return }
                await spotifyPlayback.synchronizeTrack(title: item.name)
                if mode == .spotify && term == selectedQuery {
                    if maintainFocus { refocusSpotifyPlayer() }
                    query = ""
                }
            } catch SpotifyDesktop.PlaybackError.denied {
                if mode == .spotify && term == selectedQuery {
                    status = "Allow Waypoint to control Spotify under Privacy & Security → Automation."
                }
            } catch SpotifyDesktop.PlaybackError.notInstalled {
                if mode == .spotify && term == selectedQuery { status = "Install Spotify to play tracks in the background." }
            } catch {
                if mode == .spotify && term == selectedQuery {
                    status = "Couldn’t play this track in Spotify."
                }
            }
        }
    }

    private func refocusSpotifyPlayer() {
        guard launcher.panelVisible, let foregroundApp = NSWorkspace.shared.frontmostApplication,
              foregroundApp.bundleIdentifier == SpotifyDesktop.bundleID else { return }
        foregroundApp.hide()
        NSApp.activate(ignoringOtherApps: true)
        launcher.panel.makeKeyAndOrderFront(nil)
    }

    private var rows: [Row] {
        switch mode {
        case .search:
            if isSpotifyCommand || showsToday { return [] }
            if let conversion {
                guard let currencyRates else { return [] }
                let time = currencyRates.fetched.formatted(date: .omitted, time: .shortened)
                let label = ratesUnavailable ? "Cached rate" : "Coinbase"
                return conversion.results(using: currencyRates).map { currency, value in
                    Row(id: currency.rawValue, title: "\(value) \(currency.rawValue)",
                        subtitle: "\(label) · \(time) · Return to copy", icon: "banknote", flag: currency.flag) {
                        copy(value)
                    }
                }
            }
            if let calculation {
                guard case let .answer(answer) = calculation else { return [] }
                return [Row(id: "calculator", title: answer, subtitle: "Return to copy",
                            icon: "equal.circle", applicationIcon: Self.calculatorIcon) {
                    copy(answer)
                }]
            }
            if term.isEmpty, directory == nil, !droppedHits.isEmpty { return droppedHits.map(fileRow) }
            if showsSpeedTest { return speedRows }
            if processFilter != nil { return processResults.map(processRow) }
            if showsClock || !clockInputs.isEmpty { return clockRows }
            if directory == nil && term.isEmpty {
                guard scope == .all || scope == .folders else { return [] }
                return quickLocations.map { label, url in
                    Row(id: url.path, title: label, subtitle: url.path,
                        icon: "folder.fill", hit: Hit(url: url, folder: true)) { browse(url) }
                }
            }
            if directory == nil, term.hasPrefix("/") || term.hasPrefix("~") {
                if let url = LocalLibrary.openTarget(term) {
                    var folder: ObjCBool = false
                    _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &folder)
                    return [fileRow(Hit(url: url, folder: folder.boolValue && url.pathExtension != "app"))]
                }
            }
            let currentHits = hitsTerm == term ? hits : []
            let available = currentHits.isEmpty ? PreferredApps.matches(term, scope: scope, directory: directory) : currentHits
            let localRows = available.map(fileRow)
            guard directory == nil, scope == .all,
                  let url = ChromeSearch.url(for: term, hasLocalMatches: !available.isEmpty) else { return localRows }
            let web = Row(id: "chrome-web-search", title: "Search Google in Chrome", subtitle: term,
                          icon: "globe", applicationIcon: ChromeSearch.applicationIcon) {
                Task {
                    do {
                        try await ChromeSearch.open(url)
                        finishOpen()
                    } catch { status = error.localizedDescription }
                }
            }
            let query = IndexedName.fold(term)
            var exact: [Row] = []
            var partial: [Row] = []
            for (hit, row) in zip(available, localRows) {
                let name = IndexedName.fold(hit.name)
                let stem = IndexedName.fold(hit.url.deletingPathExtension().lastPathComponent)
                if name == query || stem == query { exact.append(row) }
                else { partial.append(row) }
            }
            return exact + [web] + partial
        case .saved:
            return saved.filter(matches).map { path in
                var folder: ObjCBool = false
                _ = FileManager.default.fileExists(atPath: path, isDirectory: &folder)
                let url = URL(fileURLWithPath: path)
                return fileRow(Hit(url: url, folder: folder.boolValue && url.pathExtension != "app"))
            }
        case .clipboard:
            return launcher.clipboard.filter(matches).map { value in
                Row(id: value, title: value, subtitle: "Copy to clipboard", icon: "clipboard") { copy(value) }
            }
        case .snippets:
            return snippets.filter { matches($0.name) || matches($0.text) }.map { snippet in
                Row(id: snippet.id.uuidString, title: snippet.name, subtitle: snippet.text, icon: "text.quote") {
                    let value = snippet.text.replacingOccurrences(of: "{date}", with: Date.now.formatted(date: .abbreviated, time: .omitted))
                        .replacingOccurrences(of: "{clipboard}", with: NSPasteboard.general.string(forType: .string) ?? "")
                    copy(value)
                }
            }
        case .spotify:
            return spotifyRows
        case .workflows:
            return workflows.filter { matches($0.name) }.map { workflow in
                Row(id: workflow.id.uuidString, title: workflow.name, subtitle: workflow.steps.map(\.kind.rawValue).joined(separator: " → "), icon: "bolt") {
                    run(workflow)
                }
            }
        }
    }

    private var compact: Bool {
        mode == .search && directory == nil && term.isEmpty && droppedHits.isEmpty && status.isEmpty
    }

    private var sizesToContent: Bool { showsToday || spotifyPreview || utility != nil || (showsSpeedTest && !speedDetails) }

    private static let resultHeight: CGFloat = 48
    private static let resultSpacing: CGFloat = 4

    private var panelWidth: CGFloat {
        if spotifyPreview { return 480 }
        switch utility {
        case .camera: return 464
        case .calendar: return 480
        case nil: return showsSpeedTest ? (hasSpeedReadings ? 560 : 390) : LauncherPanel.searchSize.width
        }
    }

    private var panelHeight: CGFloat {
        let headerHeight = LauncherPanel.searchSize.height
        if compact { return headerHeight }
        if processFilter != nil { return 440 }
        let contextHeight: CGFloat = directory != nil || mode == .clipboard || mode == .snippets
            || mode == .workflows || mode == .spotify || showsSpeedTest || showsClock || !clockInputs.isEmpty ? 40 : 0
        let statusHeight: CGFloat = status.isEmpty ? 0 : 35
        let resultsHeight = max(105, CGFloat(rows.count) * (Self.resultHeight + Self.resultSpacing) + 8)
        let playbackHeight: CGFloat = mode == .spotify && spotifyPlaybackEnabled ? Self.spotifyPlayerHeight : 0
        return min(440, headerHeight + 1 + contextHeight + playbackHeight + resultsHeight + statusHeight)
    }

    private var quickLocations: [(label: String, url: URL)] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [("Home", home), ("Documents", home.appendingPathComponent("Documents")),
                ("Downloads", home.appendingPathComponent("Downloads")), ("Macintosh HD", URL(fileURLWithPath: "/"))]
    }

    private var selected: Row? { rows.indices.contains(index) ? rows[index] : nil }

    var body: some View {
        VStack(spacing: 0) {
            header
            if showsToday {
                Divider()
                if launcher.panelVisible { TodayView(permissionPending: $permissionPending) }
            } else if spotifyPreview {
                Divider()
                nowPlaying
            } else if !compact {
                Divider()
                options
                if utility == .camera {
                    MiniCameraView(camera: miniCamera)
                } else if utility == .calendar {
                    MiniCalendarView(selected: $calendarDate, calendar: .autoupdatingCurrent, copy: copy)
                } else if showsSpeedTest && !speedDetails {
                    if hasSpeedReadings {
                        speedMeters
                    } else {
                        speedStart
                    }
                } else {
                    results
                }
                if !status.isEmpty {
                    Text(status)
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }
            }
        }
        .frame(width: panelWidth, height: sizesToContent ? nil : panelHeight)
        .fixedSize(horizontal: false, vertical: sizesToContent)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            DispatchQueue.main.async { launcher.resizePanel(to: size) }
        }
        .onReceive(launcher.$droppedURLs) { urls in
            if !urls.isEmpty { receiveFiles(urls) }
        }
        .background {
            RoundedRectangle(cornerRadius: 14)
                .fill(.regularMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(launcher.fileDropTargeted ? accent : .primary.opacity(0.10),
                                      lineWidth: launcher.fileDropTargeted ? 2 : 1)
                }
        }
        .task(id: launcher.panelVisible && conversion != nil) {
            if launcher.panelVisible && conversion != nil { await refreshRates() }
        }
        .task(id: taskKey) { await refresh() }
        .task(id: [mode.rawValue, term, String(spotify.connected)]) {
            if mode == .spotify { await spotify.search(term) }
        }
        .onReceive(launcher.$utilityRequest.compactMap { $0 }) { showUtility($0) }
        .onChange(of: utility) { _, item in
            if item != .camera { miniCamera.stop() }
            if item == .calendar { calendarDate = .now }
        }
        .onChange(of: launcher.panelVisible) { _, visible in
            if !visible {
                miniCamera.stop()
                if resetOnDismiss { resetSearch() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            guard launcher.panelVisible, resetOnDismiss, !editingSpotify else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                guard !NSApp.isActive, launcher.panelVisible, resetOnDismiss,
                      !editingSpotify, !permissionPending, launcher.panel.attachedSheet == nil else { return }
                launcher.hide()
            }
        }
        .onDisappear { miniCamera.stop() }
        .task(id: launcher.panelVisible && processFilter != nil) { await refreshProcesses() }
        .task(id: monitorsSpotify) {
            if monitorsSpotify { await spotifyPlayback.monitor() }
        }
        .onChange(of: term) { _, _ in
            index = 0; status = ""; hits = []; actions = false
            if !term.isEmpty { droppedHits = [] }
            if showsClock || !clockInputs.isEmpty { clockTick = .now }
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now in
            if showsClock && Int(now.timeIntervalSince1970 / 60) != Int(clockTick.timeIntervalSince1970 / 60) {
                clockTick = now
            }
        }
        .onChange(of: launcher.clockSettingsRequest) { _, _ in editingClock = true }
        .sheet(isPresented: $editingClock) { ClockSettings(zones: clockZones) }
        .sheet(isPresented: $editingSpotify) { SpotifySettings(spotify: spotify, window: launcher.panel) }
        .onChange(of: launcher.focusRequest) { _, _ in searchFocused = true }
        .onAppear {
            searchFocused = true
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard let window = event.window ?? NSApp.keyWindow,
                      window === launcher.panel || window.sheetParent === launcher.panel else { return event }
                if handleTextEditing(event, in: window) { return nil }
                guard window === launcher.panel, !editingClock, !editingSpotify, editingSnippet == nil, editingWorkflow == nil else {
                    return event
                }
                return handle(event) ? nil : event
            }
        }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
        .sheet(item: $editingSnippet) { snippet in
            SnippetEditor(snippet: snippet) { value in
                var values = snippets
                if let i = values.firstIndex(where: { $0.id == value.id }) { values[i] = value } else { values.append(value) }
                if let data = try? JSONEncoder().encode(values) { snippetData = data }
            }
        }
        .sheet(item: $editingWorkflow) { workflow in
            WorkflowEditor(workflow: workflow) { value in
                var values = workflows
                if let i = values.firstIndex(where: { $0.id == value.id }) { values[i] = value } else { values.append(value) }
                if let data = try? JSONEncoder().encode(values) { workflowData = data }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: isSpotifyCommand ? Mode.spotify.icon : mode.icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(placeholder, text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 24))
                .focused($searchFocused)
                .accessibilityLabel(placeholder)
            if searching {
                ProgressView().controlSize(.small).accessibilityLabel("Searching")
            }
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
            if mode == .search && directory == nil && !isSpotifyCommand && !showsToday && utility == nil && processFilter == nil && !showsSpeedTest && !showsClock && clockInputs.isEmpty {
                Picker("File type", selection: $scope) {
                    ForEach(Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .onChange(of: scope) { _, _ in index = 0; hits = []; actions = false; searchFocused = true }
            }
        }.font(.system(size: 14)).padding(.horizontal, 19).frame(height: LauncherPanel.searchSize.height)
    }

    private var placeholder: String {
        switch mode {
        case .search: directory == nil ? "Find a file, folder, or app" : "Filter this folder"
        case .saved: "Search saved locations"
        case .clipboard: "Search clipboard history"
        case .snippets: "Search snippets"
        case .workflows: "Search workflows"
        case .spotify: "Search Spotify"
        }
    }

    @ViewBuilder private var options: some View {
        switch mode {
        case .search:
            if utility == .camera {
                contextBar {
                    Text("Mini Camera").foregroundStyle(.secondary)
                    Spacer()
                    if miniCamera.state == .live || miniCamera.state == .starting {
                        Button("Stop Camera") { miniCamera.stop() }
                    }
                }
            } else if showsSpeedTest {
                contextBar {
                    Text(speed.progress?.rawValue ?? speed.result?.provider.rawValue ?? "Internet Speed").foregroundStyle(.secondary)
                    Spacer()
                    if speed.progress != nil {
                        ProgressView().controlSize(.small)
                        Button("Cancel") { speed.cancel() }
                    } else {
                        if let result = speed.result {
                            Button(speedDetails ? "Show Dials" : "Details") { toggleSpeedDetails() }
                                .help("Toggle detailed results (⌘L)")
                            Button("Copy Results") { copy(result.summary) }
                        }
                        Menu("Run") {
                            Button(SpeedProvider.apple.rawValue) { startSpeedTest(.apple) }
                            if SpeedProvider.ooklaExecutable != nil {
                                Button(SpeedProvider.ookla.rawValue) { startSpeedTest(.ookla) }
                            } else if let url = URL(string: "https://www.speedtest.net/apps/cli") {
                                Button("Get Ookla CLI…") { open(url) }
                            }
                        }.fixedSize()
                    }
                }
            } else if processFilter != nil {
                contextBar {
                    Text("Processes").foregroundStyle(.secondary)
                    Spacer()
                    Picker("Sort by", selection: $processSort) {
                        ForEach(ProcessSort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.fixedSize()
                    .onChange(of: processSort) { _, _ in index = 0; actions = false }
                }
            } else if showsClock || !clockInputs.isEmpty {
                contextBar {
                    Text(showsClock ? "World Clock" : "Local time").foregroundStyle(.secondary)
                    Spacer()
                    Button("Time Zone Settings", systemImage: "gearshape") { editingClock = true }
                }
            } else if let directory {
                contextBar {
                    if directory.path != "/" {
                        Button { browse(directory.deletingLastPathComponent()) } label: { Image(systemName: "arrow.up") }
                            .help("Parent folder").accessibilityLabel("Parent folder")
                    }
                    Text((directory.path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("All locations") { resetSearch() }
                }
            }
        case .saved:
            EmptyView()
        case .clipboard:
            contextBar {
                Toggle("Capture copied text", isOn: $captureClipboard).toggleStyle(.switch).controlSize(.mini)
                    .onChange(of: captureClipboard) { _, enabled in if !enabled { launcher.clipboard = []; index = 0 } }
                Spacer()
                Button("Clear history") { launcher.clipboard = []; index = 0 }.disabled(launcher.clipboard.isEmpty)
            }
        case .snippets:
            contextBar {
                Button("New snippet", systemImage: "plus") { editingSnippet = Snippet(name: "", text: "") }
                Spacer()
            }
        case .spotify:
            contextBar {
                Button { switchMode(.search) } label: { Image(systemName: "chevron.left") }
                    .help("Back to file search").accessibilityLabel("Back to file search")
                Text("Spotify").foregroundStyle(.secondary)
                Spacer()
                if !spotifyPlaybackEnabled {
                    Button("Now Playing") { spotifyPlaybackEnabled = true }
                }
                Button(spotify.connected ? "Spotify Settings" : "Connect Spotify") { editingSpotify = true }
            }
            if spotifyPlaybackEnabled { nowPlaying }
        case .workflows:
            contextBar {
                Button("New workflow", systemImage: "plus") { editingWorkflow = Workflow(name: "", steps: [Step()]) }
                Spacer()
            }
        }
    }

    private func contextBar<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 9, content: content)
            .buttonStyle(.borderless)
            .font(.system(size: 14))
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
    }

    private var results: some View {
        let displayedRows = rows
        return ScrollViewReader { reader in
            ScrollView {
                if displayedRows.isEmpty {
                    Text(emptyMessage)
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 42)
                } else {
                    LazyVStack(spacing: Self.resultSpacing) {
                        ForEach(Array(displayedRows.enumerated()), id: \.element.id) { position, row in
                            HStack(spacing: 10) {
                                resultButton(row, position: position)
                                if position == index {
                                    Button { actions.toggle() } label: {
                                        Image(systemName: "ellipsis.circle").font(.system(size: 21)).frame(width: 38, height: 40)
                                    }.buttonStyle(.plain).accessibilityLabel("Actions")
                                        .popover(isPresented: $actions, arrowEdge: .trailing) { actionList(row) }
                                }
                            }.padding(.horizontal, 12).frame(height: Self.resultHeight)
                                .background(position == index ? accent.opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
                                .id(row.id)
                        }
                    }.padding(.horizontal, 14).padding(.vertical, 4)
                }
            }.onChange(of: index) { _, _ in if let selected { reader.scrollTo(selected.id) } }
                .onChange(of: displayedRows.first?.id) { _, id in
                    if processFilter == nil || index == 0, let id { reader.scrollTo(id, anchor: .top) }
                }
        }
    }

    @ViewBuilder private func resultButton(_ row: Row, position: Int) -> some View {
        let button = Button {
            index = position
            row.action()
        } label: {
            HStack(spacing: 12) {
                resultIcon(row, selected: position == index).frame(width: 33, height: 33)
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.title).font(.system(size: 15, weight: .medium)).lineLimit(1)
                    Text(row.subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer()
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
        if let hit = row.hit {
            button.overlay {
                FileDragSurface(url: hit.url) {
                    index = position
                    row.action()
                }
                .accessibilityHidden(true)
            }
        } else {
            button
        }
    }

    private func receiveFiles(_ urls: [URL]) {
        var seen = Set<String>()
        let received: [Hit] = urls.compactMap { url in
            var directory: ObjCBool = false
            guard url.isFileURL, seen.insert(url.path).inserted,
                  FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) else { return nil }
            return Hit(url: url, folder: directory.boolValue && url.pathExtension.lowercased() != "app")
        }
        guard !received.isEmpty else {
            status = "Couldn’t open the dropped files"
            return
        }
        resetSearch()
        droppedHits = received
    }

    @ViewBuilder private func resultIcon(_ row: Row, selected: Bool) -> some View {
        if let flag = row.flag {
            Text(flag).font(.system(size: 26)).accessibilityHidden(true)
        } else if let artworkURL = row.artworkURL {
            AsyncImage(url: artworkURL) { phase in
                if let artwork = phase.image {
                    artwork.resizable().scaledToFit()
                } else {
                    fallbackResultIcon(row, selected: selected)
                }
            }
            .accessibilityHidden(true)
        } else {
            fallbackResultIcon(row, selected: selected)
        }
    }

    @ViewBuilder private func fallbackResultIcon(_ row: Row, selected: Bool) -> some View {
        let nativeIcon = row.applicationIcon ?? row.hit.map { hit in
            hit.app ? NSWorkspace.shared.icon(forFile: hit.id)
                : NSWorkspace.shared.icon(for: hit.folder ? .folder : UTType(filenameExtension: hit.url.pathExtension) ?? .data)
        }
        if let nativeIcon {
            Image(nsImage: nativeIcon).resizable().scaledToFit().frame(width: 29, height: 29)
                .accessibilityHidden(true)
        } else {
            Image(systemName: row.icon).font(.system(size: 19))
                .foregroundStyle(selected ? accent : .secondary)
                .accessibilityHidden(true)
        }
    }

    private var emptyMessage: String {
        switch mode {
        case .search:
            if conversion != nil {
                return ratesUnavailable ? "Exchange rates unavailable. Retrying…" : "Getting exchange rates…"
            }
            if case let .error(message)? = calculation { return message }
            if calculation == .incomplete { return "Enter a complete expression" }
            if processFilter != nil {
                if processListFailed { return "Couldn’t read the process list" }
                return processListLoaded ? "No matching processes" : "Loading processes…"
            }
            if searching { return "Searching…" }
            if term.isEmpty && directory == nil { return "Type a search term" }
            if directory != nil { return "No matching items in this folder" }
            if scope == .content { return "No content matches in the Spotlight index" }
            return "No matches. Try another term or browse a folder."
        case .saved: return "Bookmark a search result to see it here"
        case .clipboard: return captureClipboard ? "Copied text will appear here" : "Enable clipboard capture to start a local session history"
        case .snippets: return "Save frequently used text as a snippet"
        case .workflows: return "Create a workflow to run a series of actions"
        case .spotify: return "Type a song, artist, album, or playlist"
        }
    }

    @ViewBuilder private func actionList(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if let process = row.process {
                Button("Quit") { actions = false; confirmStop(process, force: false) }.disabled(!process.canStop)
                Button("Force Quit") { actions = false; confirmStop(process, force: true) }.disabled(!process.canStop)
                Button("Copy PID") { actions = false; copy(String(process.pid)) }
                Button("Copy Executable Path") { actions = false; copy(process.path) }
            } else if showsSpeedTest {
                if let result = speed.result {
                    Button("Copy Results") { actions = false; copy(result.summary) }
                    if let url = result.resultURL {
                        Button("Copy Result Link") { actions = false; copy(url.absoluteString) }
                    }
                } else if speed.progress != nil {
                    Button("Cancel Test") { actions = false; speed.cancel() }
                } else {
                    Button("Run Speed Test") { startSpeedTest(.apple) }
                }
            } else if mode == .spotify || row.id == "spotify-search" {
                Button(row.id == "spotify-search" ? "Search Spotify" : "Open in Spotify") {
                    actions = false
                    row.action()
                }
            } else if row.id == "calculator" {
                Button("Copy Result") { actions = false; row.action() }
            } else if row.id == "chrome-web-search" {
                Button("Search Google in Chrome") { actions = false; row.action() }
            } else if let hit = row.hit {
                Button("Open") { actions = false; open(hit.url) }
                if hit.folder { Button("Browse folder") { actions = false; browse(hit.url) } }
                Button("Reveal in Finder") { actions = false; reveal(hit) }
                Button("Quick Look") { actions = false; launcher.preview(hit.url) }
                Button("Copy path") { actions = false; copy(hit.url.path) }
                Button("Copy to folder…") { actions = false; transfer(hit, move: false) }
                Button("Move to folder…") { actions = false; transfer(hit, move: true) }
                Button(saved.contains(hit.id) ? "Remove bookmark" : "Bookmark") {
                    let values = saved.contains(hit.id) ? saved.filter { $0 != hit.id } : saved + [hit.id]
                    if let data = try? JSONEncoder().encode(values) { savedData = data }
                    actions = false
                    index = min(index, max(0, rows.count - 1))
                }
            } else if let snippet = snippets.first(where: { $0.id.uuidString == row.id }), mode == .snippets {
                Button("Copy snippet") { actions = false; row.action() }
                Button("Edit snippet") { actions = false; editingSnippet = snippet }
                Button("Delete snippet") {
                    actions = false
                    if let data = try? JSONEncoder().encode(snippets.filter { $0.id != snippet.id }) { snippetData = data }
                    index = 0
                }
            } else if let workflow = workflows.first(where: { $0.id.uuidString == row.id }), mode == .workflows {
                Button("Run workflow") { actions = false; row.action() }
                Button("Edit workflow") { actions = false; editingWorkflow = workflow }
                Button("Delete workflow") {
                    actions = false
                    if let data = try? JSONEncoder().encode(workflows.filter { $0.id != workflow.id }) { workflowData = data }
                    index = 0
                }
            } else {
                Button("Copy") { actions = false; row.action() }
                Button("Save as snippet") { actions = false; editingSnippet = Snippet(name: "", text: row.title) }
            }
        }.buttonStyle(.plain).padding(15)
    }

    private func refreshProcesses() async {
        guard launcher.panelVisible, processFilter != nil else { return }
        processListLoaded = false
        processListFailed = false
        while !Task.isCancelled {
            do {
                let latest = try await RunningProcess.snapshot()
                guard !Task.isCancelled else { return }
                let selectedID = selected?.id
                processes = latest
                processListLoaded = true
                processListFailed = false
                index = selectedID.flatMap { id in processResults.firstIndex { $0.id == id } } ?? 0
            } catch {
                guard !Task.isCancelled else { return }
                processListFailed = true
            }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
        }
    }

    private func confirmStop(_ process: RunningProcess, force: Bool) {
        guard process.canStop else {
            status = "This process can’t be stopped from Waypoint"
            return
        }
        let alert = NSAlert()
        let verb = force ? "Force quit" : "Quit"
        alert.messageText = "\(verb) \(process.name)?"
        alert.informativeText = "PID \(process.pid). Unsaved work may be lost."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: verb).keyEquivalent = ""
        alert.beginSheetModal(for: launcher.panel) { response in
            guard response == .alertSecondButtonReturn else { return }
            Task { status = await process.stop(force: force) }
        }
    }

    private func refresh() async {
        guard mode == .search, !isSpotifyCommand, !showsToday, utility == nil, conversion == nil, calculation == nil, processFilter == nil, !showsSpeedTest, !showsClock, clockInputs.isEmpty, directory != nil || !term.isEmpty else { searching = false; return }
        let text = term
        let currentScope = directory == nil ? scope : .all
        let currentDirectory = directory
        if hitsTerm != text {
            hits = []
            hitsTerm = text
        }
        let usesAppRanking = currentDirectory == nil && (currentScope == .all || currentScope == .apps)
        let preferred = PreferredApps.matches(text, scope: currentScope, directory: currentDirectory)
        let historyBoosts = usesAppRanking ? launchHistory.boosts(for: text) : [:]
        let appBoosts = PreferredApps.boosts(historyBoosts, for: preferred)
        if !preferred.isEmpty {
            hits = Search.merge(hits, preferred, text: text, appBoosts: appBoosts)
        }
        searching = true
        await withTaskGroup(of: [Hit].self) { group in
            if currentScope != .content {
                group.addTask { await Search.local(text, scope: currentScope, directory: currentDirectory, appBoosts: appBoosts) }
            }
            if currentDirectory == nil {
                group.addTask {
                    do { try await Task.sleep(for: .milliseconds(95)) } catch { return [] }
                    return await Search.spotlight(text, scope: currentScope, appBoosts: appBoosts)
                }
            }
            for await found in group {
                guard !Task.isCancelled, text == term else { return }
                let selectedID = index > 0 ? selected?.id : nil
                hits = Search.merge(hits, found + preferred, text: text, appBoosts: appBoosts)
                index = selectedID.flatMap { id in hits.firstIndex { $0.id == id } } ?? 0
            }
        }
        if !Task.isCancelled { searching = false }
    }

    private func browse(_ url: URL) {
        switchMode(.search)
        droppedHits = []
        directory = url.standardizedFileURL
        query = ""
        hits = []
        index = 0
        searchFocused = true
    }

    private func resetSearch() {
        switchMode(.search)
        droppedHits = []
        directory = nil
        scope = .all
        query = ""
        hits = []
        index = 0
        actions = false
        status = ""
        searchFocused = true
    }

    private func switchMode(_ value: Mode) {
        guard value != mode else { return }
        mode = value
        droppedHits = []
        query = ""
        directory = nil
        hits = []
        index = 0
        status = ""
        actions = false
        searchFocused = true
    }

    private func open(_ url: URL) {
        guard NSWorkspace.shared.open(url) else {
            status = "Couldn’t open this item"
            return
        }
        if url.isFileURL, url.pathExtension.lowercased() == "app" {
            var history = launchHistory
            let searchQuery = mode == .search && directory == nil && (scope == .all || scope == .apps) ? term : nil
            history.record(url, query: searchQuery)
            if let data = try? JSONEncoder().encode(history) {
                launchHistoryData = data
                rankingVersion += 1
                index = 0
            }
        }
        finishOpen()
    }

    private func finishOpen() {
        query = ""
        hits = []
        droppedHits = []
        index = 0
        actions = false
        status = ""
        launcher.hide()
    }

    private func reveal(_ hit: Hit) {
        resetSearch()
        launcher.hide()
        NSWorkspace.shared.activateFileViewerSelecting([hit.url])
    }

    private func transfer(_ hit: Hit, move: Bool) {
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        picker.prompt = move ? "Move" : "Copy"
        picker.beginSheetModal(for: launcher.panel) { response in
            guard response == .OK, let folder = picker.url else { return }
            let target = folder.appendingPathComponent(hit.name, isDirectory: hit.folder)
            Task(priority: .userInitiated) {
                let message = await Task.detached {
                    let manager = FileManager.default
                    do {
                        if move { try manager.moveItem(at: hit.url, to: target) }
                        else { try manager.copyItem(at: hit.url, to: target) }
                        return move ? "Moved to \(folder.lastPathComponent)" : "Copied to \(folder.lastPathComponent)"
                    } catch {
                        return error.localizedDescription
                    }
                }.value
                status = message
                if move && !FileManager.default.fileExists(atPath: hit.url.path) {
                    hits.removeAll { $0.id == hit.id }
                    let paths = saved.map { $0 == hit.id ? target.path : $0 }
                    var seen = Set<String>()
                    if let data = try? JSONEncoder().encode(paths.filter { seen.insert($0).inserted }) {
                        savedData = data
                    }
                    index = min(index, max(0, rows.count - 1))
                }
            }
        }
    }

    private func copy(_ text: String) {
        launcher.copy(text)
        status = "Copied to clipboard"
    }

    private func run(_ workflow: Workflow) {
        let targets = workflow.steps.map { $0.kind == .open ? LocalLibrary.openTarget($0.value) : nil }
        guard zip(workflow.steps, targets).allSatisfy({ $0.kind == .copy || $1 != nil }) else {
            status = "A workflow target is unavailable"
            return
        }
        var failed = false
        for (step, url) in zip(workflow.steps, targets) {
            if let url {
                if !NSWorkspace.shared.open(url) { failed = true }
            } else { launcher.copy(step.value) }
        }
        status = failed ? "A workflow step couldn’t open its target" : "Workflow completed"
    }

    private func handleTextEditing(_ event: NSEvent, in window: NSWindow) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard modifiers == .command, let editor = window.firstResponder as? NSText, editor.isEditable else {
            return false
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "a": editor.selectAll(nil)
        case "v": editor.paste(nil)
        default: return false
        }
        return true
    }

    private func handle(_ event: NSEvent) -> Bool {
        let command = event.modifierFlags.contains(.command)
        let plainCommand = event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command
        let spotifyTrackShortcut = monitorsSpotify && plainCommand && !startingSpotifyTrack
        switch event.keyCode {
        case 53:
            if actions { actions = false }
            else if mode == .spotify { switchMode(.search) }
            else if isSpotifyCommand || showsToday { resetSearch() }
            else if showsSpeedTest && speed.progress != nil { speed.cancel() }
            else if directory != nil || processFilter != nil || showsSpeedTest || utility != nil || !droppedHits.isEmpty { resetSearch() }
            else { launcher.hide() }
        case 123 where spotifyTrackShortcut, 124 where spotifyTrackShortcut:
            let playbackCommand: SpotifyDesktop.Command = event.keyCode == 123 ? .previous : .next
            Task { await spotifyPlayback.perform(playbackCommand) }
        case 123 where command && utility == .calendar, 124 where command && utility == .calendar:
            let offset = event.keyCode == 123 ? -1 : 1
            if let date = Calendar.autoupdatingCurrent.date(byAdding: .month, value: offset, to: calendarDate) { calendarDate = date }
        case 125, 126:
            guard !compact, utility == nil, !showsSpeedTest || speedDetails, !rows.isEmpty else { return false }
            let direction = event.keyCode == 125 ? 1 : -1
            index = min(max(0, index + direction), rows.count - 1)
        case 36, 76:
            if isSpotifyCommand {
                switchMode(.spotify)
                return true
            }
            if utility == .camera {
                if miniCamera.state == .live || miniCamera.state == .starting { miniCamera.stop() }
                else { miniCamera.start() }
                return true
            }
            if utility == .calendar {
                copy(calendarDate.formatted(date: .complete, time: .omitted))
                return true
            }
            if showsSpeedTest && !speedDetails {
                if let result = speed.result { copy(result.summary) }
                else if speed.progress == nil { startSpeedTest(.apple) }
                return true
            }
            guard !compact, let selected else { return false }
            if command, let hit = selected.hit { reveal(hit) }
            else if event.modifierFlags.contains(.option), let process = selected.process { confirmStop(process, force: true) }
            else if event.modifierFlags.contains(.option), let hit = selected.hit, hit.folder { browse(hit.url) }
            else { selected.action() }
        default:
            guard command else { return false }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "p" where plainCommand:
                if !startingSpotifyTrack && !event.isARepeat {
                    Task { await spotifyPlayback.perform(.togglePlayback) }
                }
            case "k" where !compact && utility == nil && (!showsSpeedTest || speedDetails) && selected != nil: actions.toggle()
            case "l" where showsSpeedTest && speed.result != nil: toggleSpeedDetails()
            case "r" where showsSpeedTest: startSpeedTest(speed.result?.provider ?? .apple)
            case "y": if let hit = selected?.hit { launcher.preview(hit.url) } else { return false }
            case "1":
                if isSpotifyCommand { resetSearch() }
                else { switchMode(.search) }
            case "2": switchMode(.saved)
            case "3": switchMode(.clipboard)
            case "4": switchMode(.snippets)
            case "5": switchMode(.workflows)
            case "6": switchMode(.spotify)
            default: return false
            }
        }
        return true
    }
}

struct SnippetEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var snippet: Snippet
    let save: (Snippet) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit snippet").font(.title2.bold())
            TextField("Name", text: $snippet.name)
            TextEditor(text: $snippet.text).font(.system(.body, design: .monospaced)).frame(height: 100)
                .accessibilityLabel("Snippet text")
            Text("Use {date} or {clipboard} to insert a value when you copy.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save(snippet); dismiss() }.keyboardShortcut(.defaultAction)
                    .disabled(snippet.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || snippet.text.isEmpty)
            }
        }.padding(24).frame(width: 450)
    }
}
