/// Supported Web services whose browser session cookies can be imported.
package enum BrowserCookieService: Sendable {
    case spotify
    case youtubeMusic

    package func loginFields(payload: String) -> [String: String] {
        switch self {
        case .spotify: ["sp_dc": payload]
        case .youtubeMusic: ["cookie": payload]
        }
    }

    package var serviceDisplayName: String {
        switch self {
        case .spotify: "Spotify (open.spotify.com)"
        case .youtubeMusic: "YouTube Music (music.youtube.com)"
        }
    }

    package var primaryDomains: [String] {
        switch self {
        case .spotify: ["spotify.com"]
        case .youtubeMusic: ["youtube.com", "google.com"]
        }
    }

    package var probeCookieNames: [String] {
        switch self {
        case .spotify: ["sp_dc"]
        case .youtubeMusic: ["__Secure-3PAPISID", "SAPISID", "__Secure-1PAPISID"]
        }
    }

    package func payload(from cookies: [String: String]) -> String? {
        switch self {
        case .spotify:
            guard let spDC = cookies["sp_dc"], !spDC.isEmpty else { return nil }
            return spDC
        case .youtubeMusic:
            guard probeCookieNames.contains(where: { !(cookies[$0]?.isEmpty ?? true) }) else { return nil }
            return cookies.keys.sorted().compactMap { name in
                guard let value = cookies[name], !value.isEmpty else { return nil }
                return "\(name)=\(value)"
            }.joined(separator: "; ")
        }
    }
}
