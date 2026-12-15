import SwiftUI
import AppKit

@main
struct SpindleApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var player = Player()
    @State private var updater = Updater()

    init() {
        if CommandLine.arguments.contains("--selftest") {
            Lyrics.selfTest()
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
    @AppStorage(Pref.onTop) private var onTop = false
    @State private var tab = Tab.lyrics

    var body: some View {
        GeometryReader { g in
            VStack(spacing: 0) {
                Color.clear.frame(height: 52)
                HStack(spacing: 0) {
                    Turntable().frame(width: g.size.width * 0.48)
                    ZStack {
                        if tab == .lyrics { LyricsPane().transition(.opacity) } else { StylesPane().transition(.opacity) }
                    }
                    .padding(.leading, 24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Scrubber().padding(.horizontal, 28).frame(height: 46).padding(.bottom, 8)
            }
            // Last in the ZStack so it sits above the lyrics ScrollView, which extends under the titlebar
            // and would otherwise swallow the top bar's clicks.
            .overlay(alignment: .top) {
                TopBar(tab: $tab).frame(height: 34).padding(.top, 9)
            }
        }
        .background(Backdrop())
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
                TabSwitch(tab: $tab)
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

struct TabSwitch: View {
    @Binding var tab: Tab
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            item("Lyrics", .lyrics)
            item("Styles", .styles)
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black.opacity(0.32)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }

    private func item(_ title: String, _ value: Tab) -> some View {
        Button { withAnimation(.snappy) { tab = value } } label: {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tab == value ? .white : .white.opacity(0.55))
                .padding(.horizontal, 12).frame(height: 26)
                .background {
                    if tab == value {
                        RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white.opacity(0.13))
                            .matchedGeometryEffect(id: "tab", in: ns)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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

// MARK: - Styles

struct StylesPane: View {
    @Environment(Player.self) private var player
    @AppStorage(Pref.theme) private var theme = "Album"
    @AppStorage(Pref.size) private var size = 38.0
    @AppStorage(Pref.blur) private var blur = true
    @AppStorage(Pref.glow) private var glow = true
    @AppStorage(Pref.tags) private var tags = true
    @AppStorage(Pref.finish) private var finish = "Tinted"

    var body: some View {
        let c = Palette.colors(theme, tint: player.tint)
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text("Styles").font(.system(size: 34, weight: .heavy))
                section("Highlight") {
                    HStack(spacing: 18) { ForEach(Palette.names, id: \.self, content: swatch) }
                }
                section("Preview") {
                    PreviewLine(style: LyricStyle(size: size, blur: blur, glow: glow, tags: tags, from: c.0, to: c.1))
                }
                section("Lyric size") {
                    HStack {
                        Image(systemName: "textformat.size.smaller")
                        Slider(value: $size, in: 24...60)
                        Image(systemName: "textformat.size.larger")
                    }
                    .frame(maxWidth: 380)
                }
                section("Vinyl finish") {
                    Picker("Vinyl finish", selection: $finish) {
                        ForEach(["Tinted", "Clear", "Black"], id: \.self) { Text($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 260)
                }
                section("Effects") {
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("Blur distant lines", isOn: $blur)
                        Toggle("Glow on sung words", isOn: $glow)
                        Toggle("Mark chorus sections", isOn: $tags)
                    }
                    .toggleStyle(.switch)
                }
            }
            .padding(.vertical, 40)
            .padding(.trailing, 48)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
    }

    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased()).font(.system(size: 11, weight: .heavy)).tracking(1.4).foregroundStyle(.white.opacity(0.45))
            content()
        }
    }

    private func swatch(_ name: String) -> some View {
        let c = Palette.colors(name, tint: player.tint)
        return Button { withAnimation(.snappy) { theme = name } } label: {
            VStack(spacing: 8) {
                Circle()
                    .fill(LinearGradient(colors: [Color(nsColor: c.0), Color(nsColor: c.1)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 42, height: 42)
                    .padding(4)
                    .overlay(Circle().strokeBorder(.white.opacity(theme == name ? 0.9 : 0), lineWidth: 2))
                Text(name).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(theme == name ? 1 : 0.55))
            }
        }
        .buttonStyle(.plain)
    }
}

/// A looping karaoke line so style changes can be judged without music.
struct PreviewLine: View {
    let style: LyricStyle
    private let words = Lyrics.estimateWords(LyricLine(start: 0.3, end: 2.8, text: "Everyone just wait now"))

    var body: some View {
        TimelineView(.every(1 / 30, while: true)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4)
            Flow {
                ForEach(words.indices, id: \.self) { i in
                    WordView(word: words[i], pos: t, chorus: false, style: style, hue: Double(i) / Double(words.count - 1))
                }
            }
        }
        .padding(.vertical, 6)
    }
}
