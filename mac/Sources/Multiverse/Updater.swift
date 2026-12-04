import AppKit
import Foundation
import UserNotifications

/// Checks the GitHub releases of this app (through the `gh` CLI, since the repo is private), downloads a newer DMG,
/// and swaps the installed app once the user chooses to restart.
@MainActor @Observable
final class Updater {
    enum State: Equatable {
        case idle, checking, upToDate
        case downloading(String)
        case ready(String)
        case failed(String)
    }

    static let repo = "rubenaraujo/project_multiverse"
    private static let enabledKey = "autoUpdate"

    var state: State = .idle
    var lastChecked: Date?
    var enabled: Bool = UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
            enabled ? startTimer() : stopTimer()
        }
    }

    private var staged: URL?
    private var timer: Task<Void, Never>?

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }
    private static var appURL: URL { Bundle.main.bundleURL }
    /// Only apps installed in an Applications folder are replaced; a dev build next to the sources never is.
    var canInstall: Bool {
        let p = Self.appURL.path
        return p.hasSuffix(".app") && (p.hasPrefix("/Applications/") || p.hasPrefix(NSHomeDirectory() + "/Applications/"))
    }
    var readyVersion: String? { if case .ready(let v) = state { v } else { nil } }

    func start() {
        if enabled { startTimer() }
    }

    private func startTimer() {
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            while !Task.isCancelled {
                await self?.check(automatic: true)
                try? await Task.sleep(for: .seconds(6 * 3600))
            }
        }
    }

    /// Tells the user once per version, even when the app is in the background.
    private func notifyReady(_ v: String) {
        guard Bundle.main.bundleIdentifier != nil, UserDefaults.standard.string(forKey: "updateNotified") != v else { return }
        UserDefaults.standard.set(v, forKey: "updateNotified")
        let c = UNMutableNotificationContent()
        c.title = "Multiverse \(v) is ready"
        c.body = "Restart the app to install the update."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "update-\(v)", content: c, trigger: nil))
    }

    private func stopTimer() { timer?.cancel(); timer = nil }

    /// Looks for a newer release. When `automatic`, a newer one is also downloaded so it is ready to install.
    func check(automatic: Bool = false) async {
        switch state { case .checking, .downloading: return; default: break }
        guard canInstall else { state = .failed("This is a development build; updates only apply to the installed app."); return }
        state = .checking
        Backend.log("info", "updater.check_started", fields: [
            "version": Self.version,
            "mode": automatic ? "automatic" : "manual",
            "repository": Self.repo,
        ])
        do {
            let latest = try await Self.latestTag()
            Backend.log("info", "updater.latest_release", fields: ["version": latest])
            lastChecked = .now
            guard Self.isNewer(latest, than: Self.version) else { state = .upToDate; return }
            if case .ready(let v) = state, v == latest { return }
            try await download(tag: latest)
        } catch {
            Backend.log("error", "updater.check_failed", error: error)
            let hint = await Self.diagnose(error.localizedDescription)
            state = .failed(hint ?? error.localizedDescription)
        }
    }

    /// Replaces the installed app with the downloaded one and reopens it.
    func installAndRestart() {
        guard let staged, readyVersion != nil else { return }
        let target = Self.appURL.path
        let script = """
        pid="$1"; target="$2"; stage="$3"; log_file="$4"
        update_dir="${stage%/*}"
        log_step() {
          printf '{"timestamp":"%s","level":"%s","source":"app","event":"updater.install_step","step":"%s","exitCode":%s}\\n' \
            "$(/bin/date -u '+%Y-%m-%dT%H:%M:%SZ')" "$1" "$2" "$3" >> "$log_file"
        }
        run_step() {
          step="$1"; shift
          "$@" >/dev/null 2>/dev/null
          status=$?
          level=info
          [ "$status" -eq 0 ] || level=error
          log_step "$level" "$step" "$status"
          return "$status"
        }
        reopen_and_clean() {
          if [ -e "$target" ]; then run_step reopen_previous /usr/bin/open "$target" || true; fi
          run_step cleanup_staging /bin/rm -rf "$update_dir" || true
        }

        while /bin/kill -0 "$pid" 2>/dev/null; do /bin/sleep 0.3; done
        for i in $(/usr/bin/seq 1 40); do /usr/sbin/lsof -ti tcp:4317 >/dev/null 2>&1 || break; /bin/sleep 0.5; done
        new="$target.new"; old="$target.old"
        if ! run_step clear_previous_stage /bin/rm -rf "$new" "$old"; then reopen_and_clean; exit 1; fi
        if ! run_step copy_update /usr/bin/ditto "$stage/Multiverse.app" "$new"; then
          run_step cleanup_partial_update /bin/rm -rf "$new" || true
          reopen_and_clean; exit 1
        fi
        if ! run_step clear_quarantine /usr/bin/xattr -cr "$new"; then
          run_step cleanup_partial_update /bin/rm -rf "$new" || true
          reopen_and_clean; exit 1
        fi
        if [ -e "$target" ] && ! run_step preserve_previous /bin/mv "$target" "$old"; then
          run_step cleanup_partial_update /bin/rm -rf "$new" || true
          reopen_and_clean; exit 1
        fi
        if ! run_step install_update /bin/mv "$new" "$target"; then
          if [ -e "$old" ]; then run_step restore_previous /bin/mv "$old" "$target" || true; fi
          run_step cleanup_partial_update /bin/rm -rf "$new" || true
          reopen_and_clean; exit 1
        fi
        if [ -e "$old" ]; then run_step remove_previous /bin/rm -rf "$old" || true; fi
        if ! run_step open_updated /usr/bin/open "$target"; then exit 1; fi
        run_step cleanup_staging /bin/rm -rf "$update_dir" || true
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = [
            "-c", script, "multiverse-updater",
            String(ProcessInfo.processInfo.processIdentifier),
            target, staged.path, Backend.logFile.path,
        ]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run() }
        catch {
            Backend.log("error", "updater.install_process_start_failed", error: error)
            state = .failed(error.localizedDescription)
            return
        }
        Backend.log("info", "updater.install_handoff", fields: ["version": readyVersion ?? "unknown"])
        Delegate.allowTermination = true
        NSApp.terminate(nil)
    }

    // MARK: Release lookup and download

    private struct Release: Decodable { let tagName: String }

    private static func latestTag() async throws -> String {
        let out = try await gh(["release", "view", "--repo", repo, "--json", "tagName"])
        guard let r = try? JSONDecoder().decode(Release.self, from: Data(out.utf8)) else { throw UpdateError("Could not read the latest release.") }
        return r.tagName
    }

    private func download(tag: String) async throws {
        let v = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        state = .downloading(v)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("multiverse-update-\(v)")
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = try await Self.gh(["release", "download", tag, "--repo", Self.repo, "--pattern", "Multiverse-*", "--dir", dir.path])

        let dmg = dir.appendingPathComponent("Multiverse-\(v).dmg")
        let sumFile = dir.appendingPathComponent("Multiverse-\(v).dmg.sha256")
        guard FileManager.default.fileExists(atPath: dmg.path) else { throw UpdateError("The release has no DMG.") }
        guard let expected = try? String(contentsOf: sumFile, encoding: .utf8).split(separator: " ").first else {
            throw UpdateError("The release has no checksum, so the download cannot be verified.")
        }
        let actual = try await Self.run("/usr/bin/shasum", ["-a", "256", dmg.path]).split(separator: " ").first
        guard actual == expected else { throw UpdateError("The download is corrupted (checksum mismatch).") }

        let mount = dir.appendingPathComponent("mnt")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        _ = try await Self.run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-mountpoint", mount.path, dmg.path])
        let stage = dir.appendingPathComponent("stage")
        do {
            try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
            _ = try await Self.run("/usr/bin/ditto", [mount.appendingPathComponent("Multiverse.app").path, stage.appendingPathComponent("Multiverse.app").path])
        } catch {
            do { _ = try await Self.run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }
            catch { Backend.log("warn", "updater.mount_cleanup_failed", error: error) }
            throw error
        }
        do { _ = try await Self.run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }
        catch { Backend.log("warn", "updater.mount_cleanup_failed", error: error) }
        staged = stage
        state = .ready(v)
        notifyReady(v)
    }

    // MARK: Helpers

    struct UpdateError: LocalizedError {
        let errorDescription: String?
        init(_ m: String) { errorDescription = m }
    }

    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] { s.trimmingCharacters(in: CharacterSet(charactersIn: "v")).split(separator: ".").map { Int($0) ?? 0 } }
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    /// A "not found" from gh almost always means gh is not signed in to github.com, or that account cannot see this private repo.
    private static func diagnose(_ message: String) async -> String? {
        let m = message.lowercased()
        guard m.contains("not found") || m.contains("404") || m.contains("could not resolve") || m.contains("authenticat") else { return nil }
        let status = (try? await gh(["auth", "status", "--hostname", "github.com"])) ?? "gh auth status failed"
        let signedIn = !status.lowercased().contains("not logged") && status != "gh auth status failed" && !status.lowercased().contains("failed")
        Backend.log("info", "updater.auth_diagnostic", fields: ["githubCliAuthenticated": signedIn ? "true" : "false"])
        if !signedIn {
            return "gh is not signed in to github.com. Run `gh auth login --hostname github.com` in a terminal, then check again."
        }
        let repoVisible = (try? await gh(["repo", "view", repo, "--json", "name"])) != nil
        Backend.log("info", "updater.repository_diagnostic", fields: ["repository": repo, "visible": repoVisible ? "true" : "false"])
        return repoVisible
            ? "The release was not found even though the repository is visible. See Help → Show Logs."
            : "Your github.com account cannot see \(repo). Ask the owner for access, and make sure `gh auth status --hostname github.com` shows the right account."
    }

    private static func gh(_ args: [String]) async throws -> String {
        guard let path = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"].first(where: { FileManager.default.isExecutableFile(atPath: $0) })
        else {
            Backend.log("error", "updater.gh_not_found")
            throw UpdateError("The GitHub CLI (gh) is needed to check for updates. Install it and run `gh auth login`.")
        }
        return try await run(path, args, env: ["GH_HOST": "github.com", "GH_PROMPT_DISABLED": "1"])
    }

    private nonisolated static func run(_ exe: String, _ args: [String], env: [String: String] = [:]) async throws -> String {
        try await Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: exe)
            p.arguments = args
            p.environment = ProcessInfo.processInfo.environment.merging(env) { $1 }
            let out = Pipe(), err = Pipe()
            p.standardOutput = out; p.standardError = err
            let command = "\((exe as NSString).lastPathComponent) \(args.first ?? "")"
            Backend.log("info", "updater.command_started", fields: ["command": command])
            do { try p.run() }
            catch {
                Backend.log("error", "updater.command_start_failed", fields: ["command": command], error: error)
                throw error
            }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let errData = err.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard p.terminationStatus == 0 else {
                let msg = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                let failure = UpdateError(msg.isEmpty ? "\(command) failed." : msg)
                Backend.log("error", "updater.command_failed", fields: [
                    "command": command,
                    "exitCode": String(p.terminationStatus),
                ], error: failure)
                throw failure
            }
            return String(decoding: data, as: UTF8.self)
        }.value
    }
}
