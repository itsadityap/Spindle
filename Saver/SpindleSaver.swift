import ScreenSaver
import SwiftUI

/// The Spindle screen saver: the app's turntable and lyrics, full screen. It can't read Now Playing itself
/// (it runs in Apple's sandboxed legacyScreenSaver host), so it mirrors the snapshot Spindle.app writes.
@objc(SpindleSaverView)
final class SpindleSaverView: ScreenSaverView {
    private let player = Player()
    private var host: NSView?
    private var lastModified: Date?

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        animationTimeInterval = 1  // only drives the file poll; SwiftUI and Core Animation animate on their own
        player.status = "Open Spindle to see lyrics here"
        // macOS 14+ can keep the saver host running after the saver ends: stop all work when told.
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(teardown),
                                                            name: .init("com.apple.screensaver.willstop"), object: nil)
    }

    required init?(coder: NSCoder) { super.init(coder: coder) }

    override func startAnimation() {
        super.startAnimation()
        poll()
        guard host == nil else { return }
        let h = NSHostingView(rootView: SaverContent(scale: bounds.height / 900).environment(player))
        h.frame = bounds
        h.autoresizingMask = [.width, .height]
        addSubview(h)
        host = h
    }

    override func stopAnimation() {
        super.stopAnimation()
        teardown()
    }

    @objc private func teardown() {
        host?.removeFromSuperview()
        host = nil
    }

    override func animateOneFrame() { poll() }

    override func draw(_ rect: NSRect) {
        NSColor.black.setFill()
        rect.fill()
    }

    private func poll() {
        let modified = (try? FileManager.default.attributesOfItem(atPath: Snapshot.file.path))?[.modificationDate] as? Date
        guard let modified, modified != lastModified,
              let data = try? Data(contentsOf: Snapshot.file),
              let snap = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        lastModified = modified
        // The saver host has its own defaults: copy the app's style so the saver looks the same.
        let d = UserDefaults.standard
        d.set(snap.theme, forKey: Pref.theme)
        d.set(snap.finish, forKey: Pref.finish)
        d.set(snap.size * max(bounds.height / 900, 0.3), forKey: Pref.size)
        d.set(snap.offset, forKey: Pref.offset)
        d.set(snap.blur, forKey: Pref.blur)
        d.set(snap.glow, forKey: Pref.glow)
        d.set(snap.tags, forKey: Pref.tags)
        player.load(snap) { NSImage(contentsOf: Snapshot.artwork) }
    }
}

private struct SaverContent: View {
    @Environment(Player.self) private var player
    let scale: CGFloat

    var body: some View {
        GeometryReader { g in
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Turntable().frame(width: g.size.width * 0.48)
                    LyricsPane().padding(.leading, 24 * scale).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Scrubber().padding(.horizontal, 28 * scale).frame(height: 46).padding(.bottom, 8 * scale)
            }
            .padding(.top, 40 * scale)
        }
        .background(Backdrop())
        .preferredColorScheme(.dark)
        .allowsHitTesting(false)
    }
}
