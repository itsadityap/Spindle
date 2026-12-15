import SwiftUI
import AppKit

struct LyricStyle {
    var size: CGFloat
    var blur: Bool
    var glow: Bool
    var tags: Bool
    var from: NSColor
    var to: NSColor

    /// Highlight colour for a word at fraction `t` across its line.
    func color(_ t: Double) -> NSColor { from.blended(withFraction: t, of: to) ?? from }
}

struct LyricsPane: View {
    @Environment(Player.self) private var player
    @AppStorage(Pref.size) private var size = 38.0
    @AppStorage(Pref.blur) private var blur = true
    @AppStorage(Pref.glow) private var glow = true
    @AppStorage(Pref.tags) private var tags = true
    @AppStorage(Pref.theme) private var theme = "Album"

    var body: some View {
        let colors = Palette.colors(theme, tint: player.tint)
        let style = LyricStyle(size: size, blur: blur, glow: glow, tags: tags, from: colors.0, to: colors.1)
        Group {
            switch player.lyrics {
            case .idle:
                Notice(icon: "play.circle", text: player.status ?? "Play something on YouTube Music", sub: "Spindle follows whatever your Mac is playing.")
            case .loading:
                Notice(icon: "text.magnifyingglass", text: "Finding lyrics…", sub: nil)
            case .missing:
                Notice(icon: "text.badge.xmark", text: "No lyrics for this one", sub: "Enjoy the groove.")
            case .plain(let lines):
                PlainLyrics(lines: lines, style: style)
            case .synced(let lines):
                SyncedLyrics(lines: lines, style: style).id(player.trackKey)
            }
        }
        .transition(.opacity)
        .animation(.easeInOut(duration: 0.35), value: player.trackKey)
    }
}

private struct Notice: View {
    let icon: String
    let text: String
    let sub: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon).font(.system(size: 34, weight: .light)).foregroundStyle(.white.opacity(0.35))
            Text(text).font(.system(size: 30, weight: .bold)).foregroundStyle(.white.opacity(0.75))
            if let sub { Text(sub).font(.system(size: 15)).foregroundStyle(.white.opacity(0.4)) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.trailing, 48)
    }
}

private struct PlainLyrics: View {
    let lines: [String]
    let style: LyricStyle

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: style.size * 0.35) {
                Text("NOT SYNCED").font(.system(size: 11, weight: .heavy)).tracking(1.5).foregroundStyle(.white.opacity(0.4))
                ForEach(lines.indices, id: \.self) { i in
                    Text(lines[i]).font(.system(size: style.size * 0.8, weight: .bold)).foregroundStyle(.white.opacity(0.78))
                }
            }
            .padding(.vertical, 80)
            .padding(.trailing, 48)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .mask(EdgeFade())
    }
}

struct SyncedLyrics: View {
    @Environment(Player.self) private var player
    @AppStorage(Pref.offset) private var offset = 0.0
    let lines: [LyricLine]
    let style: LyricStyle
    @State private var current = -1

    var body: some View {
        GeometryReader { g in
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(lines) { line in
                            LineView(line: line, current: current, style: style, offset: offset)
                                .id(line.id)
                                .contentShape(Rectangle())
                                .onTapGesture { if !line.isGap { player.seek(line.start - offset + 0.05) } }
                        }
                    }
                    .padding(.vertical, g.size.height * 0.45)
                    .padding(.trailing, 48)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never)
                .mask(EdgeFade())
                .onChange(of: current) { _, c in
                    withAnimation(.spring(response: 0.6, dampingFraction: 0.86)) {
                        proxy.scrollTo(max(c, 0), anchor: UnitPoint(x: 0, y: 0.42))
                    }
                }
            }
        }
        // Wake only when the next line is due (≤ 4 Hz otherwise); the active line animates itself.
        .task {
            while !Task.isCancelled {
                guard player.visible else { try? await Task.sleep(for: .seconds(0.5)); continue }
                let pos = player.position() + offset
                let idx = lines.lastIndex { $0.start <= pos } ?? -1
                if idx != current { current = idx }
                let due = idx + 1 < lines.count ? lines[idx + 1].start - pos : 1
                try? await Task.sleep(for: .seconds(min(max(due, 0.02), 0.25)))
            }
        }
    }
}

private struct EdgeFade: View {
    var body: some View {
        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.14),
                               .init(color: .black, location: 0.84), .init(color: .clear, location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }
}

struct LineView: View {
    let line: LyricLine
    let current: Int
    let style: LyricStyle
    let offset: Double

    var body: some View {
        let d = line.id - current
        let active = d == 0
        Group {
            if line.isGap {
                GapDots(line: line, active: active, style: style, offset: offset)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    if style.tags && line.chorusStart { ChorusTag(color: Color(nsColor: style.from)) }
                    if active {
                        // Static dim text owns the layout; the per-frame highlight lives in an overlay,
                        // which keeps its updates from re-laying out the whole lyric list.
                        Words(line: line, style: style, pos: nil, dim: true)
                            .overlay(alignment: .topLeading) { ActiveWords(line: line, style: style, offset: offset) }
                    } else {
                        Words(line: line, style: style, pos: nil)
                    }
                }
                .scaleEffect(active ? 1 : 0.95, anchor: .leading)
                .opacity(active ? 1 : d < 0 ? 0.36 : max(0.14, 0.5 - 0.07 * Double(d - 1)))
                .blur(radius: style.blur && abs(d) > 1 ? min(Double(abs(d) - 1) * 1.3, 5) : 0)
                .padding(.vertical, style.size * 0.2)
            }
        }
        .animation(.spring(response: 0.55, dampingFraction: 0.82).delay(d > 0 ? min(Double(d), 6) * 0.035 : 0), value: current)
    }

}

/// Only the active line observes the player and redraws per frame.
private struct ActiveWords: View {
    @Environment(Player.self) private var player
    let line: LyricLine
    let style: LyricStyle
    let offset: Double

    var body: some View {
        TimelineView(.every(1 / 30, while: player.animating)) { ctx in
            Words(line: line, style: style, pos: player.position(at: ctx.date) + offset)
        }
    }
}

private struct Words: View {
    let line: LyricLine
    let style: LyricStyle
    let pos: Double?
    var dim = false

    var body: some View {
        Flow {
            ForEach(line.words.indices, id: \.self) { i in
                WordView(word: line.words[i], pos: pos, chorus: line.chorus, style: style,
                         hue: line.words.count > 1 ? Double(i) / Double(line.words.count - 1) : 0, dim: dim)
            }
        }
    }
}

struct WordView: View {
    let word: Word
    let pos: Double?
    let chorus: Bool
    let style: LyricStyle
    let hue: Double
    var dim = false

    var body: some View {
        let text = Text(word.text).font(.system(size: style.size, weight: .bold))
        let vivid = style.color(hue)
        if let pos {
            let fill = min(max((pos - word.start) / max(word.end - word.start, 0.05), 0), 1)
            let after = min(max((pos - word.end) / 0.45, 0), 1)  // eases sung words from vivid to soft
            let soft = Color(nsColor: vivid.blended(withFraction: 0.55, of: .white) ?? vivid)
            // Drawn over the dim base text. Only the word being sung carries mask/glow layers.
            ZStack {
                text.hidden()
                if style.glow && fill > 0 && after < 1 {
                    text.foregroundStyle(Color(nsColor: vivid))
                        .blur(radius: style.size * 0.22)
                        .opacity((chorus ? 1 : 0.8) * (1 - after))
                }
                if fill > 0 && after < 1 {
                    text.foregroundStyle(Color(nsColor: vivid))
                        .mask(LinearGradient(stops: [.init(color: .black, location: fill * 1.35 - 0.35),
                                                     .init(color: .clear, location: fill * 1.35)],
                                             startPoint: .leading, endPoint: .trailing))
                }
                if after > 0 { text.foregroundStyle(soft).opacity(after) }
            }
        } else if dim {
            text.foregroundStyle(.white.opacity(0.3))
        } else {
            text.foregroundStyle(chorus ? Color(nsColor: vivid.blended(withFraction: 0.45, of: .white) ?? vivid) : .white)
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
    @Environment(Player.self) private var player
    let line: LyricLine
    let active: Bool
    let style: LyricStyle
    let offset: Double

    var body: some View {
        TimelineView(.every(1 / 30, while: active && player.animating)) { ctx in
            let p = min(max((player.position(at: ctx.date) + offset - line.start) / max(line.end - line.start, 0.1), 0), 1)
            let breathe = 1 + 0.1 * sin(ctx.date.timeIntervalSinceReferenceDate * 2.6)
            HStack(spacing: style.size * 0.3) {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(.white.opacity(0.22 + 0.78 * min(max(p * 3 - Double(i), 0), 1)))
                        .frame(width: style.size * 0.32, height: style.size * 0.32)
                }
            }
            .scaleEffect(active ? breathe * (p > 0.9 ? 1 - (p - 0.9) * 4 : 1) : 0.4, anchor: .leading)
        }
        .frame(height: active ? style.size * 1.6 : 0, alignment: .leading)
        .opacity(active ? 1 : 0)
        .clipped()
    }
}

/// Wrapping word layout so each word can carry its own karaoke fill. Word sizes are cached:
/// the active line re-lays out every frame but its words never change size.
struct Flow: Layout {
    func makeCache(subviews: Subviews) -> [CGSize] { subviews.map { $0.sizeThatFits(.unspecified) } }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) -> CGSize {
        rows(proposal.width ?? .infinity, cache).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGSize]) {
        for (i, p) in rows(bounds.width, cache).points.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified)
        }
    }

    private func rows(_ width: CGFloat, _ sizes: [CGSize]) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for s in sizes {
            if x > 0 && x + s.width > width { x = 0; y += rowH; rowH = 0 }
            points.append(CGPoint(x: x, y: y))
            x += s.width
            rowH = max(rowH, s.height)
            maxX = max(maxX, x)
        }
        return (points, CGSize(width: maxX, height: y + rowH))
    }
}
