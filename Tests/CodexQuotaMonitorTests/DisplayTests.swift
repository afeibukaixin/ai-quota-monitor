import Foundation
import Testing
@testable import CodexQuotaMonitor

struct DisplayTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func week(_ remaining: Double, hours: Double? = 84) -> QuotaWindow {
        QuotaWindow(period: .week, used: 100 - remaining,
                    reset: hours.map { now.addingTimeInterval($0 * 3600) }, fetchedAt: now)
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
