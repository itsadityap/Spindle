import ScreenSaver
import SwiftUI

/// The Spindle screen saver: the app's turntable and lyrics, full screen. It can't read Now Playing itself
/// (it runs in Apple's sandboxed legacyScreenSaver host), so it mirrors the snapshot Spindle.app writes.
@objc(SpindleSaverView)
final class SpindleSaverView: ScreenSaverView {
    private let player = Player()
    private let looks = Looks()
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
        let h = NSHostingView(rootView: SaverContent(scale: bounds.height / 900).environment(player).environment(looks))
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
        UserDefaults.standard.set(snap.offset, forKey: Pref.offset)
        if looks.look != snap.look { looks.look = snap.look }
        player.load(snap, artwork: { NSImage(contentsOf: Snapshot.artwork) }, artistPhoto: { NSImage(contentsOf: Snapshot.artistPhoto) })
    }
}

private struct SaverContent: View {
    @Environment(Player.self) private var player
    let scale: CGFloat

    var body: some View {
        GeometryReader { g in
            VStack(spacing: 0) {
                Stage(scale: scale)
                Scrubber().padding(.horizontal, 28 * scale).frame(height: 46).padding(.bottom, 8 * scale)
            }
            .padding(.top, 40 * scale)
        }
        .background(Backdrop())
        .preferredColorScheme(.dark)
        .allowsHitTesting(false)
    }
}
