import Foundation

enum ProviderID: String, CaseIterable, Identifiable, Sendable {
    case codex = "Codex"
    case antigravity = "Antigravity"
    case deepSeek = "DeepSeek"
    case claude = "Claude"
    case qwen = "Qwen"

    var id: Self { self }
    var showsMoney: Bool { self == .deepSeek || self == .qwen }
}

protocol QuotaProvider: Sendable {
    var id: ProviderID { get }
    func read() async throws -> ProviderSnapshot
}

// 只有百分比形式的已知窗口才参与双圆环和周预测，其他限制保留原始单位。
struct AdditionalLimit: Sendable {
    enum Remaining: Sendable {
        case count(Int)
        case percent(Double)

        var text: String {
            switch self {
            case .count(let value): "\(value) 次"
            case .percent(let value): QuotaDisplay.percent(value)
            }
        }
    }
    let label: String
    let remaining: Remaining
    let reset: Date?
}

struct QuotaGroup: Identifiable, Sendable {
    let id: String
    let name: String
    var weeklyQuota: QuotaWindow?
    var fiveHourQuota: QuotaWindow?
    var otherLimits: [AdditionalLimit] = []

    var isEmpty: Bool { weeklyQuota == nil && fiveHourQuota == nil && otherLimits.isEmpty }

    var resetDates: [Date] {
        [weeklyQuota?.reset, fiveHourQuota?.reset].compactMap { $0 } + otherLimits.compactMap(\.reset)
    }

    mutating func discardExpired(at now: Date) {
        if let reset = weeklyQuota?.reset, reset <= now { weeklyQuota = nil }
        if let reset = fiveHourQuota?.reset, reset <= now { fiveHourQuota = nil }
        otherLimits.removeAll { $0.reset.map { $0 <= now } ?? false }
    }
}

struct AccountBalance: Sendable {
    let currency: String
    let total, granted, toppedUp: Decimal

    func amount(_ value: Decimal) -> String { Self.format(value, currency: currency) }

    static func format(_ value: Decimal, currency: String) -> String {
        let symbol = currency == "CNY" ? "¥" : (currency == "USD" ? "$" : currency + " ")
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        if value > 0 && value < 0.01 { return "<\(symbol)0.01" }
        return symbol + (formatter.string(from: value as NSDecimalNumber) ?? "\(value)")
    }

    var displayTotal: String { amount(total) }
}

struct Wallet: Sendable {
    let isAvailable: Bool
    let balances: [AccountBalance]

    var primary: AccountBalance? { balances.first { $0.currency == "CNY" } ?? balances.first }
}

struct ProviderSnapshot: Sendable {
    let fetchedAt: Date
    var groups: [QuotaGroup] = []
    var plan: MembershipPlan?
    var membershipExpiresAt: Date?
    var wallet: Wallet?
    var aliyunBalance: AliyunBalance?
    var agyResets: [String: Date] = [:]
    var claudeState: ClaudeConnection?
    var sampledAt: Date?

    func selectedGroup(preference: String?) -> QuotaGroup? {
        groups.first { $0.id == preference }
            ?? groups.first { $0.name.localizedCaseInsensitiveContains("Gemini") }
            ?? groups.first
    }

    var nextReset: Date? { groups.flatMap(\.resetDates).min() }

    @discardableResult
    mutating func discardExpired(at now: Date) -> Bool {
        guard let reset = nextReset, reset <= now else { return false }
        for index in groups.indices { groups[index].discardExpired(at: now) }
        return true
    }
}
