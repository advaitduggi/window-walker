// post_spotify.swift <Playing|Paused> [trackURI] -- posts the same distributed notification Spotify posts. NOTE: every WindowWalker
// instance on the Mac (including the real one) receives it. Always follow a "Playing" with a "Paused".
import Foundation
let state = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Paused"
let track = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "spotify:track:4cOdK2wGLETKBW3PvgPWqT"
DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.spotify.client.PlaybackStateChanged"), object: "com.spotify.client",
    userInfo: ["Player State": state, "Track ID": track], deliverImmediately: true)
RunLoop.current.run(until: Date().addingTimeInterval(0.5))
