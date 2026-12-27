import Foundation

// MARK: - Z.ai quota API

struct ZaiQuotaResponse: Decodable {
    let success: Bool?
    let code: Int?
    let msg: String?
    let data: ZaiQuotaPayload?
}

struct ZaiQuotaPayload: Decodable {
    let level: String?
    let limits: [ZaiQuotaLimit]?
}

struct ZaiQuotaLimit: Decodable {
    let type: String?
    let rawType: String?
    let unit: Int?
    let number: Int?
    let usage: Double?
    let currentValue: Double?
    let remaining: Double?
    let percentage: Double?
    let nextResetTime: Double?
    let usageDetails: [ZaiUsageDetail]?
}

struct ZaiUsageDetail: Decodable {
    let modelCode: String?
    let usage: Double?
}

struct ZaiSnapshot {
    let level: String?
    let windows: [UsageWindow]
    let fetchedAt: Date

    var planLabel: String? {
        guard let level, !level.isEmpty else { return nil }
        return level.prefix(1).uppercased() + level.dropFirst()
    }
}

enum UsageError: LocalizedError {
    case invalidKey
    case noCodingPlan(String)
    case apiMessage(String)
    case http(Int)
    case network
    case decoding
    case empty

    var errorDescription: String? {
        switch self {
        case .invalidKey:
            return "The API key was rejected. Update it in Settings."
        case .noCodingPlan(let message):
            return message.isEmpty ? "This key has no active GLM Coding Plan." : message
        case .apiMessage(let message):
            return message
        case .http(let status):
            return "Z.ai returned HTTP \(status). Try again in a moment."
        case .network:
            return "Couldn't reach api.z.ai. Check your internet connection."
        case .decoding:
            return "Unexpected response from Z.ai. The usage API may have changed."
        case .empty:
            return "Z.ai didn't return any usage data."
        }
    }
}

enum ZaiUsageAPI {
    /// Undocumented endpoint used by z.ai's own coding-plan usage page.
    private static let endpoint = URL(string: "https://api.z.ai/api/monitor/usage/quota/limit")!

    static func fetch(apiKey: String) async throws -> ZaiQuotaResponse {
        do {
            return try await performRequest(apiKey: apiKey, useBearer: true)
        } catch UsageError.invalidKey {
            // Some community tools report that this host also accepts the raw
            // key without the "Bearer" prefix. Retry once before giving up.
            return try await performRequest(apiKey: apiKey, useBearer: false)
        }
    }

    private static func performRequest(apiKey: String, useBearer: Bool) async throws -> ZaiQuotaResponse {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.setValue(useBearer ? "Bearer \(apiKey)" : apiKey, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("AIUsageMenuBar/2.0", forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw UsageError.network
        }

        guard let http = response as? HTTPURLResponse else { throw UsageError.network }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw UsageError.invalidKey
        }
        if !(200...299).contains(http.statusCode) {
            if let decoded = try? JSONDecoder().decode(ZaiQuotaResponse.self, from: data) {
                throw error(from: decoded, status: http.statusCode)
            }
            throw UsageError.http(http.statusCode)
        }

        guard let decoded = try? JSONDecoder().decode(ZaiQuotaResponse.self, from: data) else {
            throw UsageError.decoding
        }
        if decoded.success == false {
            throw error(from: decoded, status: http.statusCode)
        }
        return decoded
    }

    static func makeSnapshot(from response: ZaiQuotaResponse) throws -> ZaiSnapshot {
        guard let payload = response.data, let limits = payload.limits, !limits.isEmpty else {
            throw UsageError.empty
        }
        let windows = limits.enumerated().compactMap { index, limit in
            makeWindow(from: limit, index: index)
        }.sorted { lhs, rhs in
            lhs.kind == rhs.kind ? lhs.percent > rhs.percent : lhs.kind.rawValue < rhs.kind.rawValue
        }
        guard !windows.isEmpty else { throw UsageError.empty }
        return ZaiSnapshot(level: payload.level, windows: windows, fetchedAt: Date())
    }

    private static func makeWindow(from limit: ZaiQuotaLimit, index: Int) -> UsageWindow? {
        let raw = (limit.rawType ?? limit.type ?? "").uppercased()
        let isToken = raw.contains("TOKEN")
        let isTime = raw.contains("TIME") || raw.contains("MCP") || raw.contains("CALL")
        guard isToken || isTime else { return nil }

        let kind: UsageWindow.Kind
        if isToken {
            switch limit.unit {
            case 3: kind = .session
            case 6: kind = .weekly
            case 5: kind = .monthly
            default: kind = .other
            }
        } else {
            kind = .monthly
        }

        let total = limit.usage ?? 0
        let used = limit.currentValue ?? 0
        let computed = total > 0 ? used / total * 100 : 0
        let percent = min(100, max(0, limit.percentage ?? computed))

        let title: String
        let detail: String
        if isToken {
            switch kind {
            case .session: title = "5-hour window"
            case .weekly: title = "Weekly window"
            case .monthly: title = "Monthly tokens"
            case .other: title = "Token quota"
            }
            detail = total > 0
                ? "\(QuotaFormat.compactNumber(used)) / \(QuotaFormat.compactNumber(total)) tokens"
                : "\(Int(percent.rounded()))% of quota"
        } else {
            title = "Monthly tools"
            detail = total > 0
                ? "\(QuotaFormat.integer(used)) / \(QuotaFormat.integer(total)) calls"
                : "\(Int(percent.rounded()))% of quota"
        }

        let resetLabel: String?
        if let milliseconds = limit.nextResetTime, milliseconds > 0 {
            resetLabel = QuotaFormat.countdown(to: Date(timeIntervalSince1970: milliseconds / 1000))
        } else if kind == .monthly {
            resetLabel = "monthly"
        } else {
            resetLabel = nil
        }

        return UsageWindow(
            id: "zai-\(kind.rawValue)-\(index)",
            kind: kind,
            title: title,
            detail: detail,
            percent: percent,
            resetLabel: resetLabel,
            isSecondary: !isToken
        )
    }

    private static func error(from response: ZaiQuotaResponse, status: Int) -> UsageError {
        let message = (response.msg ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = message.lowercased()
        if lower.contains("coding plan") || lower.contains("subscription") || lower.contains("套餐") {
            return .noCodingPlan(message)
        }
        if lower.contains("auth") || lower.contains("token") || lower.contains("api key")
            || lower.contains("login") || lower.contains("permission") || lower.contains("forbidden")
            // Z.ai sometimes answers in Chinese, e.g. "身份验证失败。" (authentication failed).
            || ["身份验证", "认证", "鉴权", "令牌", "未授权", "无权限", "登录"].contains(where: message.contains) {
            return .invalidKey
        }
        if !message.isEmpty { return .apiMessage(message) }
        return .http(status)
    }
}
