# Spindle

A native macOS "now playing" turntable for YouTube Music (or anything else your Mac is playing),
with time-synced, word-by-word karaoke lyrics.

- **Works with any player**: reads the system Now Playing session, so YouTube Music in Chrome,
  Brave, Safari, Firefox or a desktop wrapper all work. Play/pause, next/previous and seeking go back to it.
- **Lyrics**: [LRCLIB](https://lrclib.net), the free, keyless, open synced-lyrics database.
  Uses real word timings when LRCLIB has them, otherwise estimates them per line.
  Chorus sections are detected (repeated line runs), tagged, and marked on the timeline.
- **Vinyl**: record tinted from the album art, label with curved title text, a tonearm that
  drops on play and tracks song progress. Hi-res covers come from the iTunes Search API.
- **Cheap**: SwiftUI + Core Animation, no web views. The record spins in the window server,
  and all animation stops when the window is hidden.

## Build & run

Needs only the Xcode Command Line Tools (macOS 14+).

```sh
./build.sh                       # universal (Apple Silicon + Intel) build/Spindle.app
open build/Spindle.app
build/Spindle.app/Contents/MacOS/Spindle --selftest   # lyrics-parser checks

VERSION=1.0.1 ./build.sh         # release: stamps the version, writes dist/Spindle-1.0.1.zip + .sha256
swift scripts/make-icon.swift    # regenerates AppIcon.icns
```

## Keys

Space play/pause · ⌘→ / ⌘← next/previous · ⌘R reload lyrics · click a lyric line to jump to it.
Styles tab: highlight palette, lyric size, vinyl finish, blur/glow/chorus toggles.
Settings (gear): lyric timing offset, keep window on top.

## How Now Playing is read

Since macOS 15.4, only Apple-signed processes may read the system Now Playing info through the
private MediaRemote framework. `Bridge/MRBridge.m` is a tiny dylib that the app loads into
`/usr/bin/perl` (Apple-signed). It streams JSON lines to the app and takes commands on stdin.
This is the same approach as the open-source `mediaremote-adapter`. It relies on private API,
so a future macOS update could break it.
