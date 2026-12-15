// Renders AppIcon.icns ("Karaoke line"). Run from the repo root: swift scripts/make-icon.swift
import SwiftUI
import AppKit

func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r, green: g, blue: b) }

/// "Karaoke line": lyric lines, the current one lighting up as it's sung.
struct Icon: View {
    var body: some View {
        ZStack {
            // macOS icon grid: 824pt squircle on a 1024 canvas.
            ZStack {
                LinearGradient(colors: [rgb(0.22, 0.17, 0.55), rgb(0.06, 0.04, 0.16)], startPoint: .topLeading, endPoint: .bottomTrailing)
                let fill = LinearGradient(colors: [rgb(0.55, 0.85, 1), rgb(0.95, 0.5, 1)], startPoint: .leading, endPoint: .trailing)
                Capsule().fill(.white.opacity(0.18)).frame(width: 380, height: 46).position(x: 320, y: 260)
                Capsule().fill(.white.opacity(0.22)).frame(width: 580, height: 74).position(x: 410, y: 412)
                Capsule().fill(fill).frame(width: 360, height: 74).position(x: 300, y: 412)
                    .shadow(color: rgb(0.8, 0.5, 1), radius: 30)
                Circle().fill(.white).frame(width: 34, height: 34).position(x: 480, y: 340)
                    .shadow(color: .white.opacity(0.8), radius: 14)
                Capsule().fill(.white.opacity(0.12)).frame(width: 300, height: 46).position(x: 280, y: 564)
            }
            .frame(width: 824, height: 824)
            .clipShape(RoundedRectangle(cornerRadius: 185, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 185, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 3))
            .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
        }
        .frame(width: 1024, height: 1024)
    }
}

let dir = URL(fileURLWithPath: "AppIcon.iconset")
try? FileManager.default.removeItem(at: dir)
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

MainActor.assumeIsolated {
    for base in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let r = ImageRenderer(content: Icon())
            r.scale = CGFloat(base * scale) / 1024
            let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
            let rep = NSBitmapImageRep(cgImage: r.cgImage!)
            try! rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(name))
        }
    }
}

let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", dir.path, "-o", "AppIcon.icns"]
try p.run(); p.waitUntilExit()
try? FileManager.default.removeItem(at: dir)
print(p.terminationStatus == 0 ? "Wrote AppIcon.icns" : "iconutil failed")
