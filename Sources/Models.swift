import Foundation

// MARK: - API models

struct QuotaResponse: Decodable {
    let success: Bool?
    let code: Int?
    let msg: String?
    let data: QuotaPayload?
}

struct QuotaPayload: Decodable {
    let level: String?
    let limits: [QuotaLimit]?
}

struct QuotaLimit: Decodable {
    let type: String?
    let rawType: String?
    let unit: Int?
    let number: Int?
    let usage: Double?
    let currentValue: Double?
    let remaining: Double?
    let percentage: Double?
    let nextResetTime: Double?
    let usageDetails: [UsageDetail]?
}

struct UsageDetail: Decodable {
    let modelCode: String?
    let usage: Double?
}

// MARK: - Display models

struct UsageWindow: Identifiable {
    enum Kind: Int, Comparable {
        case session = 0
        case weekly = 1
        case monthly = 2
        case other = 3

        static func < (lhs: Kind, rhs: Kind) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    let id: String
    let kind: Kind
    let title: String
    let detail: String
    let percent: Double
    let resetLabel: String?
}

struct UsageSnapshot {
    let level: String?
    let windows: [UsageWindow]
    let fetchedAt: Date

    /// The percentage shown in the menu bar. The 5-hour window is the one that
    /// throttles day-to-day work, so prefer it and fall back to weekly.
    var sessionPercent: Double? {
        windows.first(where: { $0.kind == .session })?.percent
            ?? windows.first(where: { $0.kind == .weekly })?.percent
            ?? windows.first?.percent
    }

    var planLabel: String? {
        guard let level, !level.isEmpty else { return nil }
        return level.prefix(1).uppercased() + level.dropFirst()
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

    private static func trimmingZeros(_ text: String) -> String {
        guard text.contains(".") else { return text }
        var result = text
        while result.hasSuffix("0") { result.removeLast() }
        if result.hasSuffix(".") { result.removeLast() }
        return result
    }
}
