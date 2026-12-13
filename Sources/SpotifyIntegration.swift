import AuthenticationServices
import OSLog
import SwiftUI

@MainActor
final class SpotifyIntegration: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    private static let logger = Logger(subsystem: "com.kasperhong.waypoint", category: "SpotifySignIn")
    @Published private(set) var connected = false
    @Published private(set) var connecting = false
    @Published private(set) var signInMessage: String?
    @Published private(set) var results: [SpotifyItem] = []
    @Published private(set) var resultsQuery = ""
    @Published private(set) var searchMessage: String?

    private struct Session {
        let id = UUID()
        let clientID: String
        let token: SpotifyCatalog.Token
        let refreshToken: String?
        let expiresAt: Date
    }

    private let catalog = SpotifyCatalog()
    private var credentials: Session?
    private var renewal: Task<String, Error>?
    private var authenticationSession: ASWebAuthenticationSession?
    private var signInAttempt: UUID?
    private weak var anchor: NSWindow?

    static let applicationIcon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.spotify.client")
        .map { NSWorkspace.shared.icon(forFile: $0.path) }

    func connect(clientID: String, window: NSWindow) {
        guard !connecting, !clientID.isEmpty else { return }
        let authorization = SpotifyCatalog.Authorization(clientID: clientID)
        let attempt = UUID()
        signInAttempt = attempt
        connecting = true
        signInMessage = nil
        anchor = window
        let completion: ASWebAuthenticationSession.CompletionHandler = { [weak self] url, error in
            Task { @MainActor in
                guard let self, self.signInAttempt == attempt else { return }
                defer {
                    if self.signInAttempt == attempt {
                        self.signInAttempt = nil
                        self.connecting = false
                        self.authenticationSession = nil
                    }
                }
                do {
                    if let error { throw error }
                    guard let url else { throw SpotifyError.invalidCallback }
                    let code = try authorization.code(from: url)
                    let token = try await self.catalog.exchange(code, authorization: authorization)
                    guard self.signInAttempt == attempt else { return }
                    self.credentials = Session(clientID: clientID, token: token, refreshToken: token.refresh_token,
                                               expiresAt: Date.now.addingTimeInterval(token.expires_in))
                    self.connected = true
                } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
                    return
                } catch let error as SpotifyError {
                    if self.signInAttempt == attempt {
                        self.signInMessage = error.localizedDescription
                        Self.logger.notice("Spotify sign-in failed: \(String(describing: error), privacy: .public)")
                    }
                } catch {
                    if self.signInAttempt == attempt { self.signInMessage = error.localizedDescription }
                }
            }
        }
        let session: ASWebAuthenticationSession
        if #available(macOS 14.4, *) {
            session = ASWebAuthenticationSession(url: authorization.url, callback: .customScheme(SpotifyCatalog.callbackScheme),
                                                 completionHandler: completion)
        } else {
            session = ASWebAuthenticationSession(url: authorization.url, callbackURLScheme: SpotifyCatalog.callbackScheme,
                                                 completionHandler: completion)
        }
        session.presentationContextProvider = self
        authenticationSession = session
        if !session.start() {
            cancelSignIn()
            signInMessage = "Couldn’t open Spotify sign-in."
        }
    }

    func cancelSignIn() {
        signInAttempt = nil
        authenticationSession?.cancel()
        authenticationSession = nil
        connecting = false
    }

    func disconnect() {
        cancelSignIn()
        credentials = nil
        renewal?.cancel()
        renewal = nil
        connected = false
        results = []
        resultsQuery = ""
        searchMessage = nil
        signInMessage = nil
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        anchor ?? NSApp.keyWindow ?? ASPresentationAnchor()
    }

    func search(_ query: String) async {
        results = []
        resultsQuery = query
        searchMessage = nil
        guard !query.isEmpty, connected else { return }
        do {
            try await Task.sleep(for: .milliseconds(260))
            let token = try await accessToken()
            try Task.checkCancellation()
            let matches = try await catalog.search(query, accessToken: token)
            guard !Task.isCancelled, connected, resultsQuery == query else { return }
            results = matches
            if matches.isEmpty { searchMessage = "No Spotify results" }
        } catch {
            guard !Task.isCancelled, connected, resultsQuery == query else { return }
            searchMessage = error.localizedDescription
        }
    }

    func playOnMac(id: String) async -> Bool {
        guard let macName = Host.current().localizedName else { return false }
        do {
            let token = try await accessToken()
            return try await catalog.playOnMac(id: id, named: macName, accessToken: token)
        } catch {
            return false
        }
    }

    private func accessToken() async throws -> String {
        guard let credentials else { throw SpotifyError.signInRejected }
        if credentials.expiresAt.timeIntervalSinceNow > 30 { return credentials.token.access_token }
        guard let refresh = credentials.refreshToken else { throw SpotifyError.signInRejected }
        if let renewal { return try await renewal.value }
        let task = Task {
            defer {
                if self.credentials?.id == credentials.id { self.renewal = nil }
            }
            let token = try await self.catalog.renew(refresh, clientID: credentials.clientID)
            try Task.checkCancellation()
            guard self.credentials?.id == credentials.id else { throw CancellationError() }
            self.renewal = nil
            self.credentials = Session(clientID: credentials.clientID, token: token,
                                       refreshToken: token.refresh_token ?? refresh,
                                       expiresAt: Date.now.addingTimeInterval(token.expires_in))
            return token.access_token
        }
        renewal = task
        return try await task.value
    }
}

struct SpotifySettings: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("spotifyClientID") private var clientID = ""
    @ObservedObject var spotify: SpotifyIntegration
    let window: NSWindow

    private var identifier: String { clientID.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect Spotify").font(.title2.bold())
            if spotify.connected {
                Text("Spotify results are available inside Waypoint.")
                Button("Disconnect") { spotify.disconnect() }
            } else {
                Text("Create a Spotify developer app and add this redirect URI.")
                Text(SpotifyCatalog.redirectURI).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                Link("Open Spotify Developer Dashboard", destination: URL(string: "https://developer.spotify.com/dashboard")!)
                TextField("Spotify Client ID", text: $clientID).textFieldStyle(.roundedBorder)
                    .disabled(spotify.connecting)
                if let message = spotify.signInMessage { Text(message).foregroundStyle(.secondary) }
                if spotify.connecting {
                    Button("Cancel Sign-In") { spotify.cancelSignIn() }
                } else {
                    Button("Sign In to Spotify") {
                        spotify.connect(clientID: identifier, window: window.attachedSheet ?? window)
                    }.disabled(identifier.isEmpty)
                }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 460)
    }
}
