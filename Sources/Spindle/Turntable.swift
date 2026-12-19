import SwiftUI
import AppKit

/// Album cover with a vinyl record sliding out from behind it and a tonearm that tracks song progress.
struct Turntable: View {
    @Environment(Player.self) private var player
    @Environment(Looks.self) private var looks
    @State private var disc: CGImage?

    var body: some View {
        // Read observed state here: reads inside GeometryReader's closure aren't tracked.
        let on = player.playing && player.hasTrack
        let visible = player.visible
        let art = player.artwork, version = player.artVersion
        let discImage = disc
        let finish = looks.look.record
        let renderKey = "\(version)|\(finish)|\(player.trackKey)"
        GeometryReader { g in
            let pad: CGFloat = 44
            let s = max(140, min((g.size.width - pad * 1.4) / 2.1, g.size.height * 0.68))
            let r = s * 0.48
            let cx = pad + s / 2, cy = g.size.height / 2
            let pivot = CGPoint(x: cx + s * 0.56 + r * 0.95, y: cy - r * 0.95)

            ZStack(alignment: .topLeading) {
                ZStack {
                    Circle().fill(.black.opacity(0.55)).blur(radius: 22).offset(y: 14)
                    SpinningDisc(image: discImage, spinning: on && visible)
                    // Static light sheen: stays put while the grooves turn underneath.
                    Circle()
                        .fill(AngularGradient(colors: [.clear, .white.opacity(0.13), .clear, .clear, .white.opacity(0.09), .clear, .clear],
                                              center: .center, angle: .degrees(20)))
                }
                .frame(width: r * 2, height: r * 2)
                .position(x: cx + (on ? s * 0.56 : s * 0.36), y: cy)

                ZStack {
                    Artwork(image: art, radius: 6)
                        .id(version)
                        .transition(.opacity)
                }
                .frame(width: s, height: s)
                .shadow(color: .black.opacity(0.55), radius: 30, y: 18)
                .position(x: cx, y: cy)

                TimelineView(.periodic(from: .now, by: 2)) { ctx in
                    let p = player.duration > 0 ? player.position(at: ctx.date) / player.duration : 0
                    Tonearm(r: r)
                        .rotationEffect(.degrees(on ? 6 + 20 * p : -14))
                        .animation(.spring(response: 1.1, dampingFraction: 0.75), value: on)
                }
                .frame(width: r * 3, height: r * 3)
                .position(pivot)
                .allowsHitTesting(false)
            }
            .animation(.spring(response: 0.9, dampingFraction: 0.8), value: on)
            .animation(.easeInOut(duration: 0.6), value: version)
            .task(id: "\(renderKey)|\(Int(r / 24))") {
                disc = renderDisc(diameter: r * 2)
            }
        }
    }

    @MainActor private func renderDisc(diameter: CGFloat) -> CGImage? {
        let finish = looks.look.record
        let label = player.hasTrack ? "\(player.title) · \(player.artist) · ".uppercased() : "SPINDLE · NOW PLAYING · "
        let r = ImageRenderer(content: VinylDisc(art: player.artwork, tint: Color(nsColor: player.tint),
                                                 finish: finish, label: label, size: diameter))
        r.scale = NSScreen.main?.backingScaleFactor ?? 2
        return r.cgImage
    }
}

struct Artwork: View {
    let image: NSImage?
    var radius: CGFloat = 6

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(colors: [Color(white: 0.22), Color(white: 0.1)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    GeometryReader { g in
                        Image(systemName: "music.note")
                            .font(.system(size: g.size.width * 0.32, weight: .light))
                            .foregroundStyle(.white.opacity(0.25))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// Drawn once per track into a bitmap, then rotated by Core Animation (no per-frame SwiftUI work).
struct VinylDisc: View {
    let art: NSImage?
    let tint: Color
    let finish: Look.Record
    let label: String
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(finish == .black ? Color(white: 0.05) : .black.opacity(finish == .clear ? 0.2 : 0.62))
            if finish != .black { Circle().fill(tint.opacity(finish == .clear ? 0.32 : 0.5)) }
            ForEach(0..<34, id: \.self) { i in
                Circle()
                    .inset(by: size * (0.025 + Double(i) * 0.0085))
                    .stroke(.white.opacity(i % 6 == 0 ? 0.16 : 0.055), lineWidth: max(0.5, size * 0.0016))
            }
            Circle().strokeBorder(.white.opacity(0.2), lineWidth: size * 0.006)
            Group {
                if let art { Image(nsImage: art).resizable().aspectRatio(contentMode: .fill) } else { tint }
            }
            .frame(width: size * 0.37, height: size * 0.37)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(.black.opacity(0.35), lineWidth: size * 0.005))
            CurvedText(text: label, radius: size * 0.152, fontSize: size * 0.024)
            Circle().fill(.black.opacity(0.85)).frame(width: size * 0.024)
            Circle().fill(Color(white: 0.75)).frame(width: size * 0.01)
        }
        .frame(width: size, height: size)
    }
}

struct CurvedText: View {
    let text: String
    let radius: CGFloat
    let fontSize: CGFloat

    var body: some View {
        let step = Double(fontSize * 0.7 / radius)
        let chars = Array(text.prefix(Int(2 * Double.pi * 0.62 / step)))
        let start = Double.pi / 2 - step * Double(chars.count) / 2
        ZStack {
            ForEach(chars.indices, id: \.self) { i in
                Text(String(chars[i]))
                    .font(.system(size: fontSize, weight: .bold))
                    .foregroundStyle(.white.opacity(0.92))
                    .offset(y: -radius)
                    .rotationEffect(.radians(start + Double(i) * step))
            }
        }
        .shadow(color: .black.opacity(0.7), radius: 2)
    }
}

/// Canvas centred on the pivot; the arm points straight down and the caller rotates it.
struct Tonearm: View {
    let r: CGFloat

    var body: some View {
        Canvas { ctx, size in
            ctx.translateBy(x: size.width / 2, y: size.height / 2)
            let len = r * 1.35
            let metal = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [Color(white: 0.85), Color(white: 0.5)]),
                startPoint: CGPoint(x: -r * 0.03, y: 0), endPoint: CGPoint(x: r * 0.03, y: 0))

            // Counterweight
            ctx.fill(Path(roundedRect: CGRect(x: -r * 0.075, y: -r * 0.36, width: r * 0.15, height: r * 0.2), cornerRadius: r * 0.03),
                     with: .color(Color(white: 0.42)))
            // Tube, with a slight bend toward the record near the head
            var tube = Path()
            tube.move(to: CGPoint(x: 0, y: -r * 0.18))
            tube.addLine(to: CGPoint(x: 0, y: len * 0.84))
            tube.addLine(to: CGPoint(x: -r * 0.05, y: len * 0.95))
            ctx.stroke(tube, with: metal, style: StrokeStyle(lineWidth: r * 0.032, lineCap: .round, lineJoin: .round))
            // Headshell
            var head = ctx
            head.translateBy(x: -r * 0.05, y: len * 0.97)
            head.rotate(by: .degrees(14))
            head.fill(Path(roundedRect: CGRect(x: -r * 0.045, y: -r * 0.05, width: r * 0.09, height: r * 0.15), cornerRadius: r * 0.018),
                      with: .color(Color(white: 0.28)))
            head.fill(Path(ellipseIn: CGRect(x: -r * 0.012, y: r * 0.085, width: r * 0.024, height: r * 0.024)), with: .color(Color(white: 0.85)))
            // Pivot base
            ctx.fill(Path(ellipseIn: CGRect(x: -r * 0.15, y: -r * 0.15, width: r * 0.3, height: r * 0.3)),
                     with: .radialGradient(Gradient(colors: [Color(white: 0.32), Color(white: 0.14)]), center: .zero, startRadius: 0, endRadius: r * 0.15))
            ctx.stroke(Path(ellipseIn: CGRect(x: -r * 0.15, y: -r * 0.15, width: r * 0.3, height: r * 0.3)), with: .color(.white.opacity(0.12)), lineWidth: 1)
            ctx.fill(Path(ellipseIn: CGRect(x: -r * 0.05, y: -r * 0.05, width: r * 0.1, height: r * 0.1)), with: .color(Color(white: 0.7)))
        }
        .shadow(color: .black.opacity(0.5), radius: 8, x: 3, y: 6)
    }
}

/// A layer-backed view whose rotation runs in the window server: zero CPU while spinning.
struct SpinningDisc: NSViewRepresentable {
    let image: CGImage?
    let spinning: Bool

    func makeNSView(context: Context) -> DiscView { DiscView() }
    func updateNSView(_ v: DiscView, context: Context) { v.update(image: image, spinning: spinning) }
}

final class DiscView: NSView {
    private let disc = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(disc)
        disc.contentsGravity = .resizeAspect
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = -2 * Double.pi
        spin.duration = 1.8 // 33⅓ rpm
        spin.repeatCount = .infinity
        spin.isRemovedOnCompletion = false
        spin.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
        disc.add(spin, forKey: "spin")
        disc.speed = 0
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        disc.bounds = bounds
        disc.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    func update(image: CGImage?, spinning: Bool) {
        if disc.contents as AnyObject? !== image {
            // No implicit crossfade: at speed 0 (paused) it would freeze on the old image.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            disc.contents = image
            CATransaction.commit()
        }
        if spinning, disc.speed == 0 {
            let paused = disc.timeOffset
            disc.speed = 1
            disc.timeOffset = 0
            disc.beginTime = 0
            disc.beginTime = disc.convertTime(CACurrentMediaTime(), from: nil) - paused
        } else if !spinning, disc.speed != 0 {
            let t = disc.convertTime(CACurrentMediaTime(), from: nil)
            disc.speed = 0
            disc.timeOffset = t
        }
    }
}
