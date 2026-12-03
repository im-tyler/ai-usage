import Foundation

struct AppConfig: Codable {
    var apiKey: String?
    var apiKeys: [String: String]?
    var refreshMinutes: Int?
    var menuBarProvider: String?
    var providerEnabled: [String: Bool]?
}

/// Persists settings in ~/Library/Application Support/AIUsage/config.json
/// with owner-only permissions, and finds keys left behind by other GLM tools.
enum ConfigStore {
    static let directory: URL = {
        let fileManager = FileManager.default
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let new = base.appendingPathComponent("AIUsage", isDirectory: true)
        // One-time migration from the app's original ZaiUsage name.
        let old = base.appendingPathComponent("ZaiUsage", isDirectory: true)
        if !FileManager.default.fileExists(atPath: new.path),
           FileManager.default.fileExists(atPath: old.path) {
            try? FileManager.default.moveItem(at: old, to: new)
        }
        return new
    }()

    static var configURL: URL { directory.appendingPathComponent("config.json") }
    static var configPath: String { configURL.path }

    static func load() -> AppConfig {
        guard let data = try? Data(contentsOf: configURL),
              let config = try? JSONDecoder().decode(AppConfig.self, from: data) else {
            return AppConfig()
        }
        return config
    }

    static func save(_ config: AppConfig) {
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let data = try JSONEncoder().encode(config)
            try data.write(to: configURL, options: .atomic)
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configURL.path)
        } catch {
            NSLog("AIUsage: failed to save config - %@", error.localizedDescription)
        }
    }

    static func cleanKey(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.lowercased().hasPrefix("bearer ") {
            value = String(value.dropFirst("bearer ".count)).trimmingCharacters(in: .whitespaces)
        }
        return value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    }

    static func isPlausibleKey(_ raw: String) -> Bool {
        let value = cleanKey(raw)
        guard value.count >= 12, !value.contains(where: { $0.isWhitespace }) else { return false }
        let upper = value.uppercased()
        return !upper.contains("YOUR_") && !upper.contains("XXX") && !upper.contains("PASTE")
    }

    /// Tries the places Z.ai / GLM tooling commonly keeps a key, so setup is
    /// zero-touch for people already using the plan from a terminal.
    static func detectKey() -> String? {
        let environment = ProcessInfo.processInfo.environment
        for name in ["ZAI_API_KEY", "GLM_API_KEY", "ZHIPUAI_API_KEY", "Z_AI_API_KEY"] {
            if let value = environment[name].map(cleanKey), isPlausibleKey(value) {
                return value
            }
        }

        if let value = keyFromClaudeSettings(), isPlausibleKey(value) { return value }
        if let value = keyFromPlainFile("~/.api-zai"), isPlausibleKey(value) { return value }
        if let value = keyFromJSONFile("~/.config/zai/key.json"), isPlausibleKey(value) { return value }

        for path in ["~/.zshrc", "~/.zprofile", "~/.profile", "~/.bash_profile"] {
            if let value = keyFromShellFile(path), isPlausibleKey(value) { return value }
        }
        return nil
    }

    // MARK: - Detection helpers

    private static func keyFromClaudeSettings() -> String? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any],
              let env = root["env"] as? [String: Any] else {
            return nil
        }
        let baseURL = (env["ANTHROPIC_BASE_URL"] as? String ?? "").lowercased()
        // Never send a real Anthropic token to z.ai.
        guard baseURL.contains("z.ai") || baseURL.contains("bigmodel") else { return nil }
        if let token = env["ANTHROPIC_AUTH_TOKEN"] as? String { return cleanKey(token) }
        if let key = env["ANTHROPIC_API_KEY"] as? String { return cleanKey(key) }
        return nil
    }

    private static func keyFromPlainFile(_ tildePath: String) -> String? {
        let path = (tildePath as NSString).expandingTildeInPath
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        let firstLine = text.split(separator: "\n").first.map(String.init) ?? text
        return cleanKey(firstLine)
    }

    private static func keyFromJSONFile(_ tildePath: String) -> String? {
        let path = (tildePath as NSString).expandingTildeInPath
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let object = try? JSONSerialization.jsonObject(with: data),
              let root = object as? [String: Any] else {
            return nil
        }
        for field in ["apiKey", "api_key", "key", "token"] {
            if let value = root[field] as? String { return cleanKey(value) }
        }
        return nil
    }

    private static func keyFromShellFile(_ tildePath: String) -> String? {
        let path = (tildePath as NSString).expandingTildeInPath
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        let pattern = #"(?m)^\s*(?:export\s+)?(?:ZAI_API_KEY|GLM_API_KEY|ZHIPUAI_API_KEY|Z_AI_API_KEY|ZAI_KEY)\s*=\s*(?:"([^"]+)"|'([^']+)'|([^\s#;]+))"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range) else { return nil }
        for index in 1...3 {
            if let captured = Range(match.range(at: index), in: text) {
                let value = cleanKey(String(text[captured]))
                if isPlausibleKey(value) { return value }
            }
        }
        return nil
    }
}
