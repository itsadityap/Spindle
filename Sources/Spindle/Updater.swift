import AppKit
import Observation

/// Updates Spindle from GitHub Releases using the GitHub CLI (`gh`), which already has access to the
/// private repo. Files downloaded by `gh` aren't quarantined, so the new version opens without a Gatekeeper prompt.
@MainActor @Observable
final class Updater {
    struct Release: Equatable {
        let version: String
        let tag: String
        let asset: String
        let notes: String
        let page: URL
    }

    enum State: Equatable { case idle, checking, available(Release), installing }

    static let repo = "itsadityap/Spindle"
    /// nil when running unbundled (`swift run`): no updates in development.
    static let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String

    private(set) var state: State = .idle

    var available: Release? {
        if case .available(let release) = state { return release }
        return nil
    }

    /// Checks now, then every 6 hours.
    func startChecking() {
        guard Self.currentVersion != nil, Bundle.main.bundleURL.pathExtension == "app" else { return }
        Task {
            while true {
                _ = try? await check()
                try? await Task.sleep(for: .seconds(6 * 60 * 60))
            }
        }
    }

    /// Returns the newer release, or nil when up to date.
    @discardableResult
    func check() async throws -> Release? {
        guard let current = Self.currentVersion else { throw UpdateError("Updates only work in the built Spindle.app.") }
        guard state != .installing else { return available }
        state = .checking
        do {
            let output = try await Self.gh(["api", "repos/\(Self.repo)/releases/latest"])
            let json = try JSONSerialization.jsonObject(with: output) as? [String: Any] ?? [:]
            let tag = json["tag_name"] as? String ?? ""
            let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            let assets = (json["assets"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
            guard Self.isNewer(version, than: current),
                  let asset = assets.first(where: { $0.hasPrefix("Spindle-") && $0.hasSuffix(".zip") }),
                  let page = URL(string: json["html_url"] as? String ?? "") else {
                state = .idle
                return nil
            }
            let release = Release(version: version, tag: tag, asset: asset, notes: json["body"] as? String ?? "", page: page)
            state = .available(release)
            return release
        } catch {
            state = .idle
            throw error
        }
    }

    /// Downloads the release, checks it, swaps it in place of the running app and relaunches.
    /// On any failure the current app is left untouched.
    func install(_ release: Release) async throws {
        let app = Bundle.main.bundleURL
        guard !app.path.contains("/AppTranslocation/") else {
            throw UpdateError("macOS is running Spindle from a temporary location. Move Spindle.app to Applications, open it from there, and try again.")
        }
        guard FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            throw UpdateError("Spindle can't write to \(app.deletingLastPathComponent().path). Move Spindle.app to ~/Applications and try again.")
        }
        state = .installing
        defer { if state == .installing { state = .available(release) } }

        let work = FileManager.default.temporaryDirectory.appendingPathComponent("spindle-update-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: work) }
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

        _ = try await Self.gh(["release", "download", release.tag, "--repo", Self.repo, "--pattern", release.asset, "--dir", work.path])
        let unpacked = work.appendingPathComponent("unpacked")
        try await Self.run("/usr/bin/ditto", ["-x", "-k", work.appendingPathComponent(release.asset).path, unpacked.path])
        let new = unpacked.appendingPathComponent("Spindle.app")

        // The download must be an intact Spindle.app of exactly the advertised version.
        do { try await Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", new.path]) }
        catch { throw UpdateError("The downloaded app's signature doesn't verify, so it wasn't installed.") }
        let info = NSDictionary(contentsOf: new.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              info?["CFBundleShortVersionString"] as? String == release.version else {
            throw UpdateError("The download isn't Spindle \(release.version), so it wasn't installed.")
        }

        _ = try FileManager.default.replaceItemAt(app, withItemAt: new)
        relaunch(app)
    }

    /// Opens the app again once this process has exited, then quits.
    private func relaunch(_ app: URL) {
        let script = "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; open \"$0\""
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, app.path]
        try? process.run()
        NSApp.terminate(nil)
    }

    // MARK: Prompts

    /// "Check for Updates…" in the app menu.
    func checkFromMenu() {
        Task {
            do {
                if let release = try await check() {
                    confirm(release)
                } else {
                    Self.alert("You're up to date", "Spindle \(Self.currentVersion ?? "") is the latest version.")
                }
            } catch {
                Self.alert("Couldn't check for updates", (error as? UpdateError)?.message ?? error.localizedDescription)
            }
        }
    }

    func confirm(_ release: Release) {
        let notes = release.notes.count > 600 ? release.notes.prefix(600) + "…" : Substring(release.notes)
        let alert = NSAlert()
        alert.messageText = "Update to Spindle \(release.version)?"
        alert.informativeText = "\(notes)\n\nSpindle will restart."
        alert.addButton(withTitle: "Update and Restart")
        alert.addButton(withTitle: "Later")
        alert.addButton(withTitle: "Release Page")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            Task {
                do { try await install(release) }
                catch { Self.alert("Update failed", (error as? UpdateError)?.message ?? error.localizedDescription) }
            }
        case .alertThirdButtonReturn:
            NSWorkspace.shared.open(release.page)
        default:
            break
        }
    }

    private static func alert(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }

    /// "1.0.10" is newer than "1.0.9": compares numbers, not text.
    nonisolated static func isNewer(_ version: String, than current: String) -> Bool {
        let parts = { (v: String) in v.split(separator: ".").map { Int($0) ?? 0 } }
        let (a, b) = (parts(version), parts(current))
        for i in 0..<max(a.count, b.count) {
            let (x, y) = (i < a.count ? a[i] : 0, i < b.count ? b[i] : 0)
            if x != y { return x > y }
        }
        return false
    }

    // MARK: Running tools

    static let ghPath = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"].first { FileManager.default.isExecutableFile(atPath: $0) }

    private static func gh(_ args: [String]) async throws -> Data {
        guard let ghPath else {
            throw UpdateError("Updates need the GitHub CLI. Install it with `brew install gh`, then run `gh auth login`.")
        }
        do {
            return try await run(ghPath, args)
        } catch let error as UpdateError where error.message.contains("auth login") || error.message.contains("HTTP 401") {
            throw UpdateError("The GitHub CLI isn't logged in. Run `gh auth login`, then try again.")
        }
    }

    @discardableResult
    private static func run(_ executable: String, _ args: [String]) async throws -> Data {
        try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = args
            process.standardInput = FileHandle.nullDevice
            let out = Pipe(), err = Pipe()
            process.standardOutput = out
            process.standardError = err
            try process.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let stderr = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                let message = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                throw UpdateError(message.isEmpty ? "\((executable as NSString).lastPathComponent) failed." : message)
            }
            return data
        }.value
    }
}

struct UpdateError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}
