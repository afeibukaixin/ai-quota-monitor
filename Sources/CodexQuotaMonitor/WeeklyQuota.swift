import Foundation

struct QuotaWindow: Sendable {
    enum Period: Int, Sendable {
        case week = 10_080
        case fiveHours = 300

        var duration: TimeInterval { TimeInterval(rawValue * 60) }
    }

    let period: Period
    let used: Double
    let reset: Date?
    let fetchedAt: Date

    var actualRemaining: Double { 100 - used }

    // 以服务端的重置时间为准，剩余时间占整个周期的比例即为理论剩余。
    func plannedRemaining(at now: Date) -> Double? {
        guard let reset else { return nil }
        let remainingTime = reset.timeIntervalSince(now)
        return min(100, max(0, remainingTime / period.duration * 100))
    }
}

enum QuotaStatus: String {
    case surplus = "有富余"
    case expiring = "周额度即将重置"
    case onTrack = "符合计划"
    case overPlan = "超计划"
    case unrated = "剩余额度"
    case unavailable = "数据未更新"
    case loading = "读取中"
}

struct QuotaDisplay {
    typealias Detail = (label: String, value: String)

    let asOf: Date
    let plan: MembershipPlan?
    let countdown: QuotaCountdown?
    let provider: ProviderID
    let wallet: Wallet?
    let status: QuotaStatus
    let fiveHourQuota: QuotaWindow?
    let plannedRemaining: Double?
    let message: String?

    private let weeklyQuota: QuotaWindow?
    private let difference: Double?
    private let hoursUntilReset: Double

    var actualRemaining: Double? { weeklyQuota?.actualRemaining }

    init(weeklyQuota: QuotaWindow?, fiveHourQuota: QuotaWindow?, now: Date,
         plan: MembershipPlan? = nil, membershipExpiresAt: Date? = nil, error: String? = nil,
         provider: ProviderID = .codex, wallet: Wallet? = nil) {
        self.provider = provider
        self.wallet = wallet
        asOf = now
        self.plan = plan
        countdown = QuotaCountdown(provider: provider, expiresAt: membershipExpiresAt,
                                   weekReset: error == nil ? weeklyQuota?.reset : nil, now: now)
        self.fiveHourQuota = fiveHourQuota.flatMap { window in
            if let reset = window.reset, now >= reset { return nil }
            return window
        }
        hoursUntilReset = max(0, (weeklyQuota?.reset?.timeIntervalSince(now) ?? 0) / 3_600)
        guard let quota = weeklyQuota, quota.reset.map({ now >= $0 }) != true else {
            let loading = provider == .codex && self.fiveHourQuota == nil
            status = error == nil ? (loading ? .loading : .unrated) : .unavailable
            self.weeklyQuota = nil
            plannedRemaining = nil
            difference = nil
            message = error ?? (loading ? "正在读取 Codex 周额度…" : nil)
            return
        }

        self.weeklyQuota = quota
        let planned = quota.plannedRemaining(at: now)
        plannedRemaining = planned

        // 查询失败时仍可查看本周期的缓存，但不把旧额度当作最新的进度判断。
        if let error {
            status = .unavailable
            difference = nil
            message = "\(error)\n上次读取 \(Self.time(quota.fetchedAt))"
            return
        }

        guard let planned else {
            status = .unrated
            difference = nil
            message = nil
            return
        }

        // 图标和面板共用按一位小数判定的状态，圆弧长度保留原始精度。
        let gap = ((quota.actualRemaining - planned) * 10).rounded() / 10
        difference = gap
        message = nil
        if hoursUntilReset <= 24 && gap >= 5 {
            status = .expiring
        } else if gap > 0 {
            status = .surplus
        } else if gap < 0 {
            status = .overPlan
        } else {
            status = .onTrack
        }
    }

    var timeBalance: String? {
        guard let difference else { return nil }
        guard difference != 0 else { return "刚刚好" }

        // 与副标题使用同一份差额，每个百分点相当于 168 小时的 1%。
        let prefix = difference > 0 ? "富余约" : "透支约"
        let hours = abs(difference) / 100 * QuotaWindow.Period.week.duration / 3_600
        if hours < 1 { return "\(prefix) \(Int((hours * 60).rounded())) 分钟" }
        let roundedHours = Int(hours.rounded())
        let days = roundedHours / 24
        let remainder = roundedHours % 24
        if days == 0 { return "\(prefix) \(remainder) 小时" }
        if remainder == 0 { return "\(prefix) \(days) 天" }
        return "\(prefix) \(days) 天 \(remainder) 小时"
    }

    var comparison: String {
        guard let difference else { return status.rawValue }
        if difference == 0 { return "与计划相差 0.0 个百分点" }
        let direction = difference > 0 ? "比计划多剩" : "比计划少剩"
        return "\(direction) \(String(format: "%.1f", abs(difference))) 个百分点"
    }

    // 以周总额度为分母。按剩余时间均摊，最后一小时直接展示还可使用的全部额度。
    private var usageTarget: Detail {
        guard let actualRemaining, difference != nil else { return ("日均可用", "—") }
        if hoursUntilReset >= 24 {
            return ("日均可用", Self.percent(actualRemaining / (hoursUntilReset / 24)))
        }
        if hoursUntilReset >= 1 {
            return ("每小时可用", Self.percent(actualRemaining / hoursUntilReset))
        }
        return ("到期前可用", Self.percent(actualRemaining))
    }

    private var weeklyForecast: Detail {
        guard let quota = weeklyQuota, let reset = quota.reset, difference != nil else { return ("本周预测", "—") }
        if quota.used == 100 { return ("本周预测", "本周额度已用完") }

        // 按读取时刻配对用量和已过时间，切换日均/小时显示时不把旧读数当作新样本。
        let duration = quota.period.duration
        let elapsed = duration - reset.timeIntervalSince(quota.fetchedAt)
        guard elapsed > 0, quota.used > 0 else { return ("本周预测", "暂无法预测") }
        let rate = quota.used / elapsed
        let projectedRemaining = 100 - rate * duration
        if (projectedRemaining * 10).rounded() == 0 {
            return ("本周预测", "预计重置时用完")
        }
        if projectedRemaining > 0 {
            return ("预计重置时剩余", Self.percent(projectedRemaining))
        }
        let exhaustion = quota.fetchedAt.addingTimeInterval(quota.actualRemaining / rate)
        return ("预计耗尽", Self.time(exhaustion))
    }

    var details: [Detail] {
        [
            ("剩余额度", actualRemaining.map(Self.percent) ?? "—"),
            ("理论剩余", plannedRemaining.map { String(format: "%.1f%%", $0) } ?? "—"),
            usageTarget,
            weeklyForecast,
            ("重置时间", weeklyQuota?.reset.map { Self.time($0) } ?? "未知")
        ]
    }

    var fiveHourDetails: [Detail]? {
        guard let fiveHourQuota else { return nil }
        return [
            ("剩余额度", Self.percent(fiveHourQuota.actualRemaining)),
            ("重置时间", fiveHourQuota.reset.map { Self.time($0, format: "HH:mm") } ?? "未知")
        ]
    }

    var accessibilityValue: String {
        let summary = timeBalance.map { "\($0)，\(comparison)" } ?? message
        let notice = status == .expiring || status == .unavailable ? status.rawValue : nil
        let header = [plan?.displayName, countdown?.accessibilityLabel, notice, summary].compactMap { $0 }
        var values = header
        if let weeklyQuota {
            if plannedRemaining != nil {
                values += details.map { "\($0.label) \($0.value)" }
            } else {
                values += ["周额度剩余 \(Self.percent(weeklyQuota.actualRemaining))", "重置时间未知"]
            }
        }
        if let fiveHourDetails {
            values.append("5 小时额度")
            values += fiveHourDetails.map { "\($0.label) \($0.value)" }
        }
        return values.joined(separator: "，") + "。" + (spokenRemark ?? "")
    }

    static func percent(_ number: Double) -> String {
        let rounded = (number * 10).rounded() / 10
        if number > 0 && rounded == 0 { return "<0.1%" }
        return String(format: rounded.rounded() == rounded ? "%.0f%%" : "%.1f%%", rounded)
    }

    static func time(_ date: Date, format: String = "M月d日 HH:mm") -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}
