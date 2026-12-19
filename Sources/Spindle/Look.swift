import SwiftUI
import AppKit
import Observation

// Shared by Spindle.app and the Spindle screen saver.

/// A choice on the Styles tab. Titles come from the raw value unless `Look.titles` names them.
protocol Choice: RawRepresentable<String>, CaseIterable, Codable, Hashable {}
extension Choice { var title: String { Look.titles[rawValue] ?? rawValue.capitalized } }

/// Everything on the Styles tab, stored as one JSON value: presets, "My presets" and the screen saver use the same shape.
struct Look: Codable, Equatable {
    enum Layout: String, Choice { case poster, classic, ship, fisheye, visual, terminal, typewriter, stack, vinyl }
    enum Record: String, Choice { case black, tinted, clear }
    enum Face: String, Choice { case rounded, sans, serif, mono }
    enum Background: String, Choice { case black, colour, gradient, albumArt, artistPhoto, liquid }
    enum Picture: String, Choice { case whole, fill }
    enum Adlibs: String, Choice { case inline, echo }
    enum Band: String, Choice { case slanted, straight, pill, underline }

    var layout = Layout.vinyl
    var record = Record.tinted
    var sung = "FFD1F0", singing = "FF5CC8", upcoming = "7A5A8C"
    var size = 1.0, spacing = 1.0
    var caps = false
    var face = Face.sans
    var takeover = false
    var tags = true
    var background = Background.albumArt
    var picture = Picture.fill
    var blur = 60.0, darken = 0.6
    var matchAlbum = true
    var glow = 0.6, speed = 1.0
    var blurLines = true
    var adlibs = Adlibs.inline
    var band = Band.slanted

    static let titles = ["ship": "Ship (3D)", "tinted": "Album colour", "albumArt": "Album art", "artistPhoto": "Artist photo",
                         "liquid": "Liquid colour", "whole": "Whole picture", "fill": "Fill the window",
                         "inline": "In the line", "echo": "Echo chamber"]

    var hasPicture: Bool { background == .albumArt || background == .artistPhoto }

    /// Decodes a stored look, taking defaults for any field it lacks (older versions, older presets).
    static func fill(_ json: Any?) -> Look? {
        guard let stored = json as? [String: Any],
              var base = (try? JSONEncoder().encode(Look())).flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any]
        else { return nil }
        base.merge(stored) { $1 }
        return (try? JSONSerialization.data(withJSONObject: base)).flatMap { try? JSONDecoder().decode(Look.self, from: $0) }
    }

    static var stored: Look {
        let d = UserDefaults.standard
        if let data = d.data(forKey: Pref.look) { return fill(try? JSONSerialization.jsonObject(with: data)) ?? Look() }
        // First run after the Styles rework: carry over the old settings.
        var l = Look()
        if let f = d.string(forKey: "vinylFinish"), let r = Record(rawValue: f.lowercased()) { l.record = r }
        if let s = d.object(forKey: "lyricSize") as? Double { l.size = s / 38 }
        if d.object(forKey: "wordGlow") as? Bool == false { l.glow = 0 }
        if d.object(forKey: "blurLines") as? Bool == false { l.blurLines = false }
        if d.object(forKey: "chorusTags") as? Bool == false { l.tags = false }
        return l
    }

    /// Lyric and background colours, from the album cover or from the chosen colours.
    func ink(tint: NSColor, shade: NSColor) -> Ink {
        let t = tint.usingColorSpace(.deviceRGB) ?? tint
        let i = matchAlbum
            ? Ink(sung: t.blended(withFraction: 0.65, of: .white) ?? t, singing: t,
                  upcoming: NSColor(deviceHue: t.hueComponent, saturation: t.saturationComponent * 0.35, brightness: 0.62, alpha: 1))
            : Ink(sung: NSColor(hex: sung), singing: NSColor(hex: singing), upcoming: NSColor(hex: upcoming))
        func dark(_ c: NSColor, _ b: CGFloat) -> NSColor {
            let c = c.usingColorSpace(.deviceRGB) ?? c
            return NSColor(deviceHue: c.hueComponent, saturation: min(c.saturationComponent, 0.85), brightness: b, alpha: 1)
        }
        var out = i
        out.back1 = dark(matchAlbum ? t : i.singing, 0.3)
        out.back2 = dark(matchAlbum ? shade : i.upcoming, 0.12)
        return out
    }
}

struct Ink {
    var sung, singing, upcoming: NSColor
    var back1 = NSColor.black, back2 = NSColor.black
}

struct Preset: Codable, Identifiable {
    var name: String
    var look: Look
    var id: String { name }

    static func make(_ name: String, _ edit: (inout Look) -> Void) -> Preset {
        var l = Look()
        l.matchAlbum = false
        edit(&l)
        return Preset(name: name, look: l)
    }

    static let builtIn: [Preset] = [
        make("Neon Night") {
            $0.layout = .classic; $0.background = .gradient; $0.face = .rounded; $0.glow = 0.7; $0.band = .slanted
            $0.sung = "7DE8FF"; $0.singing = "FF3DB4"; $0.upcoming = "6B4E9B"
        },
        make("Poster Bold") {
            $0.layout = .poster; $0.background = .black; $0.caps = true; $0.glow = 0; $0.band = .straight
            $0.sung = "FFFFFF"; $0.singing = "F0483E"; $0.upcoming = "7D7D7D"
        },
        make("Soft Serif") {
            $0.layout = .classic; $0.background = .albumArt; $0.face = .serif; $0.glow = 0.3; $0.band = .pill
            $0.sung = "F5E6D3"; $0.singing = "E8B48A"; $0.upcoming = "8E7B6C"
        },
        make("Mono Tape") {
            $0.layout = .typewriter; $0.background = .colour; $0.face = .mono; $0.caps = true; $0.glow = 0.2; $0.band = .underline
            $0.sung = "E6EDE6"; $0.singing = "B8F55A"; $0.upcoming = "66706A"
        },
        make("Candy Pop") {
            $0.layout = .visual; $0.background = .gradient; $0.face = .rounded; $0.glow = 0.5; $0.band = .pill
            $0.sung = "FFC8F0"; $0.singing = "FF5CC8"; $0.upcoming = "B07ACF"
        },
        make("Cover Story") {
            $0.layout = .stack; $0.background = .artistPhoto; $0.glow = 0.3; $0.band = .slanted
            $0.sung = "FFD9A8"; $0.singing = "FF7A3D"; $0.upcoming = "A88B72"
        },
    ]
}

/// The current look and the user's saved presets, kept in UserDefaults.
@Observable final class Looks {
    var look: Look {
        didSet { if look != oldValue { UserDefaults.standard.set(try? JSONEncoder().encode(look), forKey: Pref.look) } }
    }
    var saved: [Preset] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: Pref.myLooks) }
    }

    init() {
        look = Look.stored
        let raw = UserDefaults.standard.data(forKey: Pref.myLooks).flatMap { try? JSONSerialization.jsonObject(with: $0) }
        saved = (raw as? [[String: Any]] ?? []).compactMap { e in
            guard let name = e["name"] as? String, let l = Look.fill(e["look"]) else { return nil }
            return Preset(name: name, look: l)
        }
    }

    func save(as name: String) {
        saved.removeAll { $0.name == name }
        saved.append(Preset(name: name, look: look))
    }

    static func selfTest() {
        let l = Look.fill(["layout": "poster", "size": 1.3])
        precondition(l?.layout == .poster && l?.size == 1.3 && l?.band == .slanted, "look fill")
        precondition(Look.fill(["layout": "gone"]) == nil, "unknown choice")
        precondition(NSColor(hex: "#FF5CC8").hex == "FF5CC8", "hex")
        print("looks ok")
    }
}

extension Look.Face {
    var design: Font.Design {
        switch self {
        case .rounded: .rounded
        case .sans: .default
        case .serif: .serif
        case .mono: .monospaced
        }
    }
}

extension Look.Layout {
    /// Lines centred in the window (the rest are left-aligned).
    var centered: Bool { [.classic, .ship, .fisheye, .visual, .stack].contains(self) }
}

extension NSColor {
    convenience init(hex: String) {
        let v = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "# ")), radix: 16) ?? 0xFFFFFF
        self.init(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }

    var hex: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "%02X%02X%02X", Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }

    var isLight: Bool {
        let c = usingColorSpace(.sRGB) ?? self
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.62
    }

    var color: Color { Color(nsColor: self) }
}
