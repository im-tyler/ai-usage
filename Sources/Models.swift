import Foundation

// MARK: - Providers

enum ProviderID: String, CaseIterable, Identifiable, Codable {
    case claude
    case codex
    case antigravity
    case zai
    case grok

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        case .zai: return "Z.ai Coding Plan"
        case .grok: return "Grok Build"
        }
    }

    /// Tiny badge used in the menu bar when this provider is the most constrained.
    var shortCode: String {
        switch self {
        case .claude: return "Cl"
        case .codex: return "Cx"
        case .antigravity: return "Ag"
        case .zai: return "Z"
        case .grok: return "Gk"
        }
    }

    var symbol: String {
        switch self {
        case .claude: return "brain.head.profile"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .antigravity: return "paperplane"
        case .zai: return "sparkles"
        case .grok: return "bolt"
        }
    }

    var order: Int {
        switch self {
        case .claude: return 0
        case .codex: return 1
        case .antigravity: return 2
        case .zai: return 3
        case .grok: return 4
        }
    }

    var signInHint: String {
        switch self {
        case .claude: return "Sign in with the claude CLI."
        case .codex: return "Run codex login."
        case .antigravity: return "Sign in with the agy CLI."
        case .zai: return "Add an API key below."
        case .grok: return "Run grok login."
        }
    }

    var dashboardURL: URL? {
        switch self {
        case .claude:
            return URL(string: "https://claude.ai/settings/usage")
        case .zai:
            return URL(string: "https://z.ai/manage-apikey/coding-plan/personal/usage")
        case .codex, .antigravity, .grok:
            return nil
        }
    }
}

// MARK: - Usage windows

struct UsageWindow: Identifiable {
    enum Kind: Int {
        case session = 0
        case weekly = 1
        case monthly = 2
        case other = 3
    }

    let id: String
    let kind: Kind
    let title: String
    let detail: String
    let percent: Double
    let resetLabel: String?
    let disabled: Bool

    init(
        id: String,
        kind: Kind = .other,
        title: String,
        detail: String,
        percent: Double,
        resetLabel: String? = nil,
        disabled: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.detail = detail
        self.percent = min(100, max(0, percent))
        self.resetLabel = resetLabel
        self.disabled = disabled
    }
}

struct ProviderSnapshot: Identifiable {
    let id: ProviderID
    let plan: String?
    let windows: [UsageWindow]
    let fetchedAt: Date

    var name: String { id.displayName }

    var maxPercent: Double {
        windows.filter { !$0.disabled }.map(\.percent).max() ?? 0
    }

    /// The window worth showing at a glance: the 5-hour window when there is
    /// one, otherwise whichever window is closest to its limit.
    var primaryWindow: UsageWindow? {
        let usable = windows.filter { !$0.disabled }
        return usable.first(where: { $0.kind == .session })
            ?? usable.max(by: { $0.percent < $1.percent })
    }
}

// MARK: - Formatting

enum QuotaFormat {
    static func compactNumber(_ value: Double) -> String {
        let value = max(0, value)
        let units: [(Double, String)] = [
            (1_000_000_000, "B"),
            (1_000_000, "M"),
            (1_000, "K"),
        ]
        for (threshold, suffix) in units where value >= threshold {
            let scaled = value / threshold
            let text: String
            if scaled >= 100 {
                text = String(format: "%.0f", scaled)
            } else if scaled >= 10 {
                text = String(format: "%.1f", scaled)
            } else {
                text = String(format: "%.2f", scaled)
            }
            return trimmingZeros(text) + suffix
        }
        return String(format: "%.0f", value)
    }

    static func integer(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? String(Int(value))
    }

    static func countdown(to date: Date) -> String? {
        let seconds = date.timeIntervalSinceNow
        if seconds <= 0 { return "resetting now" }
        let totalMinutes = Int(seconds / 60)
        let days = totalMinutes / 1_440
        let hours = (totalMinutes % 1_440) / 60
        let minutes = totalMinutes % 60
        if days > 0 { return "resets in \(days)d \(hours)h" }
        if hours > 0 { return "resets in \(hours)h \(minutes)m" }
        return "resets in \(max(1, minutes))m"
    }

    static func planLabel(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        let cleaned = raw
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespaces)
            .lowercased()
        guard !cleaned.isEmpty else { return nil }
        return cleaned
            .split(separator: " ")
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }

    static func isoDate(_ value: Any?) -> Date? {
        guard let string = value as? String, !string.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: string) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: string)
    }

    static func epochDate(_ value: Double?) -> Date? {
        guard let value, value > 0 else { return nil }
        // Codex and some other APIs use seconds; Z.ai uses milliseconds.
        return Date(timeIntervalSince1970: value > 10_000_000_000 ? value / 1_000 : value)
    }

    private static func trimmingZeros(_ text: String) -> String {
        guard text.contains(".") else { return text }
        var result = text
        while result.hasSuffix("0") { result.removeLast() }
        if result.hasSuffix(".") { result.removeLast() }
        return result
    }
}
