// Tests SpotifyNet's allow-list (compiled with the app's real SpotifyNet.swift). Refusals must happen with no socket opened.
import Foundation
var fails = 0
func check(_ name: String, _ ok: Bool) { print(ok ? "ok   " : "FAIL ", name); if !ok { fails += 1 } }
let good = "spotify:track:4cOdK2wGLETKBW3PvgPWqT"
check("valid id", SpotifyNet.validTrackID(good))
for bad in ["spotify:track:short", "spotify:track:4cOdK2wGLETKBW3PvgPWqT&x=1", "spotify:track:4cOdK2wGLETKBW3PvgPWq#f", "spotify:track:4cOdK2wGLETKBW3PvgPW q", "spotify:playlist:4cOdK2wGLETKBW3PvgPWqT", "spotify:track:4cOdK2wGLETKBW3PvgPWqT\n", "http://evil/", ""] {
    check("rejects id \(bad.debugDescription)", !SpotifyNet.validTrackID(bad) && SpotifyNet.oembedURL(trackID: bad) == nil)
}
check("oembed url", SpotifyNet.oembedURL(trackID: good)?.absoluteString.hasPrefix("https://open.spotify.com/oembed?url=") == true)
func a(_ s: String, _ r: SpotifyNet.Role) -> Bool { SpotifyNet.allowed(URL(string: s)!, r) }
check("image on spotifycdn ok", a("https://image-cdn-fa.spotifycdn.com/image/abc", .image))
check("image on i.scdn.co ok", a("https://i.scdn.co/image/abc", .image))
for (s, r) in [("http://i.scdn.co/image/a", SpotifyNet.Role.image), ("https://evil.com/image", .image), ("https://scdn.co.evil.com/x", .image), ("https://evilspotifycdn.com/x", .image),
               ("https://user:pw@i.scdn.co/x", .image), ("https://i.scdn.co:8443/x", .image), ("https://open.spotify.com/other", .oembed), ("https://open.spotify.com.evil.com/oembed", .oembed),
               ("https://i.scdn.co/image/a", .oembed), ("https://open.spotify.com/oembed", .image), ("file:///etc/passwd", .image), ("https://127.0.0.1/x", .image)] {
    check("refuses \(s) as \(r)", !a(s, r))
}
// live refusal: a disallowed URL returns nil immediately
let t = Date(); var got: Data? = Data([1])
let sem = DispatchSemaphore(value: 0)
Task { got = await SpotifyNet.fetch(URL(string: "https://example.com/")!, .image); sem.signal() }
sem.wait()
check("fetch(example.com) refused without a request (\(Int(Date().timeIntervalSince(t) * 1000)) ms)", got == nil && Date().timeIntervalSince(t) < 0.5)
// live positive: the one allowed path works (one request to open.spotify.com + its CDN)
if CommandLine.arguments.contains("--live") {
    Task { if let u = SpotifyNet.oembedURL(trackID: good), let d = await SpotifyNet.fetch(u, .oembed), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let s = j["thumbnail_url"] as? String, let iu = URL(string: s) {
        let img = await SpotifyNet.fetch(iu, .image); check("live oembed + cover image (\(img?.count ?? 0) bytes from \(iu.host ?? "?"))", (img?.count ?? 0) > 1000) } else { check("live oembed", false) }
        sem.signal() }
    sem.wait()
}
print(fails == 0 ? "ALL PASS" : "\(fails) FAILED"); exit(fails == 0 ? 0 : 1)
