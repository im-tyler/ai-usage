import Foundation

// MARK: - Errors

enum ProviderError: LocalizedError {
    case notConfigured(String)
    case auth(String)
    case rateLimited(String)
    case network(String)
    case http(Int, String?)
    case decoding(String)
    case command(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured(let message): return message
        case .auth(let message): return message
        case .rateLimited(let message): return message
        case .network(let message): return message
        case .http(let status, let message):
            return message ?? "Usage service returned HTTP \(status)."
        case .decoding(let message): return message
        case .command(let message): return message
        }
    }
}

// MARK: - Local paths

enum LocalPaths {
    static let home = FileManager.default.homeDirectoryForCurrentUser

    static var claudeDirectory: URL {
        if let custom = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        return home.appendingPathComponent(".claude", isDirectory: true)
    }

    static var codexAuthURL: URL {
        if let custom = ProcessInfo.processInfo.environment["CODEX_HOME"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
                .appendingPathComponent("auth.json")
        }
        return home.appendingPathComponent(".codex/auth.json")
    }

    static var grokAuthURL: URL {
        if let custom = ProcessInfo.processInfo.environment["GROK_HOME"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
                .appendingPathComponent("auth.json")
        }
        return home.appendingPathComponent(".grok/auth.json")
    }

    static func agyBinary() -> String? {
        let candidates = [
            home.appendingPathComponent(".local/bin/agy").path,
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            "/usr/bin/agy",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func fileExists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }
}

// MARK: - JSON helpers

enum JSON {
    static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func readObject(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return object(data)
    }

    static func number(_ value: Any?) -> Double? {
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        if let value = value as? NSNumber { return value.doubleValue }
        if let value = value as? String { return Double(value) }
        return nil
    }

    static func int(_ value: Any?) -> Int? {
        number(value).map { Int($0) }
    }

    static func string(_ value: Any?) -> String? {
        value as? String
    }

    static func bool(_ value: Any?) -> Bool? {
        if let value = value as? Bool { return value }
        if let value = value as? NSNumber { return value.boolValue }
        return nil
    }

    static func dictionary(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    static func array(_ value: Any?) -> [[String: Any]]? {
        value as? [[String: Any]]
    }
}

// MARK: - Process runner

enum ProcessRunner {
    struct Output {
        let status: Int32
        let stdout: String
        let stderr: String
        /// The process was still running at the deadline and had to be
        /// terminated. Whatever it printed before that is still returned.
        let timedOut: Bool
    }

    /// Runs a command, reading its output for as long as the process runs.
    static func runCollecting(
        _ executable: String,
        _ arguments: [String],
        timeout: TimeInterval = 20,
        terminateGrace: TimeInterval = 5
    ) async throws -> Output {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                process.standardInput = FileHandle.nullDevice

                // Finder-launched apps get a minimal PATH. CLI helpers such as
                // agy often need node or other tools from these directories.
                var environment = ProcessInfo.processInfo.environment
                let home = FileManager.default.homeDirectoryForCurrentUser.path
                let extraPaths = [
                    "\(home)/.local/bin",
                    "/opt/homebrew/bin",
                    "/usr/local/bin",
                    "/usr/bin",
                    "/bin",
                    "/usr/sbin",
                    "/sbin",
                ]
                if let existing = environment["PATH"], !existing.isEmpty {
                    environment["PATH"] = (extraPaths + [existing]).joined(separator: ":")
                } else {
                    environment["PATH"] = extraPaths.joined(separator: ":")
                }
                process.environment = environment

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                } catch {
                    continuation.resume(
                        throwing: ProviderError.command(
                            "Couldn't start \(URL(fileURLWithPath: executable).lastPathComponent): \(error.localizedDescription)"
                        )
                    )
                    return
                }

                // Read the pipes while the process runs. A pipe blocks its
                // writer once its buffer is full, and macOS sizes that buffer
                // dynamically, so a child whose output is only read after it
                // exits can sit in write() forever. agy has been caught exactly
                // there, 512 bytes into a 2 KB usage report.
                let collector = PipeCollector(isRunning: { process.isRunning })
                collector.drain(stdoutPipe.fileHandleForReading, stderr: stderrPipe.fileHandleForReading)

                let deadline = Date().addingTimeInterval(timeout)
                while process.isRunning && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.05)
                }

                var timedOut = false
                if process.isRunning {
                    timedOut = true
                    process.terminate()
                    // SIGTERM is only a request. agy has logged "shutting down"
                    // and then stayed alive for hours, so give it a moment and
                    // fall back to SIGKILL, which cannot be deferred.
                    let grace = Date().addingTimeInterval(terminateGrace)
                    while process.isRunning && Date() < grace {
                        Thread.sleep(forTimeInterval: 0.05)
                    }
                    if process.isRunning {
                        kill(process.processIdentifier, SIGKILL)
                    }
                }
                process.waitUntilExit()
                collector.finish()

                continuation.resume(
                    returning: Output(
                        status: process.terminationStatus,
                        stdout: collector.stdout,
                        stderr: collector.stderr,
                        timedOut: timedOut
                    )
                )
            }
        }
    }

    /// Like `runCollecting`, but a timeout is reported as an error and the
    /// partial output is dropped.
    static func run(
        _ executable: String,
        _ arguments: [String],
        timeout: TimeInterval = 20
    ) async throws -> (status: Int32, stdout: String, stderr: String) {
        let output = try await runCollecting(executable, arguments, timeout: timeout)
        guard !output.timedOut else {
            throw ProviderError.command(
                "\(URL(fileURLWithPath: executable).lastPathComponent) timed out."
            )
        }
        return (output.status, output.stdout, output.stderr)
    }
}

/// Reads a child's stdout and stderr on a background thread, so the child can
/// never block on a full pipe. `finish()` joins that thread; call it once the
/// process has exited.
private final class PipeCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var stdoutData = Data()
    private var stderrData = Data()
    private let group = DispatchGroup()
    private let isRunning: () -> Bool

    init(isRunning: @escaping () -> Bool) {
        self.isRunning = isRunning
    }

    var stdout: String {
        lock.lock(); defer { lock.unlock() }
        return String(data: stdoutData, encoding: .utf8) ?? ""
    }

    var stderr: String {
        lock.lock(); defer { lock.unlock() }
        return String(data: stderrData, encoding: .utf8) ?? ""
    }

    func drain(_ stdout: FileHandle, stderr: FileHandle) {
        group.enter()
        DispatchQueue.global(qos: .utility).async { [self] in
            defer { group.leave() }
            // A process that has exited can still have unread bytes in its
            // pipes, so only stop once it is gone and both pipes are empty.
            var idlePolls = 0
            while idlePolls < 3 {
                let count = take(stdout, isStdout: true) + take(stderr, isStdout: false)
                idlePolls = count > 0 || isRunning() ? 0 : idlePolls + 1
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
    }

    func finish() {
        group.wait()
    }

    /// Reads whatever is waiting in the pipe. Returns 0 when nothing is, so
    /// this never blocks on a live process.
    private func take(_ handle: FileHandle, isStdout: Bool) -> Int {
        // FIONREAD (_IOR('f', 127, int)) isn't imported into Swift.
        var waiting: Int32 = 0
        guard ioctl(handle.fileDescriptor, 0x4004_667F, &waiting) == 0, waiting > 0,
              let chunk = try? handle.read(upToCount: Int(waiting)), !chunk.isEmpty else {
            return 0
        }
        lock.lock()
        if isStdout {
            stdoutData.append(chunk)
        } else {
            stderrData.append(chunk)
        }
        lock.unlock()
        return chunk.count
    }
}

// MARK: - Claude credentials

struct ClaudeCredentials {
    let accessToken: String
    let plan: String?
}

enum ClaudeCredentialStore {
    static func load() async throws -> ClaudeCredentials {
        if let token = ProcessInfo.processInfo.environment["CLAUDE_CODE_OAUTH_TOKEN"],
           !token.isEmpty {
            return ClaudeCredentials(accessToken: token, plan: nil)
        }

        // Claude Code stores its OAuth session in the login Keychain. The
        // /usr/bin/security binary is on that item's ACL, so this is silent.
        if let result = try? await ProcessRunner.run(
            "/usr/bin/security",
            ["find-generic-password", "-s", "Claude Code-credentials", "-w"],
            timeout: 10
        ), result.status == 0 {
            let raw = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = raw.data(using: .utf8),
               let root = JSON.object(data),
               let oauth = JSON.dictionary(root["claudeAiOauth"]),
               let token = JSON.string(oauth["accessToken"]),
               !token.isEmpty {
                return ClaudeCredentials(
                    accessToken: token,
                    plan: QuotaFormat.planLabel(JSON.string(oauth["subscriptionType"]))
                )
            }
        }

        let file = LocalPaths.claudeDirectory.appendingPathComponent(".credentials.json")
        if let root = JSON.readObject(file),
           let oauth = JSON.dictionary(root["claudeAiOauth"]),
           let token = JSON.string(oauth["accessToken"]),
           !token.isEmpty {
            return ClaudeCredentials(
                accessToken: token,
                plan: QuotaFormat.planLabel(JSON.string(oauth["subscriptionType"]))
            )
        }

        throw ProviderError.notConfigured("Claude Code isn't signed in. Open Claude Code and log in.")
    }
}

// MARK: - Codex credentials

struct CodexCredentials {
    let accessToken: String
    let accountID: String?
}

enum CodexCredentialStore {
    static func load() throws -> CodexCredentials {
        guard let root = JSON.readObject(LocalPaths.codexAuthURL) else {
            throw ProviderError.notConfigured("Codex isn't signed in. Run codex login.")
        }
        let tokens = JSON.dictionary(root["tokens"])
        let token = JSON.string(tokens?["access_token"])
            ?? JSON.string(root["access_token"])
        guard let token, !token.isEmpty else {
            throw ProviderError.notConfigured("Codex isn't signed in. Run codex login.")
        }
        return CodexCredentials(
            accessToken: token,
            accountID: JSON.string(tokens?["account_id"]) ?? JSON.string(root["account_id"])
        )
    }
}

// MARK: - Grok credentials

struct GrokCredentials {
    let accessToken: String
    let plan: String?
}

enum GrokCredentialStore {
    static func load() throws -> GrokCredentials {
        guard let root = JSON.readObject(LocalPaths.grokAuthURL) else {
            throw ProviderError.notConfigured("Grok Build isn't signed in. Run grok login.")
        }

        // Older auth files keep the token at the top level; current ones use
        // OIDC scope URLs as keys with the token nested underneath.
        if let token = JSON.string(root["key"]) ?? JSON.string(root["access_token"]),
           !token.isEmpty {
            return GrokCredentials(
                accessToken: token,
                plan: QuotaFormat.planLabel(JSON.string(root["auth_mode"]))
            )
        }

        var candidates: [(scope: String, entry: [String: Any])] = []
        for (scope, value) in root {
            if let entry = value as? [String: Any] {
                candidates.append((scope, entry))
            }
        }
        candidates.sort { lhs, rhs in
            let l = lhs.scope.contains("auth.x.ai") ? 0 : (lhs.scope.contains("accounts.x.ai") ? 1 : 2)
            let r = rhs.scope.contains("auth.x.ai") ? 0 : (rhs.scope.contains("accounts.x.ai") ? 1 : 2)
            return l < r
        }

        for candidate in candidates {
            guard let token = JSON.string(candidate.entry["key"])
                ?? JSON.string(candidate.entry["access_token"]),
                !token.isEmpty else { continue }

            if let expires = JSON.number(candidate.entry["expires_at"]) {
                let expiry = expires > 10_000_000_000 ? expires / 1_000 : expires
                if expiry < Date().timeIntervalSince1970 { continue }
            }

            return GrokCredentials(
                accessToken: token,
                plan: QuotaFormat.planLabel(JSON.string(candidate.entry["auth_mode"]))
            )
        }

        throw ProviderError.notConfigured("Grok Build isn't signed in. Run grok login.")
    }
}

// MARK: - Availability

enum ProviderAvailability {
    /// Lightweight, non-secret check used to choose sensible defaults for the
    /// per-provider toggles. Fetching still verifies the credential.
    static func hasCredentials(_ id: ProviderID) -> Bool {
        switch id {
        case .zai:
            return false
        case .claude:
            if LocalPaths.fileExists(LocalPaths.claudeDirectory.appendingPathComponent(".credentials.json")) {
                return true
            }
            return LocalPaths.fileExists(LocalPaths.claudeDirectory)
        case .codex:
            return LocalPaths.fileExists(LocalPaths.codexAuthURL)
        case .antigravity:
            return LocalPaths.agyBinary() != nil
        case .grok:
            return LocalPaths.fileExists(LocalPaths.grokAuthURL)
        case .opencode, .fylun:
            return false
        }
    }
}
