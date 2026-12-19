# Spindle

A native macOS "now playing" turntable for YouTube Music (or anything else your Mac is playing),
with time-synced, word-by-word karaoke lyrics.

- **Works with any player**: reads the system Now Playing session, so YouTube Music in Chrome,
  Brave, Safari, Firefox or a desktop wrapper all work. Play/pause, next/previous and seeking go back to it.
- **Lyrics**: [LRCLIB](https://lrclib.net), the free, keyless, open synced-lyrics database.
  Uses real word timings when LRCLIB has them, otherwise estimates them per line.
  Chorus sections are detected (repeated line runs), tagged, and marked on the timeline.
- **Artist photos** (for that background only) come from Deezer's keyless search API.
- **Vinyl**: record tinted from the album art, label with curved title text, a tonearm that
  drops on play and tracks song progress. Hi-res covers come from the iTunes Search API.
- **Cheap**: SwiftUI + Core Animation, no web views. The record spins in the window server,
  and all animation stops when the window is hidden.

## Install

Requires macOS 14 or later (Apple Silicon or Intel) and the [GitHub CLI](https://cli.github.com) logged in
(`brew install gh && gh auth login`): it installs Spindle and its updates from this private repo.

Quit Spindle first if it's running. The same command works for a first install and a reinstall, and keeps your settings.

```sh
gh release download --repo itsadityap/Spindle --pattern 'Spindle-*.zip' --clobber -O /tmp/Spindle.zip \
  && rm -rf /Applications/Spindle.app \
  && ditto -x -k /tmp/Spindle.zip /Applications \
  && open /Applications/Spindle.app
```

Spindle isn't notarized by Apple. A zip downloaded with `gh` opens directly. If you downloaded it in a browser,
macOS blocks the first launch: open **System Settings → Privacy & Security** and click **Open Anyway**.

### Updates

Spindle checks for a new release when it starts and every 6 hours (or choose **Spindle → Check for Updates…**).
When one is out, an **Update to x.y.z** button appears in the top bar. **Update and Restart** downloads the release
with `gh`, checks its signature, bundle ID and version, replaces the app and reopens it. If anything goes wrong,
your current version stays as it was.

## Screen saver (prototype)

**Spindle → Install Screen Saver…** copies `Spindle.saver` (shipped inside the app) to `~/Library/Screen Savers`
and opens Screen Saver settings: choose **Spindle** there. It shows the same turntable and karaoke lyrics, full screen.

- macOS doesn't let apps draw on the lock screen itself (⌘⌃Q). A screen saver is the supported way to show something
  over a locked Mac: set **Lock Screen → Start Screen Saver when inactive** to less than the display-off time, or set a
  **Hot Corner** to Start Screen Saver to start it on demand.
- Keep Spindle running. The saver runs in Apple's sandboxed screen-saver host, which can't read Now Playing, so Spindle
  writes a snapshot (track, position, lyrics, style, artwork) to `~/Library/Application Support/Spindle/` on every
  change, and the saver mirrors it. Spindle only writes it while the saver is installed.
- App updates refresh an installed saver automatically.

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
Styles tab: a live preview, six presets plus your own saved looks, nine lyric styles (Poster, Classic, Ship 3D, Fisheye,
Visual, Terminal, Typewriter, Stack, Vinyl), record colour, sung/singing/upcoming colours, text size, spacing, capitals and font,
chorus takeover, backgrounds (black, colour, gradient, album art, artist photo, liquid colour) with blur and darken,
album-matched colours, glow, animation speed, adlib echoes and the highlight band's shape.
Settings (gear): lyric timing offset, keep window on top.

## How Now Playing is read

Since macOS 15.4, only Apple-signed processes may read the system Now Playing info through the
private MediaRemote framework. `Bridge/MRBridge.m` is a tiny dylib that the app loads into
`/usr/bin/perl` (Apple-signed). It streams JSON lines to the app and takes commands on stdin.
This is the same approach as the open-source `mediaremote-adapter`. It relies on private API,
so a future macOS update could break it.

## Release

1. Commit, then build: `VERSION=x.y.z ./build.sh` writes `dist/Spindle-x.y.z.zip` and its `.sha256`.
2. Tag and publish. Keep the asset name `Spindle-<version>.zip`: the updater and the install command look for it.
   ```sh
   git tag -a vx.y.z -m "Spindle x.y.z" && git push origin main vx.y.z
   gh release create vx.y.z dist/Spindle-x.y.z.zip dist/Spindle-x.y.z.zip.sha256 --title "Spindle x.y.z" --notes "..."
   ```
   Don't mark it as a pre-release: pre-releases are hidden from `releases/latest`, which the updater uses.
   Everyone running Spindle sees the update within 6 hours.

Anyone who can publish a release in this repo can ship an update, so keep release access tight.
