#!/bin/zsh
# Fails if anything but Sources/WindowWalker/SpotifyNet.swift can reach the internet, or if SpotifyNet's allow-list is not the only URL in the app.
cd "$(dirname "$0")/.."
bad=$(grep -nE 'URLSession|URLRequest|NSURLConnection|CFReadStream|CFSocket|NWConnection|NWListener|WKWebView|Data\(contentsOf|String\(contentsOf|NSXPCConnection' Sources/WindowWalker/*.swift | grep -v 'Sources/WindowWalker/SpotifyNet.swift' | grep -v 'SelfTest.swift' | grep -vE '^\S+:\s*[0-9]+:\s*//' )
urls=$(grep -noE 'https?://[A-Za-z0-9./?=_-]+' Sources/WindowWalker/*.swift | grep -v 'SpotifyNet.swift' | grep -v '^\S*:[0-9]*:https\?://\(claude.com\|github\|creativecommons\)')
[[ -n $bad || -n $urls ]] && { echo "netcheck FAILED:"; echo "$bad"; echo "$urls"; exit 1; }
echo "netcheck ok: SpotifyNet.swift is the only network code"
