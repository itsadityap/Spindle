import Foundation

struct Word: Codable {
    var text: String
    var start: Double
    var end: Double
    /// Inside parentheses: a background vocal, e.g. "(yeah)".
    var adlib = false
}

struct LyricLine: Identifiable, Codable {
    var id = 0
    var start: Double
    var end: Double
    var text: String
    var words: [Word] = []
    var chorus = false
    var chorusStart = false
    /// A chorus run after the first one: "the chorus comes back".
    var reprise = false
    var isGap: Bool { text.isEmpty }
}

enum LyricsState {
    case idle, loading, missing
    case plain([String])
    case synced([LyricLine])
}

/// Lyrics from LRCLIB (lrclib.net): free, keyless, the de-facto open synced-lyrics database.
enum Lyrics {
    static func fetch(title: String, artist: String, duration: Double) async -> LyricsState {
        let t = cleanTitle(title), a = cleanArtist(artist)
        var q = [URLQueryItem(name: "track_name", value: t), URLQueryItem(name: "artist_name", value: a)]
        if duration > 0 { q.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded())))) }
        if let rec = await request("get", q) as? [String: Any], let s = state(from: rec) { return s }
        // Fuzzy fallback: also handles YouTube-style "Artist - Song (Official Video)" titles.
        if let found = await request("search", [URLQueryItem(name: "q", value: "\(a) \(t)")]) as? [[String: Any]] {
            func score(_ r: [String: Any]) -> Double {
                (r["syncedLyrics"] is String ? 10 : 0) - min(abs((r["duration"] as? Double ?? 0) - duration), 30) / 3
            }
            for r in found.sorted(by: { score($0) > score($1) }).prefix(3) {
                if let s = state(from: r) { return s }
            }
        }
        return .missing
    }

    private static func request(_ path: String, _ query: [URLQueryItem]) async -> Any? {
        var c = URLComponents(string: "https://lrclib.net/api/\(path)")!
        c.queryItems = query
        var req = URLRequest(url: c.url!, timeoutInterval: 20)
        req.setValue("Spindle/1.0 (macOS lyrics player)", forHTTPHeaderField: "User-Agent")
        guard let res = try? await URLSession.shared.data(for: req),
              (res.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: res.0)
    }

    static func state(from r: [String: Any]) -> LyricsState? {
        if r["instrumental"] as? Bool == true { return .plain(["♪  Instrumental  ♪"]) }
        if let s = r["syncedLyrics"] as? String {
            var lines = parseLRC(s)
            if !lines.isEmpty {
                attachWords(&lines, (r["lyricsfile"] as? String).map(parseWordSync) ?? [])
                return .synced(finalize(lines))
            }
        }
        if let p = r["plainLyrics"] as? String, !p.isEmpty { return .plain(p.components(separatedBy: .newlines)) }
        return nil
    }

    // MARK: Parsing

    static func parseLRC(_ s: String) -> [LyricLine] {
        var entries: [(Double, String)] = []
        for raw in s.components(separatedBy: .newlines) {
            var rest = Substring(raw)
            var times: [Double] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let parts = rest[rest.index(after: rest.startIndex)..<close].split(separator: ":")
                if parts.count == 2, let m = Double(parts[0]), let sec = Double(parts[1]) { times.append(m * 60 + sec) }
                rest = rest[rest.index(after: close)...]
            }
            let text = rest.trimmingCharacters(in: .whitespaces)
            for t in times { entries.append((t, text)) }
        }
        entries.sort { $0.0 < $1.0 }
        var out: [LyricLine] = []
        for (i, e) in entries.enumerated() where !e.1.isEmpty {
            let next = i + 1 < entries.count ? entries[i + 1].0 : e.0 + 6
            // LRC has no end times: assume ~85 ms per character, capped by the next line.
            out.append(LyricLine(start: e.0, end: min(next, e.0 + max(1.8, Double(e.1.count) * 0.085)), text: e.1))
        }
        return out
    }

    /// LRCLIB's `lyricsfile` (YAML) carries word timings. Only the subset LRCLIB emits is parsed.
    static func parseWordSync(_ yaml: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        var inLines = false
        for raw in yaml.components(separatedBy: .newlines) {
            var t = Substring(raw), col = 0, item = false
            while t.hasPrefix(" ") { t = t.dropFirst(); col += 1 }
            if t.hasPrefix("- ") { t = t.dropFirst(2); col += 2; item = true }
            if col == 0 { inLines = t.hasPrefix("lines:"); continue }
            guard inLines, let colon = t.firstIndex(of: ":") else { continue }
            let key = t[..<colon]
            let val = unquote(t[t.index(after: colon)...].trimmingCharacters(in: .whitespaces))
            let ms = (Double(val) ?? 0) / 1000
            if col == 2 {
                if item { lines.append(LyricLine(start: 0, end: 0, text: "")) }
                guard !lines.isEmpty else { continue }
                if key == "start_ms" { lines[lines.count - 1].start = ms }
                if key == "end_ms" { lines[lines.count - 1].end = ms }
            } else if col == 4, !lines.isEmpty {
                if item { lines[lines.count - 1].words.append(Word(text: "", start: 0, end: -1)) }
                guard !lines[lines.count - 1].words.isEmpty else { continue }
                let w = lines[lines.count - 1].words.count - 1
                switch key {
                case "text": lines[lines.count - 1].words[w].text = val
                case "start_ms": lines[lines.count - 1].words[w].start = ms
                case "end_ms": lines[lines.count - 1].words[w].end = ms
                default: break
                }
            }
        }
        return lines.compactMap { l in
            guard !l.words.isEmpty else { return nil }
            var l = l
            for i in l.words.indices where l.words[i].end < 0 {
                l.words[i].end = i + 1 < l.words.count ? l.words[i + 1].start : max(l.end, l.words[i].start + 0.3)
            }
            l.text = l.words.map(\.text).joined()
            return l
        }
    }

    static func unquote(_ s: String) -> String {
        if s.count >= 2, s.hasPrefix("'"), s.hasSuffix("'") {
            return String(s.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        if s.count >= 2, s.hasPrefix("\""), s.hasSuffix("\"") {
            return (try? JSONDecoder().decode(String.self, from: Data(s.utf8))) ?? String(s.dropFirst().dropLast())
        }
        return s
    }

    /// Use real word timings only where they spell the same line (LRCLIB's auto word-sync can be garbled).
    static func attachWords(_ lines: inout [LyricLine], _ synced: [LyricLine]) {
        for i in lines.indices {
            let key = norm(lines[i].text)
            if let m = synced.first(where: { abs($0.start - lines[i].start) < 1.5 && norm($0.text) == key }) {
                lines[i].words = m.words
                lines[i].end = max(m.end, m.words.last?.end ?? m.end)
            } else {
                lines[i].words = estimateWords(lines[i])
            }
        }
    }

    static func estimateWords(_ l: LyricLine) -> [Word] {
        let toks = l.text.split(separator: " ").map(String.init)
        let total = Double(toks.reduce(0) { $0 + $1.count + 1 })
        var t = l.start
        return toks.enumerated().map { i, w in
            let d = (l.end - l.start) * Double(w.count + 1) / total
            defer { t += d }
            return Word(text: i < toks.count - 1 ? w + " " : w, start: t, end: t + d)
        }
    }

    /// Adds instrumental-gap lines and marks the chorus: runs of 3+ lines that recur elsewhere.
    static func finalize(_ src: [LyricLine]) -> [LyricLine] {
        var out: [LyricLine] = []
        var prevEnd = 0.0
        for l in src {
            if l.start - prevEnd > 4.5 { out.append(LyricLine(start: prevEnd, end: l.start, text: "")) }
            out.append(l)
            prevEnd = max(prevEnd, l.end)
        }
        var counts: [String: Int] = [:]
        for l in out where !l.isGap { counts[norm(l.text), default: 0] += 1 }
        var i = 0, sawChorus = false
        while i < out.count {
            var j = i
            while j < out.count, !out[j].isGap, counts[norm(out[j].text), default: 0] >= 2 { j += 1 }
            if j - i >= 3 {
                for k in i..<j { out[k].chorus = true; out[k].reprise = sawChorus }
                out[i].chorusStart = true
                sawChorus = true
            }
            i = max(j, i + 1)
        }
        for k in out.indices {
            out[k].id = k
            markAdlibs(&out[k].words)
        }
        return out
    }

    static func markAdlibs(_ words: inout [Word]) {
        var depth = 0
        for i in words.indices {
            let t = words[i].text
            words[i].adlib = depth > 0 || t.trimmingCharacters(in: .whitespaces).hasPrefix("(")
            depth = max(depth + t.filter { $0 == "(" }.count - t.filter { $0 == ")" }.count, 0)
        }
    }

    static func norm(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(Character.init))
    }

    static func cleanTitle(_ s: String) -> String {
        s.replacingOccurrences(
            of: #"\s*[\(\[][^\)\]]*(official|video|audio|lyric|visualizer|remaster|explicit|\bmv\b|\bhd\b|4k)[^\)\]]*[\)\]]"#,
            with: "", options: [.regularExpression, .caseInsensitive]
        ).trimmingCharacters(in: .whitespaces)
    }

    static func cleanArtist(_ s: String) -> String {
        s.replacingOccurrences(of: #"\s*(- Topic|VEVO)$"#, with: "", options: [.regularExpression, .caseInsensitive])
    }

    // MARK: Self-check (`Spindle --selftest`)

    static func selfTest() {
        let lrc = parseLRC("[ar:Someone]\n[00:01.00]Hello world\n[00:03.50][01:00.00]Again\n[00:05.00]\n[00:20.00]Late line")
        precondition(lrc.map(\.text) == ["Hello world", "Again", "Late line", "Again"], "\(lrc.map(\.text))")
        precondition(lrc[0].start == 1 && lrc[1].end == 5, "LRC timing")

        let yaml = """
        version: '1.0'
        metadata:
          title: x
        lines:
        - text: Hello world
          start_ms: 1000
          end_ms: 2400
          words:
          - text: 'Hello '
            start_ms: 1000
          - text: "world"
            start_ms: 1600
        - text: I'm here
          start_ms: 3500
          words:
          - text: 'I''m '
            start_ms: 3500
        plain: |-
          Hello world
        """
        let ws = parseWordSync(yaml)
        precondition(ws.count == 2 && ws[0].text == "Hello world" && ws[1].text == "I'm ", "\(ws.map(\.text))")
        precondition(ws[0].words[0].end == 1.6 && ws[0].words[1].end == 2.4, "word ends")

        var lines = lrc
        attachWords(&lines, ws)
        precondition(lines[0].words.count == 2 && lines[0].words[1].start == 1.6, "real word timing")
        precondition(lines[1].words.map(\.text).joined() == "Again", "estimated words")

        let fin = finalize(["a", "b", "c", "x", "a", "b", "c"].enumerated().map {
            LyricLine(start: Double($0.offset), end: Double($0.offset) + 0.9, text: $0.element)
        } + [LyricLine(start: 30, end: 31, text: "end")])
        precondition(fin.filter(\.chorus).count == 6 && fin.filter(\.chorusStart).count == 2, "chorus")
        precondition(fin.filter(\.reprise).map(\.text) == ["a", "b", "c"] && fin[4].reprise && !fin[0].reprise, "reprise")
        var ad = estimateWords(LyricLine(start: 0, end: 4, text: "I'm here (oh yeah) now"))
        markAdlibs(&ad)
        precondition(ad.map(\.adlib) == [false, false, true, true, false], "adlibs")
        precondition(fin.contains(where: \.isGap) && fin.map(\.id) == Array(0..<fin.count), "gap + ids")

        precondition(cleanTitle("Song (Official Music Video)") == "Song", "title")
        precondition(cleanTitle("Song (feat. X)") == "Song (feat. X)", "title keeps feat")
        precondition(cleanArtist("Drake - Topic") == "Drake", "artist")
        print("selftest ok")
    }
}
