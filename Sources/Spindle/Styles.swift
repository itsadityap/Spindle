import SwiftUI
import AppKit

struct StylesPane: View {
    @Environment(Player.self) private var player
    @Environment(Looks.self) private var looks
    @State private var previewOpen = true
    @State private var name = ""

    var body: some View {
        @Bindable var looks = looks
        let look = looks.look
        let ink = look.ink(tint: player.tint, shade: player.shade)
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                LivePreview(open: $previewOpen)

                section("Presets") { card { presets } }

                section("Style") {
                    card {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 5), spacing: 14) {
                            ForEach(Look.Layout.allCases, id: \.self) { l in
                                StyleTile(layout: l, selected: look.layout == l) { withAnimation(.snappy) { looks.look.layout = l } }
                            }
                        }
                        .padding(18)
                    }
                }

                if look.layout == .vinyl {
                    section("Record") {
                        card {
                            row("Colour", "Album colour tints a see-through record from the cover, like a collector's pressing") {
                                choice($looks.look.record)
                            }
                        }
                    }
                }

                section("Colours", trailing: ("Reset", resetColours)) {
                    card {
                        HStack(spacing: 12) {
                            ColorRow(title: "Sung", color: ink.sung) { setColour(\.sung, $0, ink) }
                            ColorRow(title: "Singing", color: ink.singing) { setColour(\.singing, $0, ink) }
                            ColorRow(title: "Upcoming", color: ink.upcoming) { setColour(\.upcoming, $0, ink) }
                        }
                        .padding(18)
                    }
                }

                section("Text") {
                    card {
                        slider("Size", $looks.look.size, 0.6...1.6, percent(look.size))
                        divider
                        slider("Line spacing", $looks.look.spacing, 0.6...1.8, percent(look.spacing))
                        divider
                        toggle("Capitals", "Poster-style uppercase lyrics", $looks.look.caps)
                        divider
                        row("Font") {
                            Segmented(selection: $looks.look.face, options: Look.Face.allCases.map { ($0, $0.title) }, size: 15) {
                                .system(size: 15, weight: .semibold, design: $0.design)
                            }
                        }
                    }
                }

                section("Moments") {
                    card {
                        toggle("Chorus takeover", "When the chorus comes back, the lyrics switch to one giant word at a time", $looks.look.takeover)
                        divider
                        toggle("Chorus tags", "A CHORUS label above each chorus", $looks.look.tags)
                    }
                }

                section("Background") {
                    card {
                        row("Behind the lyrics") { choice($looks.look.background) }
                        if look.hasPicture {
                            divider
                            row("Picture", look.picture == .whole ? "All of it, with colours from its edges around it"
                                                                  : "Cropped to fill the whole window") {
                                choice($looks.look.picture)
                            }
                            divider
                            slider("Blur", $looks.look.blur, 0...100, "\(Int(look.blur))px")
                        }
                        if look.hasPicture || look.background == .liquid {
                            divider
                            slider("Darken", sub: "Keeps the lyrics readable over bright pictures", $looks.look.darken, 0...0.9, percent(look.darken))
                        }
                    }
                }

                section("Effects") {
                    card {
                        toggle("Match album colours", "Picks the lyric colours, and a Colour or Gradient background, from the song's album cover",
                               $looks.look.matchAlbum)
                        divider
                        slider("Glow", $looks.look.glow, 0...1, percent(look.glow))
                        divider
                        slider("Animation speed", $looks.look.speed, 0.5...2, String(format: "%.1f×", look.speed))
                        divider
                        toggle("Blur distant lines", "Softens lines far from the one being sung", $looks.look.blurLines)
                        divider
                        row("Adlibs", "Echo chamber also throws each adlib behind the lyrics as giant outlined echoes") {
                            choice($looks.look.adlibs)
                        }
                        divider
                        row("Band shape", "The highlight behind the word being sung, in the Poster and Visual styles") {
                            choice($looks.look.band)
                        }
                    }
                }
            }
            .padding(.horizontal, 40).padding(.top, 12).padding(.bottom, 40)
            .frame(maxWidth: 940)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.never)
    }

    // MARK: Presets

    private var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }

    private var presets: some View {
        VStack(alignment: .leading, spacing: 18) {
            grid(Preset.builtIn)
            VStack(alignment: .leading, spacing: 4) {
                Text("My presets").font(.system(size: 16, weight: .semibold))
                Text("Save your current look to come back to it any time.").font(.system(size: 14)).foregroundStyle(.white.opacity(0.55))
            }
            if !looks.saved.isEmpty { grid(looks.saved, deletable: true) }
            HStack(spacing: 12) {
                TextField("Name this look", text: $name)
                    .textFieldStyle(.plain).font(.system(size: 15))
                    .padding(.horizontal, 16).frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.15)))
                    .onSubmit(saveLook)
                Button(action: saveLook) {
                    Text("Save current look").font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 20).frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(trimmedName.isEmpty ? 0.3 : 0.88)))
                }
                .buttonStyle(.plain)
                .disabled(trimmedName.isEmpty)
            }
        }
        .padding(18)
    }

    private func grid(_ items: [Preset], deletable: Bool = false) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 14) {
            ForEach(items) { p in
                PresetTile(preset: p, selected: looks.look == p.look) { withAnimation(.snappy) { looks.look = p.look } }
                    .contextMenu {
                        if deletable { Button("Delete “\(p.name)”", role: .destructive) { looks.saved.removeAll { $0.name == p.name } } }
                    }
            }
        }
    }

    private func saveLook() {
        guard !trimmedName.isEmpty else { return }
        looks.save(as: trimmedName)
        name = ""
    }

    // MARK: Colours

    private func resetColours() {
        let d = Look()
        var l = looks.look
        (l.sung, l.singing, l.upcoming, l.matchAlbum) = (d.sung, d.singing, d.upcoming, d.matchAlbum)
        looks.look = l
    }

    /// Editing one colour while they come from the album keeps the other two as shown.
    private func setColour(_ key: WritableKeyPath<Look, String>, _ hex: String, _ ink: Ink) {
        var l = looks.look
        if l.matchAlbum { (l.sung, l.singing, l.upcoming, l.matchAlbum) = (ink.sung.hex, ink.singing.hex, ink.upcoming.hex, false) }
        l[keyPath: key] = hex
        looks.look = l
    }

    // MARK: Building blocks

    private func section(_ title: String, trailing: (String, () -> Void)? = nil, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title.uppercased()).font(.system(size: 12, weight: .heavy)).tracking(1.6).foregroundStyle(.white.opacity(0.5))
                Spacer()
                if let trailing {
                    Button(trailing.0, action: trailing.1).buttonStyle(.plain)
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                }
            }
            .padding(.horizontal, 6)
            content()
        }
    }

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(white: 0.07).opacity(0.94)))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }

    private var divider: some View { Rectangle().fill(.white.opacity(0.07)).frame(height: 1) }

    private func titles(_ title: String, _ sub: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 15, weight: .medium))
            if let sub { Text(sub).font(.system(size: 13)).foregroundStyle(.white.opacity(0.5)) }
        }
    }

    private func row(_ title: String, _ sub: String? = nil, value: String? = nil, @ViewBuilder control: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                titles(title, sub)
                Spacer()
                if let value { Text(value).font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.8)) }
            }
            control()
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
    }

    private func toggle(_ title: String, _ sub: String, _ on: Binding<Bool>) -> some View {
        HStack {
            titles(title, sub)
            Spacer()
            Toggle(title, isOn: on).toggleStyle(.switch).labelsHidden()
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
    }

    private func slider(_ title: String, sub: String? = nil, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ label: String) -> some View {
        row(title, sub, value: label) { Slider(value: value, in: range).tint(.white) }
    }

    private func choice<T: Choice>(_ b: Binding<T>) -> some View {
        Segmented(selection: b, options: T.allCases.map { ($0, $0.title) }, size: 15)
    }

    private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }
}

// MARK: - Live preview

/// The real stage, small: the current song if it has synced lyrics, otherwise a looping demo.
private struct LivePreview: View {
    @Environment(Player.self) private var player
    @Environment(Looks.self) private var looks
    @Binding var open: Bool

    var body: some View {
        let synced: Bool = { if case .synced = player.lyrics { return true }; return false }()
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Text("SPINDLE / LIVE PREVIEW").font(.system(size: 13, weight: .medium, design: .monospaced)).tracking(2)
                    .foregroundStyle(.white.opacity(0.55))
                Spacer()
                Text(looks.look.layout.title).font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 14).frame(height: 32)
                    .background(Capsule().fill(.black.opacity(0.4)))
                Button { withAnimation(.snappy) { open.toggle() } } label: {
                    Image(systemName: "chevron.up").font(.system(size: 13, weight: .semibold))
                        .rotationEffect(.degrees(open ? 0 : 180))
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(.black.opacity(0.4)))
                        .overlay(Circle().strokeBorder(.white.opacity(0.12)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(open ? "Hide preview" : "Show preview")
            }
            if open {
                Stage(scale: 0.55, demo: synced ? nil : LyricsDemo.lines)
                    .environment(\.demoClock, synced ? nil : LyricsDemo.clock(running: player.visible))
                    .frame(height: 300)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                PreviewProgress(synced: synced)
            }
        }
        .padding(24)
        .background(Backdrop())
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.1)))
    }
}

private struct PreviewProgress: View {
    @Environment(Player.self) private var player
    @Environment(Looks.self) private var looks
    let synced: Bool

    var body: some View {
        let tint = looks.look.ink(tint: player.tint, shade: player.shade).singing.color
        let now = player.position(), dur = synced ? max(player.duration, 1) : LyricsDemo.length
        TimelineView(.every(0.5, while: player.visible && (player.playing || !synced))) { ctx in
            let pos = synced ? (player.playing ? player.position(at: ctx.date) : now) : LyricsDemo.time(ctx.date)
            VStack(spacing: 10) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.12))
                        Capsule().fill(tint).frame(width: g.size.width * min(pos / dur, 1))
                    }
                }
                .frame(height: 4)
                HStack {
                    Text(Scrubber.time(pos))
                    Spacer()
                    Text(Scrubber.time(dur))
                }
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.6))
            }
        }
    }
}

/// Original sample lyrics for the preview, with a chorus that comes back and an adlib.
enum LyricsDemo {
    static let lines: [LyricLine] = {
        let chorus = ["Streetlights humming out of tune", "I don't wanna fall asleep", "Hold the night (hold it)"]
        let texts = chorus + ["Spin it one more time for me"] + chorus
        var lines = texts.enumerated().map { i, t in
            LyricLine(start: 0.6 + Double(i) * 2.8, end: 0.6 + Double(i) * 2.8 + 2.4, text: t)
        }
        for i in lines.indices { lines[i].words = Lyrics.estimateWords(lines[i]) }
        return Lyrics.finalize(lines)
    }()
    static let length = (lines.last?.end ?? 10) + 1.4

    static func time(_ d: Date) -> Double { d.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: length) }
    static func clock(running: Bool) -> LyricClock { LyricClock(time: time, running: running) }
}

// MARK: - Tiles

private struct PresetTile: View {
    @Environment(Player.self) private var player
    let preset: Preset
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let look = preset.look
        let ink = look.ink(tint: player.tint, shade: player.shade)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                SampleLine(style: LyricStyle(look: look, ink: ink, size: 24, forceBand: true))
                    .padding(.horizontal, 18)
                    .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
                    .background(TileBackground(look: look, ink: ink))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(preset.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                    Text("\(look.layout.title) · \(look.background.title.lowercased())")
                        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.5))
                }
                .padding(.horizontal, 6)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.black.opacity(0.4)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(selected ? 0.75 : 0.08), lineWidth: selected ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// "don't wanna fall", mid-song: one word sung, one being sung, one to come.
private struct SampleLine: View {
    let style: LyricStyle
    private static let line = LyricLine(start: 0, end: 3, text: "don't wanna fall", words: [
        Word(text: "don't ", start: 0, end: 1), Word(text: "wanna ", start: 1, end: 2), Word(text: "fall", start: 2, end: 3),
    ])

    var body: some View {
        Words(line: Self.line, style: style, size: style.size)
            .overlay(alignment: .topLeading) { Words(line: Self.line, style: style, size: style.size, pos: 2) }
            .textCase(style.look.caps ? .uppercase : nil)
    }
}

private struct TileBackground: View {
    @Environment(Player.self) private var player
    let look: Look
    let ink: Ink

    var body: some View {
        switch look.background {
        case .black: Color.black
        case .colour: ink.back1.color
        case .gradient, .liquid:
            LinearGradient(colors: [ink.back1.color, ink.back2.color], startPoint: .leading, endPoint: .trailing)
        case .albumArt, .artistPhoto:
            ZStack {
                Color.clear.overlay {
                    if let a = player.artwork { Image(nsImage: a).resizable().aspectRatio(contentMode: .fill).blur(radius: 14) }
                }
                Color.black.opacity(look.darken)
            }
            .clipped()
        }
    }
}

private struct StyleTile: View {
    let layout: Look.Layout
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 14) {
                StyleThumb(layout: layout).frame(height: 70)
                Text(layout.title).font(.system(size: 14, weight: .semibold))
            }
            .frame(maxWidth: .infinity).padding(.vertical, 18)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(selected ? Color.white.opacity(0.08) : Color.black.opacity(0.4)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(selected ? 0.7 : 0.08), lineWidth: selected ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A sketch of each style: grey bars for lines, a bright one for the line being sung.
private struct StyleThumb: View {
    let layout: Look.Layout
    private let dim = Color.white.opacity(0.2), mid = Color.white.opacity(0.32), hi = Color(white: 0.95)

    var body: some View {
        switch layout {
        case .poster:
            VStack(alignment: .leading, spacing: 3) { bar(54, 16, mid); bar(36, 14, mid); bar(70, 18, hi); bar(48, 16, dim) }
        case .classic:
            VStack(spacing: 5) { bar(64, 4, dim); bar(84, 5, dim); bar(108, 9, hi); bar(84, 5, dim); bar(64, 4, dim) }
        case .ship:
            VStack(spacing: 6) { bar(48, 3, dim); bar(70, 4, dim); bar(100, 9, hi); bar(84, 5, dim); bar(66, 4, dim) }
        case .fisheye:
            VStack(spacing: 5) { bar(70, 5, dim); bar(84, 6, dim); bar(120, 14, hi); bar(84, 6, dim); bar(70, 5, dim) }
        case .visual:
            VStack(spacing: 10) {
                bar(100, 5, dim)
                HStack(spacing: 6) {
                    bar(48, 9, mid); bar(32, 9, hi)
                    Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(hi)
                }
                bar(90, 5, dim)
            }
        case .terminal:
            VStack(alignment: .leading, spacing: 6) {
                bar(110, 5, dim); bar(66, 4, dim); bar(84, 4, dim); bar(48, 4, dim)
                HStack(spacing: 5) { bar(56, 7, mid); Circle().fill(hi).frame(width: 6, height: 6) }
            }
        case .typewriter:
            VStack(alignment: .leading, spacing: 10) {
                bar(96, 5, dim)
                HStack(spacing: 4) { bar(56, 10, mid); bar(3, 12, hi) }
            }
        case .stack:
            VStack(spacing: 4) { bar(40, 4, dim); bar(60, 5, dim); bar(80, 6, dim); bar(116, 11, hi) }
        case .vinyl:
            HStack(spacing: 10) {
                ZStack(alignment: .leading) {
                    Circle().fill(Color(white: 0.3)).frame(width: 48, height: 48).offset(x: 16)
                    RoundedRectangle(cornerRadius: 5).fill(Color(white: 0.36)).frame(width: 48, height: 48)
                }
                .padding(.trailing, 16)
                VStack(alignment: .leading, spacing: 6) { bar(40, 4, dim); bar(60, 8, hi); bar(44, 4, dim) }
            }
        }
    }

    private func bar(_ w: CGFloat, _ h: CGFloat, _ c: Color) -> some View {
        RoundedRectangle(cornerRadius: h / 2.5, style: .continuous).fill(c).frame(width: w, height: h)
    }
}

/// A colour well, plus its hex code to read or type.
private struct ColorRow: View {
    let title: String
    let color: NSColor
    let set: (String) -> Void
    @State private var text = ""

    var body: some View {
        HStack(spacing: 12) {
            ColorPicker(title, selection: Binding(get: { color.color }, set: { set(NSColor($0).hex) }), supportsOpacity: false)
                .labelsHidden()
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13)).foregroundStyle(.white.opacity(0.55))
                TextField("Hex", text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .onSubmit(commit)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black.opacity(0.35)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.06)))
        .onAppear { text = "#" + color.hex }
        .onChange(of: color.hex) { _, h in text = "#" + h }
    }

    private func commit() {
        let h = text.uppercased().filter(\.isHexDigit)
        if h.count == 6 { set(h) }
        text = "#" + (h.count == 6 ? h : color.hex)
    }
}
