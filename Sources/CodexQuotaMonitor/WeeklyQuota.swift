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
}

// 分配计划只缩短使用建议的时间范围，不修改服务端的周窗口。
struct WeeklyAllocation {
    static let validDays = 1...7
    static let defaultDays = validDays.upperBound

    let days: Int
    let duration: TimeInterval
    let end: Date

    init(reset: Date, days: Int = defaultDays) {
        self.days = Self.validDays.contains(days) ? days : Self.defaultDays
        duration = TimeInterval(self.days * 86_400)
        end = reset.addingTimeInterval(duration - QuotaWindow.Period.week.duration)
    }

    func remaining(at now: Date) -> Double? {
        guard now < end else { return nil }
        return min(100, end.timeIntervalSince(now) / duration * 100)
    }

    func nextChange(after now: Date) -> Date? {
        for hours in [24.0, 1.0, 0.0] {
            let boundary = end.addingTimeInterval(-hours * 3_600)
            if boundary > now { return boundary }
        }
        return nil
    }
}

enum QuotaStatus: String {
    case surplus = "有富余"
    case expiring = "周额度即将重置"
    case onTrack = "符合计划"
    case overPlan = "超计划"
    case planEnded = "计划已结束"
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
    let allocation: WeeklyAllocation?
    let plannedRemaining: Double?
    let message: String?

    private let weeklyQuota: QuotaWindow?
    private let difference: Double?

    var actualRemaining: Double? { weeklyQuota?.actualRemaining }
    var planEnded: Bool { allocation != nil && plannedRemaining == nil }

    init(weeklyQuota: QuotaWindow?, fiveHourQuota: QuotaWindow?, now: Date,
         plan: MembershipPlan? = nil, membershipExpiresAt: Date? = nil, error: String? = nil,
         provider: ProviderID = .codex, wallet: Wallet? = nil, allocationDays: Int = WeeklyAllocation.defaultDays) {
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
        guard let quota = weeklyQuota, quota.reset.map({ now >= $0 }) != true else {
            let loading = provider == .codex && self.fiveHourQuota == nil
            status = error == nil ? (loading ? .loading : .unrated) : .unavailable
            self.weeklyQuota = nil
            allocation = nil
            plannedRemaining = nil
            difference = nil
            message = error ?? (loading ? "正在读取 Codex 周额度…" : nil)
            return
        }

        self.weeklyQuota = quota

        // 查询失败时仍可查看本周期的缓存，但不把旧额度当作最新的进度判断。
        if let error {
            status = .unavailable
            allocation = nil
            plannedRemaining = nil
            difference = nil
            message = "\(error)\n上次读取 \(Self.time(quota.fetchedAt))"
            return
        }

        guard let reset = quota.reset else {
            status = .unrated
            allocation = nil
            plannedRemaining = nil
            difference = nil
            message = nil
            return
        }

        let schedule = WeeklyAllocation(reset: reset, days: allocationDays)
        allocation = schedule
        plannedRemaining = schedule.remaining(at: now)
        // 图标和面板共用按一位小数判定的状态，圆弧长度保留原始精度。
        func gap(_ target: Double) -> Double { ((quota.actualRemaining - target) * 10).rounded() / 10 }
        difference = plannedRemaining.map(gap)
        message = nil

        // 周重置提醒仍按完整一周的进度判断，短计划结束后也能收到提醒。
        if reset.timeIntervalSince(now) <= 86_400,
           let weeklyTarget = WeeklyAllocation(reset: reset).remaining(at: now), gap(weeklyTarget) >= 5 {
            status = .expiring
        } else if let difference {
            status = difference == 0 ? .onTrack : (difference > 0 ? .surplus : .overPlan)
        } else {
            status = .planEnded
        }
    }

    var timeBalance: String? {
        guard let difference, let allocation else { return nil }
        guard difference != 0 else { return "刚刚好" }

        let prefix = difference > 0 ? "富余约" : "透支约"
        let hours = abs(difference) / 100 * allocation.duration / 3_600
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
        guard let actualRemaining, let allocation, !planEnded else { return ("日均可用", "—") }
        let hours = allocation.end.timeIntervalSince(asOf) / 3_600
        if hours >= 24 {
            return ("日均可用", Self.percent(actualRemaining / (hours / 24)))
        }
        if hours >= 1 {
            return ("每小时可用", Self.percent(actualRemaining / hours))
        }
        return (allocation.days == WeeklyAllocation.defaultDays ? "到期前可用" : "计划结束前可用",
                Self.percent(actualRemaining))
    }

    private var weeklyForecast: Detail {
        guard let quota = weeklyQuota, let reset = quota.reset, status != .unavailable else { return ("本周预测", "—") }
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
        var rows: [Detail] = [("剩余额度", actualRemaining.map(Self.percent) ?? "—")]
        if !planEnded {
            let days = allocation?.days ?? WeeklyAllocation.defaultDays
            let label = days == WeeklyAllocation.defaultDays ? "理论剩余" : "理论剩余（\(days) 天计划）"
            rows.append((label, plannedRemaining.map { String(format: "%.1f%%", $0) } ?? "—"))
            rows.append(usageTarget)
        }
        rows.append(weeklyForecast)
        rows.append(("重置时间", weeklyQuota?.reset.map { Self.time($0) } ?? "未知"))
        return rows
    }

    var fiveHourDetails: [Detail]? {
        guard let fiveHourQuota else { return nil }
        return [
            ("剩余额度", Self.percent(fiveHourQuota.actualRemaining)),
            ("重置时间", fiveHourQuota.reset.map { Self.time($0, format: "HH:mm") } ?? "未知")
        ]
    }

    var accessibilityValue: String {
        let summary = planEnded ? QuotaStatus.planEnded.rawValue : timeBalance.map { "\($0)，\(comparison)" } ?? message
        let notice = status == .expiring || status == .unavailable ? status.rawValue : nil
        let header = [plan?.displayName, countdown?.accessibilityLabel, notice, summary].compactMap { $0 }
        var values = header
        if let weeklyQuota {
            if allocation != nil {
                values += details.map { "\($0.label) \($0.value)" }
            } else {
                values += ["周额度剩余 \(Self.percent(weeklyQuota.actualRemaining))",
                           weeklyQuota.reset.map { "重置时间 \(Self.time($0))" } ?? "重置时间未知"]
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
