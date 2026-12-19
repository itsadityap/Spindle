import SwiftUI
import AppKit
import CoreImage

// Shared by Spindle.app and the Spindle screen saver.

enum Pref {
    static let look = "look", myLooks = "myLooks", offset = "lyricOffset", onTop = "onTop"
}

extension TimelineSchedule where Self == PeriodicTimelineSchedule {
    /// A plain timer. Unlike `.animation`, it doesn't keep a display-link render loop running.
    static func every(_ interval: Double, while running: Bool) -> PeriodicTimelineSchedule {
        .periodic(from: .now, by: running ? interval : 3600)
    }
}

/// What's behind the lyrics: a colour, a gradient, a (blurred) picture or moving liquid colour.
struct Backdrop: View {
    @Environment(Player.self) private var player
    @Environment(Looks.self) private var looks

    var body: some View {
        let look = looks.look
        let ink = look.ink(tint: player.tint, shade: player.shade)
        ZStack {
            Color.black
            switch look.background {
            case .black: EmptyView()
            case .colour: ink.back1.color
            case .gradient: LinearGradient(colors: [ink.back1.color, ink.back2.color], startPoint: .topLeading, endPoint: .bottomTrailing)
            case .albumArt: PictureBackdrop(image: player.artwork, key: "\(player.artVersion)", look: look)
            case .artistPhoto:
                PictureBackdrop(image: player.artistPhoto ?? player.artwork, key: "\(player.artVersion)|\(player.artistVersion)", look: look)
                    .task(id: player.trackKey) { await player.loadArtistPhoto() }
            case .liquid: Liquid(colors: [ink.singing, ink.sung, ink.upcoming, ink.back1], base: ink.back2)
            }
            if look.hasPicture || look.background == .liquid { Color.black.opacity(look.darken) }
        }
        .animation(.easeInOut(duration: 0.8), value: look.background)
        .clipped()
    }
}

private struct PictureBackdrop: View {
    let image: NSImage?
    let key: String
    let look: Look
    @State private var fill: NSImage?
    @State private var whole: NSImage?

    var body: some View {
        ZStack {
            // Color.clear owns the size; the pictures overflow it and are clipped.
            Color.clear.overlay {
                if let fill { Image(nsImage: fill).resizable().interpolation(.high).aspectRatio(contentMode: .fill) }
            }
            if look.picture == .whole, let whole {
                Image(nsImage: whole).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .shadow(color: .black.opacity(0.4), radius: 30)
            }
        }
        .clipped()
        .task(id: "\(key)|\(Int(look.blur))|\(look.picture)") {
            guard let image else { fill = nil; whole = nil; return }
            // "Whole picture" surrounds the picture with a heavily blurred copy: the colours from its edges.
            fill = Blur.image(image, radius: look.picture == .fill ? look.blur : look.blur + 60)
            whole = look.picture == .whole ? Blur.image(image, radius: look.blur) : nil
        }
    }
}

/// Soft blobs of colour drifting around. Drawn with gradients (no blur filter), and only while playing.
private struct Liquid: View {
    @Environment(Player.self) private var player
    let colors: [NSColor]
    let base: NSColor

    var body: some View {
        TimelineView(.every(1 / 20, while: player.animating)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate * 0.15
            Canvas { g, size in
                g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(base.color))
                let r = max(size.width, size.height) * 0.55
                for (i, c) in colors.enumerated() {
                    let k = Double(i)
                    let fx: Double = 0.5 + 0.4 * sin(t * (1 + 0.3 * k) + k * 1.7)
                    let fy: Double = 0.5 + 0.4 * cos(t * (0.8 + 0.25 * k) + k * 2.3)
                    let p = CGPoint(x: size.width * fx, y: size.height * fy)
                    g.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)),
                           with: .radialGradient(Gradient(colors: [c.color.opacity(0.7), c.color.opacity(0)]),
                                                 center: p, startRadius: 0, endRadius: r))
                }
            }
        }
    }
}

enum Blur {
    static let ci = CIContext()

    /// Blurs at a 512 px working size, once per change; `radius` is in points of a ~1300 pt wide window.
    static func image(_ img: NSImage, radius: Double) -> NSImage? {
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return img }
        let src = CIImage(cgImage: cg)
        let scaled = src.applyingFilter("CILanczosScaleTransform",
                                        parameters: [kCIInputScaleKey: 512 / max(src.extent.width, src.extent.height), kCIInputAspectRatioKey: 1])
        let ext = scaled.extent.integral
        let r = radius * 512 / 1300
        let out = r < 0.5 ? scaled : scaled.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: r]).cropped(to: ext)
        guard let result = ci.createCGImage(out, from: ext) else { return nil }
        return NSImage(cgImage: result, size: ext.size)
    }
}

// MARK: - Scrubber

struct Scrubber: View {
    @Environment(Player.self) private var player
    @Environment(Looks.self) private var looks
    @State private var drag: Double?
    @State private var hover = false

    var body: some View {
        // Observed reads stay in body (closures below aren't tracked); `now` re-reads on seek/pause.
        let now = player.position(), playing = player.playing
        let dur = max(player.duration, 1), spans = player.chorusSpans, tint = looks.look.ink(tint: player.tint, shade: player.shade).singing.color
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
