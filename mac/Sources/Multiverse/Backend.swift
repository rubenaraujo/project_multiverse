import AppKit
import Foundation

/// Starts the Node backend if it is not already running, and stops it on quit.
final class Backend {
    private var process: Process?
    private(set) var log = ""
    private var stopRequested = false
    private let processStateLock = NSLock()
    private let outputLock = NSLock()
    private var outputBuffer = Data()
    private static let logLock = NSLock()
    private static let maxLogSize: Int64 = 5 * 1024 * 1024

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

    nonisolated static func log(_ level: String, _ event: String, fields: [String: String] = [:], error: Error? = nil) {
        var record: [String: Any] = [
            "timestamp": ISO8601DateFormatter().string(from: Date()),
            "level": level,
            "source": "app",
            "event": event,
        ]
        for (key, value) in fields { record[key] = redact(value) }
        if let error {
            let nsError = error as NSError
            record["error"] = [
                "type": String(describing: type(of: error)),
                "domain": nsError.domain,
                "code": nsError.code,
                "message": redact(nsError.localizedDescription),
            ] as [String: Any]
        }
        guard let json = try? JSONSerialization.data(withJSONObject: record) else {
            NSLog("Multiverse could not encode a diagnostics log entry")
            return
        }
        var data = json
        data.append(0x0A)
        append(data)
    }

    nonisolated private static func redact(_ value: String) -> String {
        let patterns = [
            #"(?i)\b(?:gh[pousr]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]{20,})\b"#,
            #"(?i)\b(Bearer\s+)\S+"#,
        ]
        return patterns.reduce(value) { result, pattern in
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return result }
            return regex.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: "[REDACTED]")
        }
    }

    private func setStopRequested(_ value: Bool) {
        processStateLock.lock()
        defer { processStateLock.unlock() }
        stopRequested = value
    }

    private func wasStopRequested() -> Bool {
        processStateLock.lock()
        defer { processStateLock.unlock() }
        return stopRequested
    }

    nonisolated private static func append(_ data: Data) {
        guard !data.isEmpty else { return }
        logLock.lock()
        defer { logLock.unlock() }
        let fm = FileManager.default
        let url = logFile
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: url.path),
               let size = (try fm.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value,
               size + Int64(data.count) > maxLogSize {
                let previous = url.appendingPathExtension("1")
                if fm.fileExists(atPath: previous.path) { try fm.removeItem(at: previous) }
                try fm.moveItem(at: url, to: previous)
            }

            if !fm.fileExists(atPath: url.path) {
                fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } catch {
            NSLog("Multiverse could not write diagnostics log: %@", error.localizedDescription)
        }
    }

    private func appendBackendOutput(_ data: Data) {
        outputLock.lock()
        defer { outputLock.unlock() }
        outputBuffer.append(data)
        while let newline = outputBuffer.firstIndex(of: 0x0A) {
            let count = outputBuffer.distance(from: outputBuffer.startIndex, to: newline) + 1
            Backend.append(Data(outputBuffer.prefix(count)))
            outputBuffer.removeFirst(count)
        }
    }

    private func flushBackendOutput() {
        outputLock.lock()
        defer { outputLock.unlock() }
        if !outputBuffer.isEmpty {
            Backend.append(outputBuffer)
            outputBuffer.removeAll()
        }
    }

    static func openLogs() {
        guard FileManager.default.fileExists(atPath: logFile.path) else { return }
        let console = URL(fileURLWithPath: "/System/Applications/Utilities/Console.app")
        NSWorkspace.shared.open([logFile], withApplicationAt: console, configuration: NSWorkspace.OpenConfiguration())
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
        setStopRequested(false)
        p.terminationHandler = { [weak self] process in
            let intentional = self?.wasStopRequested() ?? false
            Self.log(intentional || process.terminationStatus == 0 ? "info" : "error", "backend.process_terminated", fields: [
                "status": String(process.terminationStatus),
                "reason": String(describing: process.terminationReason),
                "intentional": intentional ? "true" : "false",
            ])
        }
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty else {
                self?.flushBackendOutput()
                h.readabilityHandler = nil
                return
            }
            self?.appendBackendOutput(data)
            let s = String(decoding: data, as: UTF8.self)
            if !s.isEmpty { self?.log = String(((self?.log ?? "") + s).suffix(4000)) }
        }
        try p.run()
        process = p
        Self.log("info", "backend.started", fields: ["node": URL(fileURLWithPath: node).lastPathComponent])
    }

    func stop() {
        setStopRequested(true)
        process?.terminate()
        process = nil
        Self.log("info", "backend.stopped")
    }
}
