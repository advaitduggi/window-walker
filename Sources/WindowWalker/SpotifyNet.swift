import Foundation

/// The ONLY door to the internet. `URLSession` is used nowhere else in the app (Scripts/netcheck.sh fails the build if it is), and this
/// door opens for exactly two things, both for the album cover of the track Spotify says is playing:
///   1. `https://open.spotify.com/oembed?url=spotify:track|episode:<22 chars>`  (JSON, at most 64 KB)
///   2. the `thumbnail_url` that answer names, but only on Spotify's own image hosts (`*.spotifycdn.com`, `*.scdn.co`)  (image, at most 1 MB)
/// Everything is https on port 443, with no credentials in the URL, no cookies, no cache, no proxy auth, no redirect that leaves the allow-list,
/// and the body is read as a stream and cut off at the size cap. Anything else is refused before a socket is opened.
enum SpotifyNet {
    enum Role { case oembed, image }

    static let maxJSONBytes = 64 * 1024
    static let maxImageBytes = 1_048_576

    /// The track / episode id Spotify's notification carries, and nothing looser.
    static func validTrackID(_ id: String) -> Bool {
        id.range(of: #"^spotify:(track|episode):[A-Za-z0-9]{22}$"#, options: .regularExpression) != nil
    }

    static func oembedURL(trackID: String) -> URL? {
        guard validTrackID(trackID), var c = URLComponents(string: "https://open.spotify.com/oembed") else { return nil }
        c.queryItems = [URLQueryItem(name: "url", value: trackID)]
        return c.url.flatMap { allowed($0, .oembed) ? $0 : nil }
    }

    /// The allow-list. Every request and every redirect passes through here.
    static func allowed(_ url: URL, _ role: Role) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              url.fragment == nil, let host = url.host?.lowercased() else { return false }
        switch role {
        case .oembed: return host == "open.spotify.com" && url.path == "/oembed"
        case .image:  return host.hasSuffix(".spotifycdn.com") || host.hasSuffix(".scdn.co")
        }
    }

    private final class Guard: NSObject, URLSessionTaskDelegate {
        let role: Role
        init(_ role: Role) { self.role = role }
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest req: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(req.url.map { allowed($0, role) } == true ? req : nil)   // a redirect off the allow-list is simply not followed
        }
    }

    /// Fetches `url` (which must pass the allow-list for `role`) and returns the body, or nil. Never throws, never caches, never stores cookies.
    static func fetch(_ url: URL, _ role: Role) async -> Data? {
        guard allowed(url, role) else { return nil }
        let cap = role == .oembed ? maxJSONBytes : maxImageBytes
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieStorage = nil; cfg.httpShouldSetCookies = false; cfg.httpCookieAcceptPolicy = .never
        cfg.urlCache = nil; cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.urlCredentialStorage = nil
        cfg.waitsForConnectivity = false; cfg.timeoutIntervalForRequest = 8; cfg.timeoutIntervalForResource = 15
        cfg.tlsMinimumSupportedProtocolVersion = .TLSv12
        cfg.httpMaximumConnectionsPerHost = 1
        cfg.httpAdditionalHeaders = ["Accept": role == .oembed ? "application/json" : "image/*"]
        let session = URLSession(configuration: cfg, delegate: Guard(role), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var req = URLRequest(url: url)
        req.httpShouldHandleCookies = false
        guard let (bytes, response) = try? await session.bytes(for: req),
              let http = response as? HTTPURLResponse, http.statusCode == 200, let final = http.url, allowed(final, role),
              http.expectedContentLength <= Int64(cap) else { return nil }
        let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        guard role == .oembed ? type.hasPrefix("application/json") : type.hasPrefix("image/") else { return nil }
        var data = Data()
        do {
            for try await b in bytes {
                data.append(b)
                if data.count > cap { return nil }   // over the cap: abandon the download (the session is invalidated on return)
            }
        } catch { return nil }
        return data
    }
}
