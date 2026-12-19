import SwiftUI
import AppKit

@main
struct SpindleApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var player = Player()
    @State private var updater = Updater()
    @State private var looks = Looks()

    init() {
        if CommandLine.arguments.contains("--selftest") {
            Lyrics.selfTest()
            Looks.selfTest()
            precondition(Updater.isNewer("1.0.10", than: "1.0.9") && Updater.isNewer("1.1", than: "1.0.9")
                         && !Updater.isNewer("1.0.1", than: "1.0.1") && !Updater.isNewer("1.0", than: "1.0.0"), "version compare")
            print("updater ok")
            exit(0)
        }
        signal(SIGPIPE, SIG_IGN)
    }

    var body: some Scene {
        Window("Spindle", id: "main") {
            ContentView()
                .environment(player)
                .environment(updater)
                .environment(looks)
                .frame(minWidth: 960, minHeight: 600)
                .onAppear {
                    player.start()
                    updater.startChecking()
                    SaverInstall.refreshIfOutdated()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1300, height: 780)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updater.checkFromMenu() }
                Button("Install Screen Saver…") {
                    SaverInstall.install()
                    player.scheduleSave()
                }
            }
            CommandMenu("Playback") {
                Button("Play / Pause") { player.toggle() }.keyboardShortcut(.space, modifiers: [])
                Button("Next Track") { player.next() }.keyboardShortcut(.rightArrow, modifiers: .command)
                Button("Previous Track") { player.previous() }.keyboardShortcut(.leftArrow, modifiers: .command)
                Divider()
                Button("Reload Lyrics") { player.loadLyrics() }.keyboardShortcut("r")
            }
        }
    }
}

/// Copies the screen saver bundled in Spindle.app to ~/Library/Screen Savers.
enum SaverInstall {
    static var bundled: URL? { Bundle.main.url(forResource: "Spindle", withExtension: "saver") }

    static func install(quietly: Bool = false) {
        let dst = Snapshot.installedSaver
        do {
            guard let src = bundled else { throw UpdateError("This build of Spindle doesn't include the screen saver.") }
            try FileManager.default.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: dst.path) { try FileManager.default.removeItem(at: dst) }
            try FileManager.default.copyItem(at: src, to: dst)
        } catch {
            if !quietly { alert("Couldn't install the screen saver", (error as? UpdateError)?.message ?? error.localizedDescription) }
            return
        }
        guard !quietly else { return }
        alert("Spindle screen saver installed",
              "Choose Spindle in Screen Saver settings. It shows what Spindle is playing, so keep the app running.\n\n"
              + "To see it on the lock screen, set “Start Screen Saver when inactive” in Lock Screen settings to less than "
              + "the display-off time. To start it on demand, set a Hot Corner to Start Screen Saver.")
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.ScreenSaver-Settings.extension")!)
    }

    /// After an app update, replace an installed saver built from an older version.
    static func refreshIfOutdated() {
        let version = { (url: URL) in NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String }
        guard let src = bundled, FileManager.default.fileExists(atPath: Snapshot.installedSaver.path),
              version(Snapshot.installedSaver) != version(src) else { return }
        install(quietly: true)
    }

    private static func alert(_ title: String, _ detail: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = detail
        a.runModal()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
}

enum Tab { case lyrics, styles }

struct ContentView: View {
    @Environment(Player.self) private var player
    @Environment(Looks.self) private var looks
    @AppStorage(Pref.onTop) private var onTop = false
    @State private var tab = Tab.lyrics

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 52)
            ZStack {
                if tab == .lyrics { Stage().transition(.opacity) } else { StylesPane().transition(.opacity) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Scrubber().padding(.horizontal, 28).frame(height: 46).padding(.bottom, 8)
        }
        // Last in the ZStack so it sits above the lyrics ScrollView, which extends under the titlebar
        // and would otherwise swallow the top bar's clicks.
        .overlay(alignment: .top) {
            TopBar(tab: $tab).frame(height: 34).padding(.top, 9)
        }
        .background(Backdrop())
        .onChange(of: looks.look) { player.scheduleSave() }
        .background(WindowConfigurator(onTop: onTop) { player.visible = $0 })
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
    }
}

/// Transparent titlebar: content runs under the traffic lights.
struct WindowConfigurator: NSViewRepresentable {
    let onTop: Bool
    let onVisible: (Bool) -> Void

    func makeNSView(context: Context) -> Hook { Hook() }
    func updateNSView(_ v: Hook, context: Context) {
        v.onTop = onTop
        v.onVisible = onVisible
        v.window?.level = onTop ? .floating : .normal
    }

    final class Hook: NSView {
        var onTop = false
        var onVisible: (Bool) -> Void = { _ in }
        override func viewDidMoveToWindow() {
            guard let w = window else { return }
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) {
                [weak self] _ in self?.onVisible(w.occlusionState.contains(.visible))
            }
            // An empty unified toolbar makes the titlebar 52pt tall, centring the traffic lights on our top bar.
            if w.toolbar == nil {
                w.toolbar = NSToolbar(identifier: "spindle")
                w.toolbarStyle = .unified
            }
            w.titlebarAppearsTransparent = true
            w.titlebarSeparatorStyle = .none
            w.backgroundColor = .black
            w.level = onTop ? .floating : .normal
        }
    }
}

// MARK: - Top bar

struct TopBar: View {
    @Binding var tab: Tab
    @State private var settings = false
    @State private var lastFullScreen = Date.distantPast

    var body: some View {
        ZStack {
            NowPill()
            HStack(spacing: 12) {
                Spacer()
                UpdateButton()
                Segmented(selection: $tab, options: [(.lyrics, "Lyrics"), (.styles, "Styles")])
                IconButton(symbol: "gearshape", help: "Settings") { settings.toggle() }
                    .popover(isPresented: $settings, arrowEdge: .bottom) { SettingsPopover() }
                IconButton(symbol: "arrow.up.left.and.arrow.down.right", help: "Toggle Full Screen") {
                    // A double-click must not enter and immediately leave full screen.
                    guard Date().timeIntervalSince(lastFullScreen) > 1 else { return }
                    lastFullScreen = .now
                    NSApp.windows.first { $0.isVisible && !($0 is NSPanel) }?.toggleFullScreen(nil)
                }
            }
            .padding(.trailing, 18)
        }
        .background(TitleBarArea())
    }
}

/// The top bar's empty space behaves like a title bar: drag to move, double-click to zoom
/// (or whatever System Settings → Desktop & Dock sets for title-bar double-clicks).
struct TitleBarArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Area() }
    func updateNSView(_ v: NSView, context: Context) {}

    final class Area: NSView {
        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            guard event.clickCount == 2 else { return window.performDrag(with: event) }
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "Minimize": window.performMiniaturize(nil)
            case "None": break
            default: window.performZoom(nil)
            }
        }
    }
}

/// Appears only when a newer release is out (or while it installs).
struct UpdateButton: View {
    @Environment(Updater.self) private var updater

    var body: some View {
        Group {
            if updater.state == .installing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Updating…")
                }
                .padding(.horizontal, 10)
            } else if let release = updater.available {
                Button { updater.confirm(release) } label: {
                    Label("Update to \(release.version)", systemImage: "arrow.down.circle.fill").padding(.horizontal, 10)
                }
                .buttonStyle(.plain)
                .help("A new version of Spindle is available")
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white.opacity(0.9))
        .frame(height: 28)
        .background { if updater.state != .idle && updater.state != .checking { Capsule().fill(.white.opacity(0.14)) } }
        .transition(.opacity)
    }
}

struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

struct NowPill: View {
    @Environment(Player.self) private var player
    @State private var hover = false

    var body: some View {
        HStack(spacing: 10) {
            Artwork(image: player.artwork, radius: 6).frame(width: 26, height: 26)
            Text(player.hasTrack ? player.title : "Nothing playing")
                .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                .frame(maxWidth: 280)
                .fixedSize(horizontal: true, vertical: false)
            if player.hasTrack {
                Text(player.playing ? "Playing" : "Paused").font(.system(size: 13)).foregroundStyle(.white.opacity(0.5))
                if hover { control("backward.fill", "Previous") { player.previous() } }
                control(player.playing ? "pause.fill" : "play.fill", "Play/Pause") { player.toggle() }
                if hover { control("forward.fill", "Next") { player.next() } }
            }
        }
        .padding(.leading, 7).padding(.trailing, 12)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(.black.opacity(0.38)))
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(.white.opacity(0.09)))
        .onHover { h in withAnimation(.snappy) { hover = h } }
        .animation(.snappy, value: player.playing)
    }

    private func control(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13)).frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .transition(.scale.combined(with: .opacity))
    }
}

/// A row of options with a sliding highlight: the Lyrics/Styles switch and the Styles tab's choices.
struct Segmented<T: Hashable>: View {
    @Binding var selection: T
    let options: [(T, String)]
    var size: CGFloat = 13
    var font: ((T) -> Font)? = nil
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { i in
                let (value, title) = options[i]
                Button { withAnimation(.snappy) { selection = value } } label: {
                    Text(title)
                        .font(font?(value) ?? .system(size: size, weight: .semibold))
                        .foregroundStyle(selection == value ? .white : .white.opacity(0.55))
                        .padding(.horizontal, size * 0.95).frame(height: size * 2)
                        .background {
                            if selection == value {
                                RoundedRectangle(cornerRadius: size * 0.55, style: .continuous).fill(.white.opacity(0.13))
                                    .matchedGeometryEffect(id: "selection", in: ns)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: size * 0.75, style: .continuous).fill(.black.opacity(0.32)))
        .overlay(RoundedRectangle(cornerRadius: size * 0.75, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }
}

struct SettingsPopover: View {
    @Environment(Player.self) private var player
    @AppStorage(Pref.offset) private var offset = 0.0
    @AppStorage(Pref.onTop) private var onTop = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Settings").font(.headline)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lyrics timing")
                    Text("Positive shows lines earlier").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("−") { offset -= 0.25 }
                Text(String(format: "%+.2fs", offset)).monospacedDigit().frame(width: 56)
                Button("+") { offset += 0.25 }
            }
            Toggle("Keep window on top", isOn: $onTop)
            Divider()
            HStack {
                Text("Spindle \(Updater.currentVersion.map { "v\($0)" } ?? "dev") · Lyrics: LRCLIB · Art: iTunes")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Reload lyrics") { player.loadLyrics() }.disabled(!player.hasTrack)
            }
            if let s = player.status { Text(s).font(.caption).foregroundStyle(.orange) }
        }
        .padding(16)
        .frame(width: 320)
    }
}

