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
    static func run(
        _ executable: String,
        _ arguments: [String],
        timeout: TimeInterval = 20
    ) async throws -> (status: Int32, stdout: String, stderr: String) {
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

                let deadline = Date().addingTimeInterval(timeout)
                while process.isRunning && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.05)
                }

                if process.isRunning {
                    process.terminate()
                    process.waitUntilExit()
                    continuation.resume(
                        throwing: ProviderError.command(
                            "\(URL(fileURLWithPath: executable).lastPathComponent) timed out."
                        )
                    )
                    return
                }

                let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                let stdout = String(data: stdoutData, encoding: .utf8) ?? ""
                let stderr = String(data: stderrData, encoding: .utf8) ?? ""
                continuation.resume(
                    returning: (process.terminationStatus, stdout, stderr)
                )
            }
        }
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
