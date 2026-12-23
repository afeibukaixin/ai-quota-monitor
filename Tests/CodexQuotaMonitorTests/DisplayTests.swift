import Foundation
import Testing
@testable import CodexQuotaMonitor

struct DisplayTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func week(_ remaining: Double, hours: Double? = 84) -> QuotaWindow {
        QuotaWindow(period: .week, used: 100 - remaining,
                    reset: hours.map { now.addingTimeInterval($0 * 3600) }, fetchedAt: now)
    }

    @Test(arguments: 1...7)
    func allocationUsesFixedWeeklyStart(_ days: Int) throws {
        let quota = week(100, hours: 168)
        let display = QuotaDisplay(weeklyQuota: quota, fiveHourQuota: nil, now: now, allocationDays: days)
        let allocation = try #require(display.allocation)
        #expect(allocation.end == now.addingTimeInterval(Double(days) * 86_400))
        #expect(display.plannedRemaining == 100)
        #expect(display.details[2].value == QuotaDisplay.percent(100 / Double(days)))
        #expect(display.details[3].label == "每小时可用")
        let expected = ["4.2%", "2.1%", "1.4%", "1%", "0.83%", "0.69%", "0.6%"]
        #expect(display.details[3].value == expected[days - 1])
        #expect(allocation.remaining(at: now.addingTimeInterval(allocation.duration / 2)) == 50)
        #expect(allocation.remaining(at: allocation.end) == nil)
        #expect(allocation.nextChange(after: allocation.end) == nil)
    }

    @Test func fiveDayBalanceAndWeeklyForecast() throws {
        let quota = week(70, hours: 120)
        let short = QuotaDisplay(weeklyQuota: quota, fiveHourQuota: nil, now: now, allocationDays: 5)
        let original = QuotaDisplay(weeklyQuota: quota, fiveHourQuota: nil, now: now)
        #expect(short.plannedRemaining == 60)
        #expect(short.timeBalance == "富余约 12 小时")
        #expect(short.comparison == "比计划多剩 10.0 个百分点")
        #expect(short.details[2].value == "23.3%")
        #expect(short.details[3].value == "0.97%")
        #expect(short.details[4].label == "预计耗尽")
        #expect(short.details[4].value == original.details[4].value)
        #expect(short.details.last?.value == original.details.last?.value)
        #expect(short.accessibilityValue.contains("5 天计划"))
        let over = QuotaDisplay(weeklyQuota: week(50, hours: 120), fiveHourQuota: nil, now: now, allocationDays: 5)
        #expect(over.timeBalance == "透支约 12 小时")
    }

    @Test func fiveDayPlanStartsWithSameDailyBudget() {
        let quota = week(100, hours: 168)
        for (hours, hourly) in [(1.0, "20%"), (5.0, "4%"), (8.0, "2.5%"), (24.0, "0.83%")] {
            let display = QuotaDisplay(weeklyQuota: quota, fiveHourQuota: nil, now: now,
                                       allocationDays: 5, workHoursPerDay: hours)
            #expect(display.accessibilityValue.contains("日均可用 20%，每小时可用 \(hourly)"))
            #expect(display.allocation?.end == now.addingTimeInterval(5 * 86_400))
            #expect(display.timeBalance == "刚刚好")
        }
    }

    @Test func workHoursOnlyAffectBankAndHourlySuggestion() {
        let five = QuotaWindow(period: .fiveHours, used: 7, reset: now.addingTimeInterval(7200), fetchedAt: now)
        func display(_ hours: Double, remaining: Double = 70) -> QuotaDisplay {
            QuotaDisplay(weeklyQuota: week(remaining, hours: 120), fiveHourQuota: five, now: now,
                         membershipExpiresAt: now.addingTimeInterval(360_000),
                         allocationDays: 5, workHoursPerDay: hours)
        }
        let regular = display(24)
        let examples = [(1.0, "30 分钟", "23.3%"), (5.0, "2 小时 30 分钟", "4.7%"),
                        (7.5, "3 小时 45 分钟", "3.1%"), (8.0, "4 小时", "2.9%"), (24.0, "12 小时", "0.97%")]
        for (hours, balance, hourly) in examples {
            let result = display(hours)
            #expect(result.allocation?.totalWorkHours == 5 * hours)
            #expect(result.allocation?.end == now.addingTimeInterval(3 * 86_400))
            #expect(result.plannedRemaining == 60 && result.status == .surplus)
            #expect(result.timeBalance == "富余约 \(balance)")
            #expect(display(hours, remaining: 50).timeBalance == "透支约 \(balance)")
            #expect(display(hours, remaining: 60).timeBalance == "刚刚好")
            #expect(result.accessibilityValue.contains("日均可用 23.3%，每小时可用 \(hourly)"))
            #expect(result.countdown?.text == regular.countdown?.text)
            #expect(result.fiveHourDetails?.map(\.value) == regular.fiveHourDetails?.map(\.value))
            #expect(result.details.suffix(2).map(\.value) == regular.details.suffix(2).map(\.value))
            #expect(result.details.last?.value == QuotaDisplay.time(now.addingTimeInterval(120 * 3_600)))
        }
        #expect(display(1, remaining: 60.1).timeBalance == "富余不足 1 分钟")
        #expect(display(8).accessibilityValue.contains("按每天 8 小时折算"))
        #expect(display(20, remaining: 100).timeBalance == "富余约 40 小时")
        #expect(display(8, remaining: 0).details[3].value == "0%")
    }

    @Test func lastWorkHourAndLastDay() throws {
        let quota = week(12, hours: 120)
        let reset = try #require(quota.reset)
        let schedule = WeeklyAllocation(reset: reset, days: 5, workHoursPerDay: 8)
        let dayLeft = schedule.end.addingTimeInterval(-86_400)
        let workHourLeft = schedule.end.addingTimeInterval(-3 * 3_600)
        #expect(schedule.nextChange(after: now) == dayLeft)
        #expect(schedule.nextChange(after: dayLeft) == workHourLeft)
        #expect(schedule.nextChange(after: workHourLeft) == schedule.end)
        #expect(WeeklyAllocation(reset: reset, days: 5, workHoursPerDay: 1).nextChange(after: dayLeft) == schedule.end)
        func display(_ date: Date) -> QuotaDisplay {
            QuotaDisplay(weeklyQuota: quota, fiveHourQuota: nil, now: date, provider: .antigravity,
                         allocationDays: 5, workHoursPerDay: 8)
        }
        #expect(display(dayLeft).accessibilityValue.contains("日均可用 12%，每小时可用 1.5%"))
        let halfDay = display(schedule.end.addingTimeInterval(-43_200))
        #expect(halfDay.accessibilityValue.contains("计划结束前可用 12%，每小时可用 3%"))
        #expect(halfDay.countdown?.kind == .weeklyReset)
        #expect(display(workHourLeft).accessibilityValue.contains("每小时可用 12%"))
        let last = display(workHourLeft.addingTimeInterval(1))
        #expect(last.accessibilityValue.contains("计划结束前可用 12%"))
        #expect(!last.accessibilityValue.contains("每小时可用"))
        let ended = display(schedule.end)
        #expect(ended.status == .planEnded && ended.timeBalance == nil)
        #expect(!ended.accessibilityValue.contains("可用"))
        #expect(display(reset.addingTimeInterval(-3_600)).status == .expiring)
    }

    @Test func usageBoundariesFollowPlanWhileRemindersFollowReset() throws {
        let quota = week(20, hours: 120)
        let schedule = WeeklyAllocation(reset: try #require(quota.reset), days: 5)
        let dayLeft = schedule.end.addingTimeInterval(-86_400)
        let hourLeft = schedule.end.addingTimeInterval(-3_600)
        #expect(schedule.nextChange(after: now) == dayLeft)
        #expect(schedule.nextChange(after: dayLeft) == hourLeft)
        #expect(schedule.nextChange(after: hourLeft) == schedule.end)
        func display(_ date: Date) -> QuotaDisplay {
            QuotaDisplay(weeklyQuota: quota, fiveHourQuota: nil, now: date, allocationDays: 5)
        }
        #expect(display(dayLeft).details[2].label == "日均可用")
        let lastDay = display(dayLeft.addingTimeInterval(1))
        #expect(lastDay.details[2].label == "计划结束前可用")
        #expect(lastDay.details[3].label == "每小时可用")
        #expect(display(hourLeft.addingTimeInterval(1)).details[2].label == "计划结束前可用")
        #expect(display(hourLeft).status == .surplus)
        let ended = display(schedule.end)
        #expect(ended.status == .planEnded)
        #expect(ended.actualRemaining == 20)
        #expect(ended.timeBalance == nil && ended.plannedRemaining == nil)
        #expect(ended.details.map(\.label) == ["剩余额度", "预计耗尽", "重置时间"])
        #expect(ended.accessibilityValue.contains("计划已结束"))
        #expect(!ended.accessibilityValue.contains("重置时间未知"))
        let reminder = display(schedule.end.addingTimeInterval(86_400))
        #expect(reminder.status == .expiring && reminder.planEnded)
        #expect(reminder.accessibilityValue.contains("周额度即将重置"))
        #expect(display(try #require(quota.reset)).actualRemaining == nil)
    }

    @Test func endedPlanRetainsValidLimitsAndHandlesMissingData() throws {
        let five = QuotaWindow(period: .fiveHours, used: 7, reset: now.addingTimeInterval(7200), fetchedAt: now)
        let quota = week(80, hours: 36)
        let display = QuotaDisplay(weeklyQuota: quota, fiveHourQuota: five, now: now,
                                   provider: .claude, allocationDays: 5)
        #expect(display.planEnded && display.remark == nil)
        #expect(display.countdown?.text == "距周重置 1 天 12 小时")
        #expect(display.fiveHourQuota?.actualRemaining == 93)
        #expect(display.details[1].label == "预计重置时剩余")
        #expect(display.accessibilityValue.contains("5 小时额度"))
        let unknown = QuotaDisplay(weeklyQuota: week(80, hours: nil), fiveHourQuota: five, now: now, allocationDays: 5)
        #expect(!unknown.planEnded && unknown.status == .unrated)
        #expect(unknown.plannedRemaining == nil && unknown.timeBalance == nil)
        let stale = QuotaDisplay(weeklyQuota: quota, fiveHourQuota: five, now: now, error: "读取失败", allocationDays: 5)
        #expect(!stale.planEnded && stale.status == .unavailable)
        #expect(stale.plannedRemaining == nil && stale.timeBalance == nil)
        #expect(stale.actualRemaining == 80 && stale.details.first { $0.label == "本周预测" }?.value == "—")
        for display in [unknown, stale] {
            #expect(!display.accessibilityValue.contains("可用"))
            #expect(!display.details.contains { $0.label.contains("可用") })
        }
    }

    @Test(arguments: [ProviderID.claude, .antigravity])
    func weeklyResetFallbackAndMembershipPrecedence(_ provider: ProviderID) throws {
        let window = week(71, hours: 78)
        let state = QuotaDisplay(weeklyQuota: window, fiveHourQuota: nil, now: now, provider: provider)
        let countdown = try #require(state.countdown)
        #expect(countdown.kind == .weeklyReset)
        #expect(countdown.text == "距周重置 3 天 6 小时")
        #expect(state.accessibilityValue.contains(countdown.text))
        #expect(!state.accessibilityValue.contains("会员"))
        let next = QuotaDisplay(weeklyQuota: window, fiveHourQuota: nil, now: countdown.nextChange, provider: provider)
        #expect(next.countdown?.text == "距周重置 3 天 5 小时")

        let expiry = now.addingTimeInterval(90_000)
        let paid = QuotaDisplay(weeklyQuota: window, fiveHourQuota: nil, now: now,
                                membershipExpiresAt: expiry, provider: provider)
        #expect(paid.countdown?.kind == .membership)
        #expect(paid.accessibilityValue.contains("会员剩 1 天 1 小时"))
        let fallback = QuotaDisplay(weeklyQuota: window, fiveHourQuota: nil, now: expiry,
                                    membershipExpiresAt: expiry, provider: provider)
        #expect(fallback.countdown?.kind == .weeklyReset)
        let expired = QuotaDisplay(weeklyQuota: window, fiveHourQuota: nil, now: try #require(window.reset),
                                   provider: provider)
        #expect(expired.countdown == nil && expired.remark == nil)
        let stale = QuotaDisplay(weeklyQuota: window, fiveHourQuota: nil, now: now,
                                 error: "暂不可用", provider: provider)
        #expect(stale.countdown == nil && stale.remark == nil)
    }

    @Test func countdownBoundariesAndHiddenDates() {
        func countdown(_ seconds: TimeInterval, _ id: ProviderID = .claude) -> QuotaCountdown? {
            QuotaCountdown(provider: id, expiresAt: nil, weekReset: now.addingTimeInterval(seconds), now: now)
        }
        #expect(countdown(86_400)?.text == "距周重置 1 天")
        #expect(countdown(86_399)?.text == "距周重置 23 小时")
        #expect(countdown(3_599)?.text == "距周重置 59 分钟")
        #expect(countdown(59)?.text == "距周重置 不足 1 分钟")
        #expect(countdown(0) == nil)
        #expect(countdown(86_400, .codex) == nil)
        #expect(QuotaCountdown(provider: .deepSeek, expiresAt: now.addingTimeInterval(100),
                               weekReset: now.addingTimeInterval(300), now: now) == nil)
    }

    @Test(arguments: [ProviderID.codex, .antigravity, .claude])
    func rotationAndQuotaStates(_ id: ProviderID) throws {
        let bank: QuotaRemarks = id == .codex ? .codex : id == .antigravity ? .antigravity : .claude
        let lines = [bank.weekEmpty, bank.fiveHoursEmpty, bank.expiring, bank.surplus,
                     bank.onTrack, bank.overPlan, bank.low, bank.available]
        #expect(Set(lines.flatMap { $0 }).count >= 20)
        let hour = try #require(Calendar.current.dateInterval(of: .hour, for: now)?.start)
        func display(_ week: QuotaWindow?, _ five: Double? = nil, seconds: Double = 0) -> QuotaDisplay {
            let window = five.map { QuotaWindow(period: .fiveHours, used: 100 - $0,
                                                reset: now.addingTimeInterval(18_000), fetchedAt: now) }
            return ProviderState(snapshot: .init(fetchedAt: now)).display(for: id,
                group: .init(id: "test", name: "test", weeklyQuota: week, fiveHourQuota: window),
                now: hour.addingTimeInterval(seconds))
        }
        let active = display(week(85))
        #expect(active.remark == display(week(85), seconds: 3599).remark)
        #expect(active.remark != display(week(85), seconds: 3600).remark)
        #expect(bank.surplus.contains(active.remark ?? ""))
        #expect(bank.overPlan.contains(display(week(10)).remark ?? ""))
        #expect(bank.expiring.contains(display(week(60, hours: 10)).remark ?? ""))
        #expect(bank.weekEmpty.contains(display(week(0), 0).remark ?? ""))
        #expect(bank.fiveHoursEmpty.contains(display(week(70), 0).remark ?? ""))
        #expect(bank.low.contains(display(nil, 12).remark ?? ""))
        #expect(bank.available.contains(display(week(67, hours: nil)).remark ?? ""))
        #expect(display(nil, 70).countdown == nil)
        #expect(display(nil).remark == nil)
        let exact = QuotaDisplay(weeklyQuota: week(50), fiveHourQuota: nil, now: now, provider: id)
        #expect(bank.onTrack.contains(exact.remark ?? ""))
        #expect(active.accessibilityValue.contains(try #require(active.spokenRemark)))
    }

    @Test func walletMessagesFollowBalanceWithoutInventingDays() {
        func display(_ amount: Decimal, gift: Decimal = 0, available: Bool = true, error: String? = nil) -> QuotaDisplay {
            let wallet = Wallet(isAvailable: available, balances: [
                .init(currency: "CNY", total: amount, granted: gift, toppedUp: amount - gift)
            ])
            return ProviderState(snapshot: .init(fetchedAt: now, wallet: wallet), error: error)
                .display(for: .deepSeek, group: nil, now: now)
        }
        let states = [display(0, available: false), display(0.2), display(30, gift: 5), display(30)]
        #expect(Set(states.compactMap(\.remark)).count == 4)
        #expect(states.allSatisfy { $0.countdown == nil })
        #expect(display(30, available: false).remark == states.first?.remark)
        #expect(display(30, error: "查询失败").remark == nil)
        #expect(ProviderState(needsKey: true).display(for: .deepSeek, group: nil, now: now).remark == nil)
        let lines = states.flatMap { state in
            WalletRemarks.lines(for: state.wallet!.primary!, available: state.wallet!.isAvailable)
        }
        #expect(Set(lines).count >= 20)
    }
}
