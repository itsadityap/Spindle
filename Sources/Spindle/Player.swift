import AppKit
import CoreImage
import Observation

/// Mirrors the system "Now Playing" session (YouTube Music in any browser, or anything else)
/// via Bridge/MRBridge.m running inside /usr/bin/perl, and owns lyrics + artwork for the track.
@Observable final class Player {
    var title = ""
    var artist = ""
    var album = ""
    var duration = 0.0
    var playing = false
    var artwork: NSImage?
    var tint = NSColor.systemIndigo
    /// The album cover's average colour.
    var shade = NSColor.black
    /// Only fetched while an Artist photo background is chosen.
    var artistPhoto: NSImage?
    var artistVersion = 0
    var artVersion = 0
    var lyrics = LyricsState.idle
    var status: String?
    /// False while the window is hidden/occluded: all animation stops.
    var visible = true
    var animating: Bool { playing && visible }

    private var elapsed = 0.0
    private var stamp = Date()
    private var rate = 1.0

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var input: FileHandle?
    @ObservationIgnored private var buffer = Data()
    @ObservationIgnored private var hiResKey: String?
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var lyricsRev = 0
    @ObservationIgnored private var savedArtVersion = -1
    @ObservationIgnored private var savedArtistVersion = -1
    @ObservationIgnored private var artistKey: String?
    /// True in the screen saver, which only mirrors the app and never writes.
    @ObservationIgnored private var mirror = false
    @ObservationIgnored private var pendingSave: DispatchWorkItem?
    @ObservationIgnored private let ci = CIContext()

    var trackKey: String { "\(title)\u{1}\(artist)" }
    var hasTrack: Bool { !title.isEmpty }

    func position(at date: Date = .now) -> Double {
        var p = elapsed
        if playing { p += date.timeIntervalSince(stamp) * rate }
        return duration > 0 ? min(max(p, 0), duration) : max(p, 0)
    }

    var chorusSpans: [ClosedRange<Double>] {
        guard case .synced(let lines) = lyrics else { return [] }
        var spans: [ClosedRange<Double>] = []
        for l in lines where l.chorus {
            if l.chorusStart || spans.isEmpty { spans.append(l.start...l.end) }
            else { spans[spans.count - 1] = spans[spans.count - 1].lowerBound...max(l.end, spans[spans.count - 1].upperBound) }
        }
        return spans
    }

    // MARK: Bridge process

    private static let perl = #"use DynaLoader; my $l = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error(); DynaLoader::dl_install_xsub("main::run", DynaLoader::dl_find_symbol($l, "mr_run")); run();"#

    func start() {
        guard process == nil else { return }
        guard let lib = Bundle.main.url(forResource: "libmrbridge", withExtension: "dylib") else {
            status = "Now Playing helper missing. Build the app with ./build.sh."
            return
        }
        let p = Process(), out = Pipe(), inp = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = ["-e", Self.perl, lib.path]
        p.standardOutput = out
        p.standardInput = inp
        p.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.consume(d) }
        }
        let launched = Date()
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.process = nil
                self.failures = Date().timeIntervalSince(launched) < 5 ? self.failures + 1 : 0
                guard self.failures < 5 else { self.status = "Can't read Now Playing on this macOS version."; return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.start() }
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.playing = false  // the saver shouldn't keep "playing" a song once Spindle is gone
            self?.save()
        }
        do {
            try p.run()
            process = p
            input = inp.fileHandleForWriting
        } catch {
            status = "Couldn't start Now Playing helper: \(error.localizedDescription)"
        }
    }

    private func consume(_ d: Data) {
        buffer.append(d)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<nl]
            buffer = Data(buffer[(nl + 1)...])
            if let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { apply(obj) }
        }
    }

    private func apply(_ d: [String: Any]) {
        status = nil
        let t = d["title"] as? String ?? "", a = d["artist"] as? String ?? ""
        let changed = t != title || a != artist
        if a != artist, artistPhoto != nil || artistKey != nil {
            artistPhoto = nil
            artistKey = nil
            artistVersion += 1
        }
        let was = position()
        title = t
        artist = a
        album = d["album"] as? String ?? ""
        duration = d["duration"] as? Double ?? 0
        playing = d["playing"] as? Bool ?? false
        rate = (d["rate"] as? Double).flatMap { $0 > 0 ? $0 : nil } ?? 1
        if let e = d["elapsed"] as? Double {
            elapsed = e
            stamp = (d["ts"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? .now
        } else {
            elapsed = changed ? 0 : was
            stamp = .now
        }
        if changed { trackChanged() }
        scheduleSave()
        if let b = d["artwork"] as? String, let data = Data(base64Encoded: b), let img = NSImage(data: data),
           hiResKey != trackKey {
            setArtwork(img)
        }
    }

    private func trackChanged() {
        hiResKey = nil
        guard hasTrack else { setLyrics(.idle); return }
        loadLyrics()
        let key = trackKey, t = title, a = artist
        Task { @MainActor in
            if let data = await Self.hiResArtwork(title: t, artist: a), let img = NSImage(data: data), key == self.trackKey {
                self.hiResKey = key
                self.setArtwork(img)
            }
        }
    }

    func loadLyrics() {
        setLyrics(.loading)
        let key = trackKey, t = title, a = artist, dur = duration
        Task { @MainActor in
            let l = await Lyrics.fetch(title: t, artist: a, duration: dur)
            if key == self.trackKey { self.setLyrics(l) }
        }
    }

    // MARK: Commands (MRMediaRemoteCommand: 2 toggle, 4 next, 5 previous)

    private func send(_ s: String) { try? input?.write(contentsOf: Data((s + "\n").utf8)) }

    func toggle() {
        elapsed = position()
        stamp = .now
        playing.toggle()
        send("cmd 2")
        scheduleSave()
    }
    func next() { send("cmd 4") }
    func previous() { send("cmd 5") }
    func seek(_ t: Double) {
        elapsed = t
        stamp = .now
        send("seek \(t)")
        scheduleSave()
    }

    // MARK: Artwork

    /// The artist's photo from Deezer's keyless search API. Falls back to the album cover when there's no match.
    @MainActor func loadArtistPhoto() async {
        guard !mirror, hasTrack, artistKey != artist else { return }
        artistKey = artist
        let name = Lyrics.cleanArtist(artist).components(separatedBy: CharacterSet(charactersIn: ",&")).first?
            .trimmingCharacters(in: .whitespaces) ?? ""
        var c = URLComponents(string: "https://api.deezer.com/search/artist")!
        c.queryItems = [URLQueryItem(name: "q", value: name), URLQueryItem(name: "limit", value: "1")]
        guard let url = c.url, let res = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: res.0) as? [String: Any],
              let hit = (json["data"] as? [[String: Any]])?.first,
              Lyrics.norm(hit["name"] as? String ?? "") == Lyrics.norm(name),
              let pic = (hit["picture_xl"] as? String).flatMap(URL.init(string:)),
              !pic.path.contains("/artist//"),  // Deezer's placeholder for artists without a photo
              let data = try? await URLSession.shared.data(from: pic),
              let img = NSImage(data: data.0), artistKey == artist else { return }
        artistPhoto = img
        artistVersion += 1
        scheduleSave()
    }

    /// Browsers hand Now Playing a 120 px thumbnail; the iTunes Search API has a 600 px cover.
    static func hiResArtwork(title: String, artist: String) async -> Data? {
        let ca = Lyrics.cleanArtist(artist), ct = Lyrics.cleanTitle(title)
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [URLQueryItem(name: "term", value: "\(ca) \(ct)"),
                        URLQueryItem(name: "entity", value: "song"),
                        URLQueryItem(name: "limit", value: "8")]
        guard let url = c.url, let res = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: res.0) as? [String: Any],
              let results = json["results"] as? [[String: Any]] else { return nil }
        let wantArtist = Lyrics.norm(ca.components(separatedBy: CharacterSet(charactersIn: ",&")).first ?? "")
        let wantTitle = Lyrics.norm(ct)
        let hit = results.first { r in
            let ra = Lyrics.norm(r["artistName"] as? String ?? ""), rt = Lyrics.norm(r["trackName"] as? String ?? "")
            return !ra.isEmpty && !rt.isEmpty && !wantArtist.isEmpty && !wantTitle.isEmpty
                && (ra.contains(wantArtist) || wantArtist.contains(ra))
                && (rt.hasPrefix(wantTitle) || wantTitle.hasPrefix(rt))
        }
        guard let s = hit?["artworkUrl100"] as? String,
              let big = URL(string: s.replacingOccurrences(of: "100x100bb", with: "600x600bb")),
              let img = try? await URLSession.shared.data(from: big) else { return nil }
        return img.0
    }

    func setArtwork(_ img: NSImage) {
        artwork = img
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { artVersion += 1; return }
        let src = CIImage(cgImage: cg)
        let side = max(src.extent.width, src.extent.height)
        func scaled(to px: CGFloat) -> CIImage {
            src.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: px / side, kCIInputAspectRatioKey: 1])
        }

        // Accent: the most vivid cell of an 8×8 thumbnail. Shade: their average.
        var px = [UInt8](repeating: 0, count: 8 * 8 * 4)
        ci.render(scaled(to: 8), toBitmap: &px, rowBytes: 32, bounds: CGRect(x: 0, y: 0, width: 8, height: 8),
                  format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        var best = NSColor.white, bestScore = -1.0
        var sum = [0, 0, 0]
        for i in stride(from: 0, to: px.count, by: 4) {
            for k in 0..<3 { sum[k] += Int(px[i + k]) }
            let c = NSColor(deviceRed: CGFloat(px[i]) / 255, green: CGFloat(px[i + 1]) / 255, blue: CGFloat(px[i + 2]) / 255, alpha: 1)
            let score = Double(c.saturationComponent * c.brightnessComponent)
            if score > bestScore { bestScore = score; best = c }
        }
        tint = bestScore < 0.06
            ? NSColor(deviceWhite: 0.85, alpha: 1)
            : NSColor(deviceHue: best.hueComponent, saturation: max(best.saturationComponent, 0.5),
                      brightness: max(best.brightnessComponent, 0.9), alpha: 1)

        shade = NSColor(deviceRed: CGFloat(sum[0]) / 16320, green: CGFloat(sum[1]) / 16320, blue: CGFloat(sum[2]) / 16320, alpha: 1)
        artVersion += 1
        scheduleSave()
    }
}

// MARK: - Screen-saver handoff

/// What the Spindle screen saver needs to mirror the app. Spindle writes it on every change; the saver
/// (sandboxed, but allowed to read files) polls it and extrapolates the position like the app does.
struct Snapshot: Codable {
    var title, artist, album: String
    var duration, elapsed, stamp, rate: Double
    var playing: Bool
    var lyricsRev: Int
    var lyricsKind: String
    var plain: [String]?
    var lines: [LyricLine]?
    var artVersion, artistVersion: Int
    var offset: Double
    var look: Look

    /// The real home folder, also from inside the saver's sandbox (where NSHomeDirectory() is a container).
    static let dir = URL(fileURLWithPath: String(cString: getpwuid(getuid())!.pointee.pw_dir))
        .appendingPathComponent("Library/Application Support/Spindle")
    static let file = dir.appendingPathComponent("nowplaying.json")
    static let artwork = dir.appendingPathComponent("artwork.png")
    static let artistPhoto = dir.appendingPathComponent("artist.png")
    static let installedSaver = URL(fileURLWithPath: String(cString: getpwuid(getuid())!.pointee.pw_dir))
        .appendingPathComponent("Library/Screen Savers/Spindle.saver")
}

extension Player {
    private func setLyrics(_ l: LyricsState) {
        lyrics = l
        lyricsRev += 1
        scheduleSave()
    }

    /// Coalesces bursts of changes into one write, and writes nothing unless the saver is installed.
    func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    func save() {
        guard !mirror, FileManager.default.fileExists(atPath: Snapshot.installedSaver.path) else { return }
        var kind = "idle", plain: [String]?, lines: [LyricLine]?
        switch lyrics {
        case .idle: kind = "idle"
        case .loading: kind = "loading"
        case .missing: kind = "missing"
        case .plain(let p): kind = "plain"; plain = p
        case .synced(let l): kind = "synced"; lines = l
        }
        let snap = Snapshot(title: title, artist: artist, album: album, duration: duration, elapsed: elapsed,
                            stamp: stamp.timeIntervalSince1970, rate: rate, playing: playing, lyricsRev: lyricsRev,
                            lyricsKind: kind, plain: plain, lines: lines, artVersion: artVersion, artistVersion: artistVersion,
                            offset: UserDefaults.standard.double(forKey: Pref.offset), look: Look.stored)
        try? FileManager.default.createDirectory(at: Snapshot.dir, withIntermediateDirectories: true)
        func write(_ img: NSImage?, to url: URL) {
            guard let tiff = img?.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
            try? png.write(to: url, options: .atomic)
        }
        if artVersion != savedArtVersion {
            write(artwork, to: Snapshot.artwork)
            savedArtVersion = artVersion
        }
        if artistVersion != savedArtistVersion {
            if artistPhoto == nil { try? FileManager.default.removeItem(at: Snapshot.artistPhoto) }
            write(artistPhoto, to: Snapshot.artistPhoto)
            savedArtistVersion = artistVersion
        }
        if let data = try? JSONEncoder().encode(snap) { try? data.write(to: Snapshot.file, options: .atomic) }
    }

    /// Saver side: mirror a snapshot. Lyrics and artwork are only replaced when they changed.
    func load(_ s: Snapshot, artwork art: () -> NSImage?, artistPhoto photo: () -> NSImage?) {
        mirror = true
        status = nil
        title = s.title; artist = s.artist; album = s.album
        duration = s.duration; playing = s.playing; rate = s.rate
        elapsed = s.elapsed; stamp = Date(timeIntervalSince1970: s.stamp)
        if s.lyricsRev != lyricsRev {
            lyricsRev = s.lyricsRev
            switch s.lyricsKind {
            case "synced": lyrics = .synced(s.lines ?? [])
            case "plain": lyrics = .plain(s.plain ?? [])
            case "missing": lyrics = .missing
            case "loading": lyrics = .loading
            default: lyrics = .idle
            }
        }
        if s.artVersion != savedArtVersion, let img = art() {
            savedArtVersion = s.artVersion
            setArtwork(img)
        }
        if s.artistVersion != savedArtistVersion {
            savedArtistVersion = s.artistVersion
            artistPhoto = photo()
            artistVersion += 1
        }
    }
}
