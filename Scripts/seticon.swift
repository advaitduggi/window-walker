import AppKit
// usage: swift Scripts/seticon.swift <icon.icns> <file> ...   Gives files (a .dmg, a .zip) the pokéball as their Finder icon.
let a = CommandLine.arguments
guard a.count >= 3, let img = NSImage(contentsOfFile: a[1]) else { print("seticon: no icon"); exit(1) }
for f in a.dropFirst(2) { print(NSWorkspace.shared.setIcon(img, forFile: f, options: []) ? "icon set: \(f)" : "icon FAILED: \(f)") }
