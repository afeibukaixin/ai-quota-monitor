import Foundation
import Testing
@testable import CodexQuotaMonitor

struct ProviderTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func codexUsesDurationAndFallback() throws {
        let data = Data(#"""
        {"rateLimitsByLimitId":{"codex":{"planType":"pro","secondary":{
        "windowDurationMins":10080,"resetsAt":1800302400,"usedPercent":25}}},
        "rateLimits":{"primary":{"windowDurationMins":300,"resetsAt":1800007200,"usedPercent":8}}}
        """#.utf8)
        var snapshot = try CodexProvider.decodeLimits(data, now: now)
        let group = try #require(snapshot.groups.first)
        let display = ProviderState(snapshot: snapshot).display(for: .codex, group: group, now: now)
        #expect(display.plan == .pro)
        #expect(display.actualRemaining == 75)
        #expect(display.plannedRemaining == 50)
        #expect(display.fiveHourQuota?.actualRemaining == 92)
        #expect(display.timeBalance == "富余约 1 天 18 小时")
        #expect(display.details.first { $0.label == "预计重置时剩余" }?.value == "50%")
        #expect(display.remark != nil)
        let expired = snapshot.discardExpired(at: now.addingTimeInterval(7200))
        #expect(expired)
        #expect(snapshot.groups.first?.fiveHourQuota == nil)
        #expect(snapshot.groups.first?.weeklyQuota != nil)
    }

    @Test func codexIdentityWithoutValidWindows() throws {
        let data = Data(#"""
        {"rateLimits":{"planType":"plus",
          "primary":{"windowDurationMins":300,"resetsAt":1800000000,"usedPercent":8},
          "secondary":{"windowDurationMins":10080,"resetsAt":1800302400,"usedPercent":105}}}
        """#.utf8)
        let snapshot = try CodexProvider.decodeLimits(data, now: now)
        let display = ProviderState(snapshot: snapshot).display(for: .codex, group: snapshot.groups.first, now: now)
        #expect(display.plan == .plus)
        #expect(display.status == .unavailable)
        #expect(display.timeBalance == nil)
        #expect(display.fiveHourQuota == nil)
    }

    @Test func forecastAndMembershipBoundaries() {
        let week = QuotaWindow(period: .week, used: 30, reset: now.addingTimeInterval(3599), fetchedAt: now)
        let display = QuotaDisplay(weeklyQuota: week, fiveHourQuota: nil, now: now)
        #expect(display.status == .expiring)
        #expect(display.details[2].label == "到期前可用")
        let stale = QuotaDisplay(weeklyQuota: week, fiveHourQuota: nil, now: now, error: "测试")
        #expect(stale.actualRemaining == 70)
        #expect(stale.remark == nil)
        #expect(stale.timeBalance == nil)
        #expect(stale.details.first { $0.label == "本周预测" }?.value == "—")
        func membership(_ seconds: TimeInterval) -> QuotaCountdown? {
            QuotaCountdown(provider: .codex, expiresAt: now.addingTimeInterval(seconds), weekReset: nil, now: now)
        }
        #expect(membership(86400)?.level == .urgent)
        #expect(membership(3600 * 72)?.level == .warning)
        #expect(membership(29)?.text == "不足 1 分钟")
        #expect(membership(0) == nil)
    }

    @Test func agyGroupedAndUntimedLimits() throws {
        let data = Data(#"""
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
          {"name":"Claude and GPT models","buckets":[{"window":"weekly","remaining_fraction":1},
              {"window":"5h","remaining_fraction":0.51}]},
          {"name":"Gemini Models","buckets":[
              {"window":"weekly","remaining_fraction":0.315,"reset_time":"2027-01-17T14:00:00.000Z"},
              {"window":"5h","remaining_fraction":0,"reset_time":"2027-01-15T10:00:00Z"},
              {"window":"daily","name":"使用次数","remaining_count":7}]}
        ]}}}
        """#.utf8)
        let result = try AntigravityProvider.decode(data, now: now)
        #expect(result.groups.count == 2)
        let gemini = try #require(result.selectedGroup(preference: nil))
        #expect(gemini.name == "Gemini Models")
        #expect(gemini.weeklyQuota?.actualRemaining == 31.5)
        #expect(gemini.fiveHourQuota?.actualRemaining == 0)
        #expect(gemini.otherLimits.first?.remaining.text == "7 次")
        let state = ProviderState(snapshot: result)
        let timed = state.display(for: .antigravity, group: gemini, now: now)
        #expect(timed.timeBalance != nil)
        #expect(timed.remark != nil)
        #expect(timed.countdown?.text == "距周重置 2 天 6 小时")
        let other = result.selectedGroup(preference: "Claude and GPT models")
        let display = state.display(for: .antigravity, group: other, now: now)
        #expect(display.actualRemaining == 100)
        #expect(display.fiveHourQuota?.actualRemaining == 51)
        #expect(display.status == .unrated)
        #expect(display.plannedRemaining == nil)
        #expect(display.timeBalance == nil)
        #expect(!display.accessibilityValue.contains("会员"))
    }

    @Test func agyRejectsInvalidAndEmpty() {
        let bad = #"{"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"X","buckets":[{"window":"weekly","remaining_fraction":22}]}]}}}"#
        #expect(throws: AntigravityError.unsupported) { try AntigravityProvider.decode(Data(bad.utf8), now: now) }
        let auth = #"{"status":"ERROR","error":"authentication required"}"#
        #expect(throws: AntigravityError.signedOut) { try AntigravityProvider.decode(Data(auth.utf8), now: now) }
    }

    @Test func deepSeekKeepsCurrenciesSeparate() throws {
        let data = Data(#"""
        {"is_available":true,"balance_infos":[
          {"currency":"USD","total_balance":"0.003","granted_balance":"0","topped_up_balance":"0.003"},
          {"currency":"CNY","total_balance":"28.60","granted_balance":"8.60","topped_up_balance":"20.00"}
        ]}
        """#.utf8)
        let result = try DeepSeekProvider.decode(data, status: 200, now: now)
        let wallet = try #require(result.wallet)
        #expect(wallet.primary?.displayTotal == "¥28.60")
        #expect(wallet.primary?.toppedUp == 20)
        #expect(wallet.primary?.granted == Decimal(string: "8.6"))
        #expect(wallet.balances.first?.displayTotal == "<$0.01")
        #expect(wallet.isAvailable)
    }

    @Test func deepSeekRejectsBadResponsesAndHandlesZero() throws {
        let data = #"{"is_available":false,"balance_infos":[{"currency":"USD","total_balance":"0","granted_balance":"0","topped_up_balance":"0"}]}"#
        let zero = try DeepSeekProvider.decode(Data(data.utf8), status: 200, now: now)
        #expect(zero.wallet?.primary?.displayTotal == "$0.00")
        #expect(zero.wallet?.isAvailable == false)
        for input in ["{}", data.replacingOccurrences(of: "0", with: "99x")] {
            #expect(throws: DeepSeekError.malformed) { try DeepSeekProvider.decode(Data(input.utf8), status: 200, now: now) }
        }
        #expect(throws: DeepSeekError.invalidKey) { try DeepSeekProvider.decode(Data(), status: 401, now: now) }
        #expect(throws: DeepSeekError.throttled) { try DeepSeekProvider.decode(Data(), status: 429, now: now) }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["QUOTA_LIVE_TEST"] == "1"))
    func installedCLIs() async throws {
        async let codex = CodexProvider().read()
        async let agy = AntigravityProvider().read()
        let (first, second) = try await (codex, agy)
        #expect(first.groups.first?.weeklyQuota != nil || first.plan != nil)
        #expect(!second.groups.isEmpty)
    }
}
