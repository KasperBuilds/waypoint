import CryptoKit
import Foundation

struct SpotifyItem: Decodable, Identifiable {
    struct Artist: Decodable { let name: String }
    struct Links: Decodable { let spotify: URL }
    struct Artwork: Decodable {
        let url: String?
        let width: Int?

        var imageURL: URL? {
            guard let url, let imageURL = URL(string: url), imageURL.scheme == "https", imageURL.host != nil else { return nil }
            return imageURL
        }
    }
    struct Album: Decodable { let images: [Artwork]? }

    let id: String
    let name: String
    let type: String
    let artists: [Artist]?
    let duration_ms: Int?
    let external_urls: Links
    let album: Album?
    let images: [Artwork]?

    var subtitle: String {
        let names = artists?.map(\.name).joined(separator: ", ") ?? ""
        return names.isEmpty ? type.capitalized : "\(names) · \(type.capitalized)"
    }

    var url: URL { external_urls.spotify }

    var artworkURL: URL? {
        let candidates = (album?.images ?? images ?? []).compactMap { artwork in
            artwork.imageURL.map { (url: $0, width: artwork.width) }
        }
        return (candidates.last { ($0.width ?? 0) >= 64 } ?? candidates.first)?.url
    }
}

struct SpotifyCatalog {
    static let callbackScheme = "waypoint-spotify"
    private static let callbackHost = "callback"
    static let redirectURI = "\(callbackScheme)://\(callbackHost)"

    struct Authorization {
        let clientID: String
        let state = UUID().uuidString
        let verifier = UUID().uuidString + UUID().uuidString

        var url: URL {
            let hash = SHA256.hash(data: Data(verifier.utf8))
            let challenge = Data(hash).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
            var components = URLComponents(string: "https://accounts.spotify.com/authorize")!
            components.queryItems = [
                URLQueryItem(name: "client_id", value: clientID),
                URLQueryItem(name: "response_type", value: "code"),
                URLQueryItem(name: "redirect_uri", value: SpotifyCatalog.redirectURI),
                URLQueryItem(name: "scope", value: "user-read-playback-state user-modify-playback-state"),
                URLQueryItem(name: "state", value: state),
                URLQueryItem(name: "code_challenge_method", value: "S256"),
                URLQueryItem(name: "code_challenge", value: challenge)
            ]
            return components.url!
        }

        func code(from callback: URL) throws -> String {
            guard let components = URLComponents(url: callback, resolvingAgainstBaseURL: false),
                  components.scheme?.lowercased() == SpotifyCatalog.callbackScheme,
                  components.host?.lowercased() == SpotifyCatalog.callbackHost,
                  components.user == nil, components.password == nil, components.port == nil,
                  components.fragment == nil, ["", "/"].contains(components.percentEncodedPath) else {
                throw SpotifyError.invalidCallback
            }
            let items = components.queryItems ?? []
            let states = items.filter { $0.name == "state" }
            guard states.count == 1, states.first?.value == state else {
                throw SpotifyError.callbackStateMismatch
            }
            if let error = items.first(where: { $0.name == "error" }) {
                switch error.value {
                case "access_denied": throw SpotifyError.accessDeclined
                case "invalid_client": throw SpotifyError.signInRejected
                default: throw SpotifyError.authorizationFailed
                }
            }
            let codes = items.filter { $0.name == "code" }
            guard codes.count == 1, let code = codes.first?.value, !code.isEmpty else {
                throw SpotifyError.missingAuthorizationCode
            }
            return code
        }
    }

    struct Token: Decodable {
        let access_token: String
        let refresh_token: String?
        let expires_in: TimeInterval
    }

    private struct SearchResponse: Decodable {
        struct Page: Decodable { let items: [SpotifyItem?] }
        let tracks: Page?
        let albums: Page?
        let artists: Page?
        let playlists: Page?

        var items: [SpotifyItem] {
            [tracks, albums, artists, playlists].compactMap { $0 }
                .flatMap { $0.items.compactMap { $0 } }
                .filter { !$0.name.isEmpty && $0.url.scheme == "https" && $0.url.host == "open.spotify.com" }
        }
    }

    let session: URLSession

    init(session: URLSession = .shared) { self.session = session }

    static func webSearchURL(_ query: String) -> URL? {
        var components = URLComponents(string: "https://open.spotify.com")!
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#%"))
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        components.percentEncodedPath = "/search/" + encoded
        return components.url
    }

    func exchange(_ code: String, authorization: Authorization) async throws -> Token {
        try await token(fields: [
            "client_id": authorization.clientID, "grant_type": "authorization_code", "code": code,
            "redirect_uri": Self.redirectURI, "code_verifier": authorization.verifier
        ])
    }

    func renew(_ refreshToken: String, clientID: String) async throws -> Token {
        try await token(fields: ["client_id": clientID, "grant_type": "refresh_token", "refresh_token": refreshToken])
    }

    func search(_ query: String, accessToken: String) async throws -> [SpotifyItem] {
        var components = URLComponents(string: "https://api.spotify.com/v1/search")!
        components.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "type", value: "track,album,artist,playlist"),
            URLQueryItem(name: "limit", value: "5")
        ]
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let data = try await requestData(request)
        return try JSONDecoder().decode(SearchResponse.self, from: data).items
    }

    func playOnMac(id: String, named macName: String, accessToken: String) async throws -> Bool {
        var devicesRequest = URLRequest(url: URL(string: "https://api.spotify.com/v1/me/player/devices")!, timeoutInterval: 3)
        devicesRequest.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let data = try await requestData(devicesRequest)
        let devices = try JSONDecoder().decode(Devices.self, from: data).devices
        let matchingIDs = devices.filter {
            $0.type.lowercased() == "computer" && !$0.is_restricted && $0.name.caseInsensitiveCompare(macName) == .orderedSame
        }.compactMap(\.id)
        guard matchingIDs.count == 1, let deviceID = matchingIDs.first else { return false }

        var url = URLComponents(string: "https://api.spotify.com/v1/me/player/play")!
        url.queryItems = [URLQueryItem(name: "device_id", value: deviceID)]
        var request = URLRequest(url: url.url!, timeoutInterval: 3)
        request.httpMethod = "PUT"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["uris": ["spotify:track:\(id)"]])
        _ = try await requestData(request)
        return true
    }

    private struct Devices: Decodable {
        struct Device: Decodable {
            let id: String?
            let name: String
            let type: String
            let is_restricted: Bool
        }

        let devices: [Device]
    }

    private func token(fields: [String: String]) async throws -> Token {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var components = URLComponents()
        components.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        return try JSONDecoder().decode(Token.self, from: await requestData(request))
    }

    private func requestData(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SpotifyError.unavailable }
        switch http.statusCode {
        case 200...299: return data
        case 400 where request.httpMethod == "POST":
            let failure = try? JSONDecoder().decode(TokenErrorResponse.self, from: data)
            switch failure?.error {
            case "invalid_client": throw SpotifyError.signInRejected
            case "invalid_grant": throw SpotifyError.authorizationExpired
            default: throw SpotifyError.tokenRejected
            }
        case 401: throw SpotifyError.signInRejected
        case 403: throw SpotifyError.accountLimited
        case 429: throw SpotifyError.rateLimited
        default: throw SpotifyError.unavailable
        }
    }

    private struct TokenErrorResponse: Decodable { let error: String }
}

enum SpotifyError: LocalizedError {
    case signInRejected, accountLimited, rateLimited, unavailable
    case invalidCallback, callbackStateMismatch, accessDeclined, authorizationFailed
    case missingAuthorizationCode, authorizationExpired, tokenRejected

    var errorDescription: String? {
        switch self {
        case .signInRejected: "Spotify couldn’t authorize this session. Check the Client ID and redirect URI, then reconnect."
        case .accountLimited: "Spotify denied API access. The developer app owner needs Premium, and other accounts must be added under User Management."
        case .rateLimited: "Spotify is rate limiting searches. Try again shortly."
        case .unavailable: "Spotify is unavailable right now."
        case .invalidCallback: "Your browser returned an unexpected Spotify sign-in link. Try signing in again."
        case .callbackStateMismatch: "The browser response didn’t match this sign-in attempt. Close any old Spotify sign-in windows and try again."
        case .accessDeclined: "Spotify access wasn’t granted. Click Agree on Spotify’s authorization page to connect."
        case .authorizationFailed: "Spotify rejected the sign-in request in your browser. Try signing in again with the Spotify account that owns the developer app."
        case .missingAuthorizationCode: "Your browser returned without a Spotify authorization code. Try signing in again."
        case .authorizationExpired: "Spotify rejected the authorization code or it expired. Sign in again."
        case .tokenRejected: "Spotify rejected the request to finish signing in. Try signing in again."
        }
    }
}
