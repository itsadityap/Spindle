import SwiftUI
import AppKit

/// The current look, resolved for drawing.
struct LyricStyle {
    let look: Look
    let ink: Ink
    /// Base point size, already scaled for the window (or the preview).
    let size: CGFloat
    /// Preset tiles show the band in every style.
    var forceBand = false

    var showsBand: Bool { forceBand || look.layout == .poster || look.layout == .visual }

    func font(_ size: CGFloat, weight: Font.Weight? = nil) -> Font {
        .system(size: size, weight: weight ?? (look.layout == .poster ? .heavy : .bold),
                design: look.layout == .terminal ? .monospaced : look.face.design)
    }

    func anim(_ response: Double, damping: Double = 0.82) -> Animation {
        .spring(response: response / look.speed, dampingFraction: damping)
    }
}

/// Song time for the lyrics. The Styles preview swaps in a looping demo clock.
struct LyricClock {
    var time: (Date) -> Double
    var running: Bool
}

private struct DemoClockKey: EnvironmentKey { static let defaultValue: LyricClock? = nil }

extension EnvironmentValues {
    var demoClock: LyricClock? {
        get { self[DemoClockKey.self] }
        set { self[DemoClockKey.self] = newValue }
    }
}

/// The turntable and lyrics, laid out for the current style. Also the screen saver's and the Styles preview's content.
struct Stage: View {
    @Environment(Looks.self) private var looks
    var scale: CGFloat = 1
    var demo: [LyricLine]? = nil

    var body: some View {
        GeometryReader { g in
            if looks.look.layout == .vinyl {
                HStack(spacing: 0) {
                    Turntable().frame(width: g.size.width * 0.48)
                    LyricsPane(scale: scale, demo: demo).padding(.leading, 24 * scale)
                }
            } else {
                LyricsPane(scale: scale, demo: demo).padding(.horizontal, 56 * scale)
            }
        }
    }
}

struct LyricsPane: View {
    @Environment(Player.self) private var player
    @Environment(Looks.self) private var looks
    var scale: CGFloat = 1
    var demo: [LyricLine]? = nil

    var body: some View {
        let look = looks.look
        let style = LyricStyle(look: look, ink: look.ink(tint: player.tint, shade: player.shade), size: 38 * look.size * scale)
        let centered = look.layout.centered
        Group {
            if let demo {
                SyncedLyrics(lines: demo, style: style).id("demo")
            } else {
                switch player.lyrics {
                case .idle:
                    Notice(icon: "play.circle", text: player.status ?? "Play something on YouTube Music",
                           sub: "Spindle follows whatever your Mac is playing.", centered: centered)
                case .loading:
                    Notice(icon: "text.magnifyingglass", text: "Finding lyrics…", sub: nil, centered: centered)
                case .missing:
                    Notice(icon: "text.badge.xmark", text: "No lyrics for this one", sub: "Enjoy the groove.", centered: centered)
                case .plain(let lines):
                    PlainLyrics(lines: lines, style: style)
                case .synced(let lines):
                    SyncedLyrics(lines: lines, style: style).id(player.trackKey)
                }
            }
        }
        .textCase(look.caps ? .uppercase : nil)
        .transition(.opacity)
        .animation(.easeInOut(duration: 0.35), value: player.trackKey)
    }
}

private struct Notice: View {
    let icon: String
    let text: String
    let sub: String?
    let centered: Bool

    var body: some View {
        VStack(alignment: centered ? .center : .leading, spacing: 10) {
            Image(systemName: icon).font(.system(size: 34, weight: .light)).foregroundStyle(.white.opacity(0.35))
            Text(text).font(.system(size: 30, weight: .bold)).foregroundStyle(.white.opacity(0.75))
            if let sub { Text(sub).font(.system(size: 15)).foregroundStyle(.white.opacity(0.4)) }
        }
        .multilineTextAlignment(centered ? .center : .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: centered ? .center : .leading)
        .padding(.trailing, 48)
    }
}

private struct PlainLyrics: View {
    let lines: [String]
    let style: LyricStyle

    var body: some View {
        let centered = style.look.layout.centered
        ScrollView {
            VStack(alignment: centered ? .center : .leading, spacing: style.size * 0.35 * style.look.spacing) {
                Text("NOT SYNCED").font(.system(size: 11, weight: .heavy)).tracking(1.5).foregroundStyle(.white.opacity(0.4))
                ForEach(lines.indices, id: \.self) { i in
                    Text(lines[i]).font(style.font(style.size * 0.8)).foregroundStyle(style.ink.sung.color.opacity(0.85))
                }
            }
            .multilineTextAlignment(centered ? .center : .leading)
            .padding(.vertical, 80)
            .padding(.trailing, centered ? 0 : 48)
            .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
        }
        .scrollIndicators(.never)
        .mask(EdgeFade())
    }
}

struct SyncedLyrics: View {
    @Environment(Player.self) private var player
    @Environment(\.demoClock) private var demo
    @AppStorage(Pref.offset) private var offset = 0.0
    let lines: [LyricLine]
    let style: LyricStyle
    @State private var current = -1

    private var liveClock: LyricClock {
        demo ?? LyricClock(time: { [player, offset] in player.position(at: $0) + offset }, running: player.animating)
    }

    var body: some View {
        let clock = liveClock
        let look = style.look
        let line = lines.indices.contains(current) ? lines[current] : nil
        let takeover = look.takeover && line?.reprise == true
        ZStack {
            if look.adlibs == .echo, let line { Echoes(line: line, style: style, clock: clock) }
            if takeover, let line {
                Takeover(line: line, style: style, clock: clock).transition(.scale(scale: 1.3).combined(with: .opacity))
            } else if [.vinyl, .classic, .ship, .fisheye].contains(look.layout) {
                ScrollingLines(lines: lines, current: current, style: style, clock: clock) { l in
                    if demo == nil, !l.isGap { player.seek(l.start - offset + 0.05) }
                }
                .transition(.opacity)
            } else {
                LineWindow(lines: lines, current: current, style: style, clock: clock).transition(.opacity)
            }
        }
        .animation(style.anim(0.5), value: takeover)
        // Wake only when the next line is due (≤ 4 Hz otherwise); the active line animates itself.
        .task(id: demo == nil) {
            while !Task.isCancelled {
                guard player.visible else { try? await Task.sleep(for: .seconds(0.5)); continue }
                let pos = liveClock.time(.now)
                let idx = lines.lastIndex { $0.start <= pos } ?? -1
                if idx != current { current = idx }
                let due = idx + 1 < lines.count ? lines[idx + 1].start - pos : 1
                try? await Task.sleep(for: .seconds(min(max(due, 0.02), 0.25)))
            }
        }
    }
}

// MARK: - Layouts

/// Vinyl, Classic, Fisheye and Ship: every line in a scrolling column, the active one held near the middle.
private struct ScrollingLines: View {
    let lines: [LyricLine]
    let current: Int
    let style: LyricStyle
    let clock: LyricClock
    let tap: (LyricLine) -> Void

    var body: some View {
        let centered = style.look.layout.centered
        let anchor = UnitPoint(x: centered ? 0.5 : 0, y: centered ? 0.47 : 0.42)
        GeometryReader { g in
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: centered ? .center : .leading, spacing: 0) {
                        ForEach(lines) { line in
                            let d = line.id - current
                            LineView(line: line, d: d, style: style, clock: clock)
                                .modifier(Depth(d: d, style: style))
                                .padding(.vertical, line.isGap ? 0 : style.size * 0.2 * style.look.spacing)
                                .animation(style.anim(0.55).delay(d > 0 ? min(Double(d), 6) * 0.035 / style.look.speed : 0), value: current)
                                .id(line.id)
                                .contentShape(Rectangle())
                                .onTapGesture { tap(line) }
                        }
                    }
                    .padding(.vertical, g.size.height * 0.45)
                    .padding(.trailing, centered ? 0 : 48)
                    .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
                }
                .scrollIndicators(.never)
                .mask(EdgeFade())
                .onAppear { proxy.scrollTo(max(current, 0), anchor: anchor) }
                .onChange(of: current) { _, c in
                    withAnimation(style.anim(0.6, damping: 0.86)) { proxy.scrollTo(max(c, 0), anchor: anchor) }
                }
            }
        }
    }
}

/// How far-off lines recede in the scrolling styles.
private struct Depth: ViewModifier {
    let d: Int
    let style: LyricStyle

    @ViewBuilder func body(content: Content) -> some View {
        let a = Double(abs(d))
        let fade = d == 0 ? 1 : d < 0 ? max(0.2, 0.6 - 0.1 * (a - 1)) : max(0.2, 0.85 - 0.13 * (a - 1))
        let blur = style.look.blurLines && a > 1 ? min((a - 1) * 1.3, 5) : 0
        switch style.look.layout {
        case .fisheye:
            content.scaleEffect(max(0.4, 1 - 0.16 * a)).opacity(fade).blur(radius: blur)
        case .ship:
            // Lines roll over a drum: tilted away above and below the active one.
            content
                .rotation3DEffect(.degrees(max(-70, min(70, Double(d) * -20))), axis: (1, 0, 0), anchor: .center, perspective: 0.7)
                .scaleEffect(max(0.6, 1 - 0.05 * a))
                .opacity(fade).blur(radius: blur)
        default:
            content.scaleEffect(d == 0 ? 1 : 0.95, anchor: style.look.layout.centered ? .center : .leading)
                .opacity(fade).blur(radius: blur)
        }
    }
}

/// Poster, Visual, Stack, Terminal and Typewriter: only a few lines around the active one.
private struct LineWindow: View {
    let lines: [LyricLine]
    let current: Int
    let style: LyricStyle
    let clock: LyricClock

    var body: some View {
        let layout = style.look.layout
        let (before, after) = window
        let c = max(current, 0)
        let shown = lines.isEmpty ? [] : lines[max(c - before, 0)...min(c + after, lines.count - 1)].filter { !$0.isGap || $0.id == current }
        VStack(alignment: layout.centered ? .center : .leading, spacing: style.size * 0.3 * style.look.spacing) {
            ForEach(shown) { line in
                let d = line.id - current
                LineView(line: line, d: d, style: style, clock: clock, fontSize: size(d))
                    .opacity(d == 0 ? 1 : d < 0 ? max(0.25, 0.7 - 0.1 * Double(-d - 1)) : 0.5)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: layout == .terminal ? .bottomLeading : layout.centered ? .center : .leading)
        .padding(.bottom, layout == .terminal ? style.size * 2 : 0)
        .contentTransition(.interpolate)  // lines change size as they move: grow/shrink the text, don't crossfade it
        .animation(style.anim(0.6), value: current)
    }

    private var window: (Int, Int) {
        switch style.look.layout {
        case .poster: (2, 1)
        case .stack: (4, 0)
        case .terminal: (8, 0)
        case .typewriter: (1, 0)
        default: (0, 0)
        }
    }

    private func size(_ d: Int) -> CGFloat {
        let s = style.size
        switch style.look.layout {
        case .poster: return d == 0 ? s * 1.7 : s * 0.9
        case .visual: return s * 1.8
        case .stack: return d == 0 ? s * 1.5 : s * max(0.45, 1 - 0.15 * CGFloat(-d))
        case .typewriter: return d == 0 ? s * 1.2 : s * 0.75
        default: return s * 0.8
        }
    }
}

/// Chorus takeover: one giant word at a time.
private struct Takeover: View {
    let line: LyricLine
    let style: LyricStyle
    let clock: LyricClock

    var body: some View {
        // In echo mode the adlibs are already thrown behind the lyrics.
        let words = line.words.filter { !(style.look.adlibs == .echo && $0.adlib) }
        TimelineView(.every(1 / 30, while: clock.running)) { ctx in
            let pos = clock.time(ctx.date)
            if let i = words.lastIndex(where: { $0.start <= pos }) {
                let k = min((pos - words[i].start) * 6 * style.look.speed, 1)
                Text(words[i].text.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "()"))))
                    .font(style.font(style.size * 3.4, weight: .black))
                    .foregroundStyle(style.ink.singing.color)
                    .shadow(color: style.ink.singing.color.opacity(style.look.glow), radius: style.size * 0.6)
                    .lineLimit(1).minimumScaleFactor(0.3)
                    .scaleEffect(0.75 + 0.25 * k)
                    .opacity(0.3 + 0.7 * k)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Echo chamber: each adlib thrown behind the lyrics as a giant outlined echo.
private struct Echoes: View {
    let line: LyricLine
    let style: LyricStyle
    let clock: LyricClock

    var body: some View {
        let phrases = Self.phrases(line)
        if !phrases.isEmpty {
            TimelineView(.every(1 / 30, while: clock.running)) { ctx in
                let pos = clock.time(ctx.date)
                if let i = phrases.lastIndex(where: { $0.start <= pos }), pos - phrases[i].start < 2.4 {
                    let k = (pos - phrases[i].start) / 2.4
                    let seed = Double(line.id * 7 + i * 3)
                    Outlined(text: phrases[i].text, font: style.font(style.size * 3.6, weight: .black),
                             color: style.ink.singing.color, width: max(1, style.size * 0.035))
                        .scaleEffect(0.8 + 0.6 * k)
                        .opacity(sin(k * .pi) * 0.55)
                        .offset(x: sin(seed) * style.size * 3, y: cos(seed * 1.3) * style.size * 2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
        }
    }

    /// Runs of adlib words, without their parentheses.
    static func phrases(_ line: LyricLine) -> [(start: Double, text: String)] {
        var out: [(start: Double, text: String)] = []
        var inRun = false
        for w in line.words {
            if w.adlib {
                let t = w.text.filter { $0 != "(" && $0 != ")" }
                if inRun { out[out.count - 1].text += t } else { out.append((w.start, t)) }
            }
            inRun = w.adlib
        }
        return out.map { ($0.start, $0.text.trimmingCharacters(in: .whitespaces)) }.filter { !$0.text.isEmpty }
    }
}

/// Text drawn as an outline: copies in a ring, with the middle punched out.
private struct Outlined: View {
    let text: String
    let font: Font
    let color: Color
    let width: CGFloat

    var body: some View {
        let t = Text(text).font(font)
        ZStack {
            ForEach(0..<8, id: \.self) { i in
                t.foregroundStyle(color).offset(x: cos(Double(i) * .pi / 4) * width, y: sin(Double(i) * .pi / 4) * width)
            }
            t.foregroundStyle(.black).blendMode(.destinationOut)
        }
        .compositingGroup()
        .fixedSize()
    }
}

private struct EdgeFade: View {
    var body: some View {
        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.14),
                               .init(color: .black, location: 0.84), .init(color: .clear, location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }
}

// MARK: - Lines and words

/// One lyric line. `d` is its distance from the active line (0 = being sung).
struct LineView: View {
    let line: LyricLine
    let d: Int
    let style: LyricStyle
    let clock: LyricClock
    var fontSize: CGFloat? = nil

    var body: some View {
        let s = fontSize ?? style.size
        let layout = style.look.layout
        if line.isGap {
            GapDots(line: line, active: d == 0, style: style, size: s, clock: clock)
        } else {
            VStack(alignment: layout.centered ? .center : .leading, spacing: 8) {
                if style.look.tags && line.chorusStart { ChorusTag(color: style.ink.singing.color) }
                if d == 0 && (layout == .terminal || layout == .typewriter) {
                    TypedLine(line: line, style: style, size: s, clock: clock)
                } else if d == 0 {
                    // Static base text owns the layout; the per-frame highlight lives in an overlay,
                    // which keeps its updates from re-laying out the whole lyric list.
                    Words(line: line, style: style, size: s)
                        .overlay(alignment: .topLeading) { ActiveWords(line: line, style: style, size: s, clock: clock) }
                } else {
                    Words(line: line, style: style, size: s, past: d < 0)
                }
            }
        }
    }
}

/// Only the active line redraws per frame.
private struct ActiveWords: View {
    let line: LyricLine
    let style: LyricStyle
    let size: CGFloat
    let clock: LyricClock

    var body: some View {
        TimelineView(.every(1 / 30, while: clock.running)) { ctx in
            Words(line: line, style: style, size: size, pos: clock.time(ctx.date))
        }
    }
}

/// Terminal and Typewriter: the line types itself out as it's sung.
private struct TypedLine: View {
    let line: LyricLine
    let style: LyricStyle
    let size: CGFloat
    let clock: LyricClock

    var body: some View {
        let echo = style.look.adlibs == .echo
        TimelineView(.every(1 / 30, while: clock.running)) { ctx in
            let pos = clock.time(ctx.date)
            let typed = line.words.filter { !(echo && $0.adlib) }.map { w in
                let f = min(max((pos - w.start) / max(w.end - w.start, 0.05), 0), 1)
                return String(w.text.prefix(Int((Double(w.text.count) * f).rounded(.up))))
            }.joined()
            let caretOn = !clock.running || Int(ctx.date.timeIntervalSinceReferenceDate * 2.5) % 2 == 0
            (Text(typed).foregroundStyle(style.ink.sung.color)
             + Text(style.look.layout == .terminal ? "▌" : "|").foregroundStyle(style.ink.singing.color.opacity(caretOn ? 1 : 0.2)))
                .font(style.font(size))
                .shadow(color: style.ink.singing.color.opacity(style.look.glow * 0.6), radius: size * 0.2)
        }
    }
}

struct Words: View {
    let line: LyricLine
    let style: LyricStyle
    let size: CGFloat
    var past = false
    var pos: Double? = nil

    var body: some View {
        let shown = line.words.indices.filter { !(style.look.adlibs == .echo && line.words[$0].adlib) }
        Flow(center: style.look.layout.centered) {
            ForEach(shown, id: \.self) { i in
                WordView(word: line.words[i], pos: pos, past: past, style: style, size: size)
            }
        }
    }
}

struct WordView: View {
    let word: Word
    let pos: Double?
    var past = false
    let style: LyricStyle
    let size: CGFloat

    var body: some View {
        let ink = style.ink
        let text = Text(word.text).font(style.font(size)).italic(word.adlib)
        if let pos {
            let fill = min(max((pos - word.start) / max(word.end - word.start, 0.05), 0), 1)
            let after = min(max((pos - word.end) / 0.45, 0), 1)  // eases sung words from "singing" to "sung"
            let lit = fill > 0 && after < 1
            let pop = style.look.layout == .visual && pos >= word.start
                ? 1 + 0.22 * max(0, 1 - (pos - word.start) * 4 * style.look.speed) : 1
            // Drawn over the base text. Only the word being sung carries glow and band layers.
            ZStack(alignment: .leading) {
                text.hidden()
                if lit && style.look.glow > 0 {
                    text.foregroundStyle(ink.singing.color).blur(radius: size * 0.22).opacity(style.look.glow * (1 - after))
                }
                if lit && style.showsBand {
                    BandWord(text: word.text, style: style, size: size, italic: word.adlib).opacity(1 - after)
                } else if lit {
                    text.foregroundStyle(ink.singing.color)
                        .mask(LinearGradient(stops: [.init(color: .black, location: fill * 1.35 - 0.35),
                                                     .init(color: .clear, location: fill * 1.35)],
                                             startPoint: .leading, endPoint: .trailing))
                }
                if after > 0 { text.foregroundStyle(ink.sung.color).opacity(after) }
            }
            .scaleEffect(pop)
        } else {
            text.foregroundStyle((past ? ink.sung : ink.upcoming).color).opacity(word.adlib ? 0.7 : 1)
        }
    }
}

/// The word being sung, on a band of the "singing" colour.
private struct BandWord: View {
    let text: String
    let style: LyricStyle
    let size: CGFloat
    let italic: Bool

    var body: some View {
        let c = style.ink.singing
        let under = style.look.band == .underline
        Text(text.trimmingCharacters(in: .whitespaces)).font(style.font(size)).italic(italic)
            .foregroundStyle(under ? c.color : c.isLight ? Color.black : Color.white)
            .background {
                BandShape(band: style.look.band).fill(c.color)
                    .padding(.horizontal, under ? 0 : -size * 0.14)
                    .padding(.vertical, under ? -size * 0.04 : size * 0.02)
            }
    }
}

struct BandShape: Shape {
    let band: Look.Band

    func path(in r: CGRect) -> Path {
        switch band {
        case .straight: return Path(r)
        case .pill: return Path(roundedRect: r, cornerRadius: r.height / 2)
        case .underline: return Path(CGRect(x: r.minX, y: r.maxY - r.height * 0.09, width: r.width, height: r.height * 0.09))
        case .slanted:
            let k = r.height * 0.22
            return Path { p in
                p.move(to: CGPoint(x: r.minX + k, y: r.minY))
                p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
                p.addLine(to: CGPoint(x: r.maxX - k, y: r.maxY))
                p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
                p.closeSubpath()
            }
        }
    }
}

private struct ChorusTag: View {
    let color: Color

    var body: some View {
        Text("CHORUS")
            .font(.system(size: 10, weight: .heavy)).tracking(1.6)
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.16)))
            .overlay(Capsule().strokeBorder(color.opacity(0.45), lineWidth: 1))
    }
}

/// Instrumental break: three breathing dots that fill up over the gap.
private struct GapDots: View {
    let line: LyricLine
    let active: Bool
    let style: LyricStyle
    let size: CGFloat
    let clock: LyricClock

    var body: some View {
        TimelineView(.every(1 / 30, while: active && clock.running)) { ctx in
            let p = min(max((clock.time(ctx.date) - line.start) / max(line.end - line.start, 0.1), 0), 1)
            let breathe = 1 + 0.1 * sin(ctx.date.timeIntervalSinceReferenceDate * 2.6)
            HStack(spacing: size * 0.3) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(style.ink.sung.color.opacity(0.22 + 0.78 * min(max(p * 3 - Double(i), 0), 1)))
                        .frame(width: size * 0.32, height: size * 0.32)
                }
            }
            .scaleEffect(active ? breathe * (p > 0.9 ? 1 - (p - 0.9) * 4 : 1) : 0.4,
                         anchor: style.look.layout.centered ? .center : .leading)
        }
        .frame(height: active ? size * 1.6 : 0, alignment: style.look.layout.centered ? .center : .leading)
        .opacity(active ? 1 : 0)
        .clipped()
    }
}

/// Wrapping word layout so each word can carry its own karaoke fill. Word sizes are cached:
/// the active line re-lays out every frame but its words never change size.
struct Flow: Layout {
    var center = false

    func makeCache(subviews: Subviews) -> [CGSize] { subviews.map { $0.sizeThatFits(.unspecified) } }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) -> CGSize {
        rows(proposal.width ?? .infinity, cache).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) {
        let r = rows(bounds.width, cache)
        for (i, p) in r.points.enumerated() {
            let shift = center ? (bounds.width - r.widths[r.row[i]]) / 2 : 0
            subviews[i].place(at: CGPoint(x: bounds.minX + p.x + shift, y: bounds.minY + p.y), proposal: .unspecified)
        }
    }

    private func rows(_ width: CGFloat, _ sizes: [CGSize]) -> (points: [CGPoint], row: [Int], widths: [CGFloat], size: CGSize) {
        var points: [CGPoint] = [], row: [Int] = [], widths: [CGFloat] = [0]
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for s in sizes {
            if x > 0 && x + s.width > width { x = 0; y += rowH; rowH = 0; widths.append(0) }
            points.append(CGPoint(x: x, y: y))
            row.append(widths.count - 1)
            x += s.width
            rowH = max(rowH, s.height)
            widths[widths.count - 1] = x
        }
        return (points, row, widths, CGSize(width: widths.max() ?? 0, height: y + rowH))
    }
}
