import Foundation
// Does the unwrapped `URL(string: "https://open.spotify.com/oembed?url=" + trackID)!` in AlbumCover.swift:35 ever trap?
for id in ["spotify:track:abc", "spotify:track:a b", "spotify:track:\n", "spotify:track:\u{0}", "spotify:track:%", "spotify:track:%zz", "spotify:track:[", "spotify:track:é", "spotify:track:\u{FFFF}", "spotify:track:a&thumbnail_url=x#frag"] {
    let u = URL(string: "https://open.spotify.com/oembed?url=" + id)
    print(String(reflecting: id), "->", u?.absoluteString ?? "NIL (force-unwrap would crash)")
}
