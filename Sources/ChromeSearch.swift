import AppKit

enum ChromeSearch {
    private static var applicationURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome")
    }

    static let applicationIcon = applicationURL.map { NSWorkspace.shared.icon(forFile: $0.path) }

    static func url(for query: String, hasLocalMatches: Bool = false) -> URL? {
        let minimumWords = hasLocalMatches ? 3 : 2
        guard !query.hasPrefix("/"), !query.hasPrefix("~"),
              query.split(whereSeparator: \.isWhitespace).count >= minimumWords else { return nil }

        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.google.com"
        components.path = "/search"
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        // Google decodes queries as form data, where a literal plus must be escaped.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }

    @MainActor
    static func open(_ url: URL) async throws {
        guard let chrome = applicationURL else {
            throw ChromeSearchError.chromeUnavailable
        }
        let configuration = NSWorkspace.OpenConfiguration()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            NSWorkspace.shared.open([url], withApplicationAt: chrome, configuration: configuration) { _, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
    }
}

private enum ChromeSearchError: LocalizedError {
    case chromeUnavailable

    var errorDescription: String? { "Google Chrome is unavailable" }
}
