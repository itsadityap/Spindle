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
    var backdrop: NSImage?
    var tint = NSColor.systemIndigo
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
        if let b = d["artwork"] as? String, let data = Data(base64Encoded: b), let img = NSImage(data: data),
           hiResKey != trackKey {
            setArtwork(img)
        }
    }

    private func trackChanged() {
        hiResKey = nil
        guard hasTrack else { lyrics = .idle; return }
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
        lyrics = .loading
        let key = trackKey, t = title, a = artist, dur = duration
        Task { @MainActor in
            let l = await Lyrics.fetch(title: t, artist: a, duration: dur)
            if key == self.trackKey { self.lyrics = l }
        }
    }

    // MARK: Commands (MRMediaRemoteCommand: 2 toggle, 4 next, 5 previous)

    private func send(_ s: String) { try? input?.write(contentsOf: Data((s + "\n").utf8)) }

    func toggle() {
        elapsed = position()
        stamp = .now
        playing.toggle()
        send("cmd 2")
    }
    func next() { send("cmd 4") }
    func previous() { send("cmd 5") }
    func seek(_ t: Double) {
        elapsed = t
        stamp = .now
        send("seek \(t)")
    }

    // MARK: Artwork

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

    private func setArtwork(_ img: NSImage) {
        artwork = img
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { artVersion += 1; return }
        let src = CIImage(cgImage: cg)
        let side = max(src.extent.width, src.extent.height)
        func scaled(to px: CGFloat) -> CIImage {
            src.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: px / side, kCIInputAspectRatioKey: 1])
        }

        // Accent: the most vivid cell of an 8×8 thumbnail.
        var px = [UInt8](repeating: 0, count: 8 * 8 * 4)
        ci.render(scaled(to: 8), toBitmap: &px, rowBytes: 32, bounds: CGRect(x: 0, y: 0, width: 8, height: 8),
                  format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        var best = NSColor.white, bestScore = -1.0
        for i in stride(from: 0, to: px.count, by: 4) {
            let c = NSColor(deviceRed: CGFloat(px[i]) / 255, green: CGFloat(px[i + 1]) / 255, blue: CGFloat(px[i + 2]) / 255, alpha: 1)
            let score = Double(c.saturationComponent * c.brightnessComponent)
            if score > bestScore { bestScore = score; best = c }
        }
        tint = bestScore < 0.06
            ? NSColor(deviceWhite: 0.85, alpha: 1)
            : NSColor(deviceHue: best.hueComponent, saturation: max(best.saturationComponent, 0.5),
                      brightness: max(best.brightnessComponent, 0.9), alpha: 1)

        // Backdrop: a 64 px pre-blurred image; scaling it up is free and stays smooth.
        let small = scaled(to: 64).clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 5])
            .cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
        if let out = ci.createCGImage(small, from: small.extent) {
            backdrop = NSImage(cgImage: out, size: NSSize(width: 64, height: 64))
        }
        artVersion += 1
    }
}
