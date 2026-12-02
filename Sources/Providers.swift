import Foundation

enum ProviderFetcher {
    static func fetch(_ id: ProviderID, zaiKey: String?) async throws -> ProviderSnapshot {
        switch id {
        case .zai: return try await fetchZai(apiKey: zaiKey)
        case .claude: return try await fetchClaude()
        case .codex: return try await fetchCodex()
        case .antigravity: return try await fetchAntigravity()
        case .grok: return try await fetchGrok()
        }
    }

    // MARK: - Z.ai

    private static func fetchZai(apiKey: String?) async throws -> ProviderSnapshot {
        guard let apiKey, !apiKey.isEmpty else {
            throw ProviderError.notConfigured("Add a Z.ai API key in Settings.")
        }
        let response = try await ZaiUsageAPI.fetch(apiKey: apiKey)
        let zai = try ZaiUsageAPI.makeSnapshot(from: response)
        return ProviderSnapshot(
            id: .zai,
            plan: zai.planLabel,
            windows: zai.windows,
            fetchedAt: zai.fetchedAt
        )
    }

    // MARK: - Claude Code

    private static func fetchClaude() async throws -> ProviderSnapshot {
        let credentials = try await ClaudeCredentialStore.load()

        var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.setValue("Bearer \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // The usage endpoint throttles clients that don't identify as Claude Code.
        request.setValue("claude-code/2.0.0", forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw ProviderError.network("Couldn't reach Anthropic. Check your connection.")
        }

        guard let http = response as? HTTPURLResponse else {
            throw ProviderError.network("Anthropic returned no response.")
        }
        switch http.statusCode {
        case 200...299:
            break
        case 401, 403:
            throw ProviderError.auth("Claude Code's login expired. Open Claude Code to refresh it.")
        case 429:
            throw ProviderError.rateLimited("Claude usage is rate-limited. Try again in a few minutes.")
        default:
            throw ProviderError.http(http.statusCode, nil)
        }

        guard let root = JSON.object(data) else {
            throw ProviderError.decoding("Couldn't read Claude's usage response.")
        }

        var windows: [UsageWindow] = []
        var hasSession = false
        var hasWeekly = false

        if let fiveHour = JSON.dictionary(root["five_hour"]),
           let percent = JSON.number(fiveHour["utilization"]) {
            let reset = QuotaFormat.isoDate(fiveHour["resets_at"])
            if percent > 0 || reset != nil {
                hasSession = true
                windows.append(
                    UsageWindow(
                        id: "claude-session",
                        kind: .session,
                        title: "5-hour window",
                        detail: "Claude plan window",
                        percent: percent,
                        resetLabel: reset.flatMap { QuotaFormat.countdown(to: $0) }
                    )
                )
            }
        }

        if let sevenDay = JSON.dictionary(root["seven_day"]),
           let percent = JSON.number(sevenDay["utilization"]) {
            let reset = QuotaFormat.isoDate(sevenDay["resets_at"])
            hasWeekly = true
            windows.append(
                UsageWindow(
                    id: "claude-weekly",
                    kind: .weekly,
                    title: "Weekly window",
                    detail: "All models",
                    percent: percent,
                    resetLabel: reset.flatMap { QuotaFormat.countdown(to: $0) }
                )
            )
        }

        if let limits = JSON.array(root["limits"]) {
            for (index, limit) in limits.enumerated() {
                let kind = (JSON.string(limit["kind"]) ?? "").lowercased()
                let percent = JSON.number(limit["percent"]) ?? 0
                let reset = QuotaFormat.isoDate(limit["resets_at"])

                if kind == "session", !hasSession {
                    if percent > 0 || reset != nil {
                        hasSession = true
                        windows.append(
                            UsageWindow(
                                id: "claude-session",
                                kind: .session,
                                title: "5-hour window",
                                detail: "Claude plan window",
                                percent: percent,
                                resetLabel: reset.flatMap { QuotaFormat.countdown(to: $0) }
                            )
                        )
                    }
                } else if kind == "weekly_all", !hasWeekly {
                    hasWeekly = true
                    windows.append(
                        UsageWindow(
                            id: "claude-weekly",
                            kind: .weekly,
                            title: "Weekly window",
                            detail: "All models",
                            percent: percent,
                            resetLabel: reset.flatMap { QuotaFormat.countdown(to: $0) }
                        )
                    )
                } else if kind == "weekly_scoped", percent > 0 {
                    let scope = JSON.dictionary(limit["scope"])
                    let model = JSON.dictionary(scope?["model"])
                    let name = JSON.string(model?["display_name"]) ?? "Model"
                    windows.append(
                        UsageWindow(
                            id: "claude-scoped-\(index)",
                            kind: .weekly,
                            title: "\(name) weekly",
                            detail: "Model-specific limit",
                            percent: percent,
                            resetLabel: reset.flatMap { QuotaFormat.countdown(to: $0) }
                        )
                    )
                }
            }
        }

        guard !windows.isEmpty else {
            throw ProviderError.decoding("Claude didn't report any usage windows.")
        }
        windows.sort { lhs, rhs in
            lhs.kind.rawValue == rhs.kind.rawValue
                ? lhs.percent > rhs.percent
                : lhs.kind.rawValue < rhs.kind.rawValue
        }

        return ProviderSnapshot(
            id: .claude,
            plan: credentials.plan,
            windows: windows,
            fetchedAt: Date()
        )
    }

    // MARK: - Codex

    private static func fetchCodex() async throws -> ProviderSnapshot {
        let credentials = try CodexCredentialStore.load()

        var request = URLRequest(url: URL(string: "https://chatgpt.com/backend-api/wham/usage")!)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.setValue("Bearer \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let accountID = credentials.accountID, !accountID.isEmpty {
            request.setValue(accountID, forHTTPHeaderField: "ChatGPT-Account-Id")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw ProviderError.network("Couldn't reach ChatGPT. Check your connection.")
        }

        guard let http = response as? HTTPURLResponse else {
            throw ProviderError.network("ChatGPT returned no response.")
        }
        switch http.statusCode {
        case 200...299:
            break
        case 401, 403:
            throw ProviderError.auth("Codex's login expired. Run codex login.")
        case 429:
            throw ProviderError.rateLimited("Codex usage is rate-limited. Try again in a few minutes.")
        default:
            throw ProviderError.http(http.statusCode, nil)
        }

        guard let root = JSON.object(data) else {
            throw ProviderError.decoding("Couldn't read Codex's usage response.")
        }

        var windows: [UsageWindow] = []

        func appendWindow(_ raw: Any?, id: String, fallbackTitle: String) {
            guard let window = JSON.dictionary(raw),
                  let percent = JSON.number(window["used_percent"]) else { return }
            let seconds = JSON.int(window["limit_window_seconds"]) ?? 0
            let reset = QuotaFormat.epochDate(JSON.number(window["reset_at"]))
            let kind: UsageWindow.Kind
            let title: String
            if seconds > 0 && seconds <= 6 * 3_600 {
                kind = .session
                title = "5-hour window"
            } else if seconds >= 6 * 86_400 {
                kind = .weekly
                title = "Weekly window"
            } else {
                kind = .other
                title = fallbackTitle
            }
            windows.append(
                UsageWindow(
                    id: id,
                    kind: kind,
                    title: title,
                    detail: "ChatGPT plan window",
                    percent: percent,
                    resetLabel: reset.flatMap { QuotaFormat.countdown(to: $0) }
                )
            )
        }

        let rateLimit = JSON.dictionary(root["rate_limit"])
        appendWindow(rateLimit?["primary_window"], id: "codex-primary", fallbackTitle: "Session")
        appendWindow(rateLimit?["secondary_window"], id: "codex-secondary", fallbackTitle: "Weekly")

        if let extras = JSON.array(root["additional_rate_limits"]) {
            for (index, extra) in extras.enumerated() {
                let title = JSON.string(extra["label"]) ?? JSON.string(extra["name"]) ?? "Additional limit"
                let window = JSON.dictionary(extra["window"])
                    ?? JSON.dictionary(extra["rate_limit"])
                    ?? JSON.dictionary(extra["limit"])
                appendWindow(window, id: "codex-extra-\(index)", fallbackTitle: title)
            }
        }

        guard !windows.isEmpty else {
            throw ProviderError.decoding("Codex didn't report any usage windows.")
        }
        windows.sort { lhs, rhs in
            lhs.kind.rawValue == rhs.kind.rawValue
                ? lhs.percent > rhs.percent
                : lhs.kind.rawValue < rhs.kind.rawValue
        }

        return ProviderSnapshot(
            id: .codex,
            plan: QuotaFormat.planLabel(JSON.string(root["plan_type"])),
            windows: windows,
            fetchedAt: Date()
        )
    }

    // MARK: - Antigravity

    private static func fetchAntigravity() async throws -> ProviderSnapshot {
        guard let agy = LocalPaths.agyBinary() else {
            throw ProviderError.notConfigured("The Antigravity CLI (agy) isn't installed. Sign in with agy first.")
        }

        let result = try await ProcessRunner.run(agy, ["usage", "--json"], timeout: 30)
        guard result.status == 0 else {
            let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw ProviderError.command(
                message.isEmpty ? "agy usage failed. Sign in with agy first." : message
            )
        }

        guard let data = result.stdout.data(using: .utf8),
              let root = JSON.object(data),
              let command = JSON.dictionary(root["command"]),
              let payload = JSON.dictionary(command["data"]),
              let groups = JSON.array(payload["groups"]) else {
            throw ProviderError.decoding("Couldn't read Antigravity's usage output.")
        }

        if let status = JSON.string(root["status"]), status.uppercased() != "SUCCESS" {
            throw ProviderError.command("Antigravity returned \(status). Sign in with agy again.")
        }

        var windows: [UsageWindow] = []

        for group in groups {
            let groupName = JSON.string(group["name"]) ?? "Antigravity"
            let shortGroup = groupName
                .replacingOccurrences(of: " Models", with: "")
                .replacingOccurrences(of: " models", with: "")
                .replacingOccurrences(of: " and ", with: " & ")
            var groupWindows: [UsageWindow] = []

            for (index, bucket) in (JSON.array(group["buckets"]) ?? []).enumerated() {
                if JSON.bool(bucket["disabled"]) == true { continue }
                guard let remaining = JSON.number(bucket["remaining_fraction"]) else { continue }
                let percent = (1 - remaining) * 100
                let window = (JSON.string(bucket["window"]) ?? "").lowercased()
                let kind: UsageWindow.Kind
                let label: String
                switch window {
                case "5h":
                    kind = .session
                    label = "5-hour"
                case "weekly":
                    kind = .weekly
                    label = "Weekly"
                default:
                    kind = .other
                    label = QuotaFormat.planLabel(window) ?? "Limit"
                }
                let reset = QuotaFormat.isoDate(bucket["reset_time"])
                groupWindows.append(
                    UsageWindow(
                        id: "agy-\(groupName)-\(index)",
                        kind: kind,
                        title: "\(shortGroup) · \(label)",
                        detail: "Code Assist quota",
                        percent: percent,
                        resetLabel: reset.flatMap { QuotaFormat.countdown(to: $0) }
                    )
                )
            }

            groupWindows.sort { $0.kind.rawValue < $1.kind.rawValue }
            windows.append(contentsOf: groupWindows)
        }

        guard !windows.isEmpty else {
            throw ProviderError.decoding(
                "Antigravity didn't report any available quota. Its limits may be disabled."
            )
        }

        return ProviderSnapshot(
            id: .antigravity,
            plan: nil,
            windows: windows,
            fetchedAt: Date()
        )
    }

    // MARK: - Grok Build

    private static func fetchGrok() async throws -> ProviderSnapshot {
        let credentials = try GrokCredentialStore.load()

        var request = URLRequest(url: URL(string: "https://cli-chat-proxy.grok.com/v1/billing?format=credits")!)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.setValue("Bearer \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("xai-grok-cli", forHTTPHeaderField: "X-XAI-Token-Auth")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw ProviderError.network("Couldn't reach the Grok billing service.")
        }

        guard let http = response as? HTTPURLResponse else {
            throw ProviderError.network("The Grok billing service returned no response.")
        }
        switch http.statusCode {
        case 200...299:
            break
        case 401, 403:
            throw ProviderError.auth("Grok Build's login expired. Run grok login.")
        case 429:
            throw ProviderError.rateLimited("Grok usage is rate-limited. Try again in a few minutes.")
        default:
            throw ProviderError.http(http.statusCode, nil)
        }

        guard let root = JSON.object(data) else {
            throw ProviderError.decoding("Couldn't read Grok's billing response.")
        }
        let config = JSON.dictionary(root["config"]) ?? root

        var percent = JSON.number(config["creditUsagePercent"])
        if percent == nil,
           let used = JSON.number(JSON.dictionary(config["onDemandUsed"])?["val"]),
           let cap = JSON.number(JSON.dictionary(config["onDemandCap"])?["val"]),
           cap > 0 {
            percent = used / cap * 100
        }
        guard let percent else {
            throw ProviderError.decoding("Grok billing didn't report usage.")
        }

        let period = JSON.dictionary(config["currentPeriod"])
        let start = QuotaFormat.isoDate(period?["start"])
        let end = QuotaFormat.isoDate(period?["end"]) ?? QuotaFormat.isoDate(config["billingPeriodEnd"])

        var kind = UsageWindow.Kind.weekly
        var title = "Weekly credits"
        if let start, let end {
            let days = end.timeIntervalSince(start) / 86_400
            if days > 20 {
                kind = .monthly
                title = "Monthly credits"
            } else if days > 0 && days < 1.5 {
                kind = .session
                title = "Session credits"
            }
        }

        var plan = QuotaFormat.planLabel(JSON.string(config["subscriptionTier"]))
            ?? QuotaFormat.planLabel(JSON.string(root["subscriptionTier"]))
        if plan == nil {
            plan = await grokPlan(accessToken: credentials.accessToken)
        }
        plan = plan ?? credentials.plan

        return ProviderSnapshot(
            id: .grok,
            plan: plan,
            windows: [
                UsageWindow(
                    id: "grok-credits",
                    kind: kind,
                    title: title,
                    detail: "Grok Build credits",
                    percent: percent,
                    resetLabel: end.flatMap { QuotaFormat.countdown(to: $0) }
                ),
            ],
            fetchedAt: Date()
        )
    }

    /// The credits response usually omits the plan name; the user endpoint
    /// carries it. This is best-effort so a failure doesn't hide usage.
    private static func grokPlan(accessToken: String) async -> String? {
        var request = URLRequest(
            url: URL(string: "https://cli-chat-proxy.grok.com/v1/user?include=subscription")!
        )
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("xai-grok-cli", forHTTPHeaderField: "X-XAI-Token-Auth")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let root = JSON.object(data),
              let tier = JSON.string(root["subscriptionTier"]) else {
            return nil
        }
        return QuotaFormat.planLabel(
            tier.replacingOccurrences(of: "SUBSCRIPTION_TIER_", with: "")
        )
    }
}
