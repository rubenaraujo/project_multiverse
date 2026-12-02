import AppKit
import Foundation

/// Starts the Node backend if it is not already running, and stops it on quit.
final class Backend {
    private var process: Process?
    private(set) var log = ""

    static func projectDir() -> String? {
        if let env = ProcessInfo.processInfo.environment["PR_REVIEW_HOME"] { return env }
        // Bundled: <App>.app/Contents/Resources/backend; dev: walk up from the executable to find package.json.
        if let res = Bundle.main.resourceURL?.appendingPathComponent("backend").path,
           FileManager.default.fileExists(atPath: res + "/package.json") { return res }
        var url = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0])
        for _ in 0..<8 {
            url.deleteLastPathComponent()
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("package.json").path),
               FileManager.default.fileExists(atPath: url.appendingPathComponent("src/server.ts").path) { return url.path }
        }
        return nil
    }

    static func findNode() -> String? {
        let candidates = ["/opt/homebrew/bin/node", "/usr/local/bin/node", "/usr/bin/node",
                          NSHomeDirectory() + "/.volta/bin/node", NSHomeDirectory() + "/.nvm/current/bin/node"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Same data dir the backend uses, so the logs sit next to drafts and settings.
    static var logFile: URL {
        let base = ProcessInfo.processInfo.environment["PR_REVIEW_DATA"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".multiverse")
        return base.appendingPathComponent("logs/backend.log")
    }

    /// Lets the app itself (for example the updater) write to the same log as the backend.
    nonisolated static func appendLog(_ line: String) {
        let fm = FileManager.default
        let url = logFile
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: Data("[\(ISO8601DateFormatter().string(from: Date()))] app: \(line)\n".utf8))
    }

    static func openLogs() {
        guard FileManager.default.fileExists(atPath: logFile.path) else { return }
        let console = URL(fileURLWithPath: "/System/Applications/Utilities/Console.app")
        NSWorkspace.shared.open([logFile], withApplicationAt: console, configuration: NSWorkspace.OpenConfiguration())
    }

    private func openLogFile() -> FileHandle? {
        let fm = FileManager.default
        let url = Backend.logFile
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Keep one previous run so a crash is still readable after a restart.
        if let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int), size > 1_000_000 {
            try? fm.removeItem(at: url.appendingPathExtension("1"))
            try? fm.moveItem(at: url, to: url.appendingPathExtension("1"))
        }
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
        guard let h = try? FileHandle(forWritingTo: url) else { return nil }
        _ = try? h.seekToEnd()
        let stamp = ISO8601DateFormatter().string(from: Date())
        try? h.write(contentsOf: Data("\n--- Multiverse backend started \(stamp) ---\n".utf8))
        return h
    }

    func start() throws {
        guard let dir = Backend.projectDir() else { throw APIError(message: "Backend not found. Set PR_REVIEW_HOME.") }
        guard let node = Backend.findNode() else { throw APIError(message: "Node.js not found (install it with Homebrew).") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: node)
        p.arguments = ["--import", "tsx", "src/server.ts"]
        p.currentDirectoryURL = URL(fileURLWithPath: dir)
        var env = ProcessInfo.processInfo.environment
        // GUI apps get a minimal PATH; gh and git live in Homebrew locations.
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        let file = openLogFile()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            if !data.isEmpty { try? file?.write(contentsOf: data) }
            let s = String(decoding: data, as: UTF8.self)
            if !s.isEmpty { self?.log = String(((self?.log ?? "") + s).suffix(4000)) }
        }
        try p.run()
        process = p
    }

    func stop() { process?.terminate(); process = nil }
}
