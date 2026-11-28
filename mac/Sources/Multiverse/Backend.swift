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
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let s = String(decoding: h.availableData, as: UTF8.self)
            if !s.isEmpty { self?.log = String(((self?.log ?? "") + s).suffix(4000)) }
        }
        try p.run()
        process = p
    }

    func stop() { process?.terminate(); process = nil }
}
