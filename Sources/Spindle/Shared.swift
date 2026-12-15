import SwiftUI
import AppKit

// Shared by Spindle.app and the Spindle screen saver.

enum Pref {
    static let theme = "theme", size = "lyricSize", blur = "blurLines", glow = "wordGlow", tags = "chorusTags"
    static let finish = "vinylFinish", offset = "lyricOffset", onTop = "onTop"
}

enum Palette {
    static let names = ["Album", "Rose", "Aurora", "Ember", "Mono"]

    static func colors(_ name: String, tint: NSColor) -> (NSColor, NSColor) {
        func rgb(_ r: Double, _ g: Double, _ b: Double) -> NSColor { NSColor(deviceRed: r, green: g, blue: b, alpha: 1) }
        switch name {
        case "Rose": return (rgb(1, 0.45, 0.8), rgb(0.68, 0.48, 1))
        case "Aurora": return (rgb(0.45, 1, 0.8), rgb(0.4, 0.7, 1))
        case "Ember": return (rgb(1, 0.78, 0.35), rgb(1, 0.38, 0.4))
        case "Mono": return (.white, rgb(0.8, 0.8, 0.85))
        default:
            let t = tint.usingColorSpace(.deviceRGB) ?? tint
            return (t, NSColor(deviceHue: t.hueComponent, saturation: t.saturationComponent * 0.45, brightness: 1, alpha: 1))
        }
    }
}

extension TimelineSchedule where Self == PeriodicTimelineSchedule {
    /// A plain timer. Unlike `.animation`, it doesn't keep a display-link render loop running.
    static func every(_ interval: Double, while running: Bool) -> PeriodicTimelineSchedule {
        .periodic(from: .now, by: running ? interval : 3600)
    }
}

struct Backdrop: View {
    @Environment(Player.self) private var player

    var body: some View {
        ZStack {
            Color(white: 0.05)
            if let img = player.backdrop {
                Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    .scaleEffect(1.2).opacity(0.8)
                    .id(player.artVersion).transition(.opacity)
            }
            LinearGradient(colors: [.black.opacity(0.5), .black.opacity(0.62), .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
        }
        .animation(.easeInOut(duration: 1.2), value: player.artVersion)
        .clipped()
    }
}

// MARK: - Scrubber

struct Scrubber: View {
    @Environment(Player.self) private var player
    @State private var drag: Double?
    @State private var hover = false

    var body: some View {
        // Observed reads stay in body (closures below aren't tracked); `now` re-reads on seek/pause.
        let now = player.position(), playing = player.playing
        let dur = max(player.duration, 1), spans = player.chorusSpans, tint = Color(nsColor: player.tint)
        TimelineView(.every(0.5, while: player.animating && drag == nil)) { ctx in
            let pos = drag ?? (playing ? player.position(at: ctx.date) : now)
            HStack(spacing: 16) {
                Text(Self.time(pos)).frame(width: 46, alignment: .leading)
                GeometryReader { g in
                    let w = g.size.width, x = w * min(pos / dur, 1)
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.1))
                        ForEach(spans, id: \.lowerBound) { s in
                            Capsule().fill(.white.opacity(0.24))
                                .frame(width: max(3, w * (s.upperBound - s.lowerBound) / dur))
                                .offset(x: w * s.lowerBound / dur)
                        }
                        Capsule().fill(tint).frame(width: x)
                        Circle().fill(.white).frame(width: 13, height: 13)
                            .shadow(color: .black.opacity(0.4), radius: 3)
                            .offset(x: x - 6.5)
                            .scaleEffect(hover || drag != nil ? 1 : 0.8)
                    }
                    .frame(height: hover || drag != nil ? 6 : 4)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { drag = min(max($0.location.x / w, 0), 1) * dur }
                        .onEnded { _ in
                            if let d = drag { player.seek(d) }
                            drag = nil
                        })
                }
                Text(Self.time(player.duration)).frame(width: 46, alignment: .trailing)
            }
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .foregroundStyle(.white.opacity(0.7))
        }
        .opacity(player.hasTrack ? 1 : 0.35)
        .disabled(!player.hasTrack)
        .onHover { h in withAnimation(.snappy) { hover = h } }
    }

    static func time(_ t: Double) -> String {
        let s = Int(t.rounded(.down))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}
