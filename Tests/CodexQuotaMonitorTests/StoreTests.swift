import Foundation
import Testing
@testable import CodexQuotaMonitor

private actor FakeProvider: QuotaProvider {
    let id: ProviderID
    var calls = 0
    var held = false
    var continuation: CheckedContinuation<Void, Never>?
    private var result: Result<ProviderSnapshot, DeepSeekError>

    init(_ id: ProviderID, _ snapshot: ProviderSnapshot) {
        self.id = id
        result = .success(snapshot)
    }

    func fail() { result = .failure(.failed) }
    func hold() { held = true }
    func release() {
        held = false
        continuation?.resume()
        continuation = nil
    }

    func read() async throws -> ProviderSnapshot {
        calls += 1
        let response = result
        if held { await withCheckedContinuation { continuation = $0 } }
        return try response.get()
    }
}

private actor FakeKeys: APIKeyStore {
    private var value: String?
    func load() -> String? { value }
    func replace(with key: String?) { value = key }
}

@MainActor
struct StoreTests {
    private let suiteName = "AIQuotaTest.\(UUID().uuidString)"
    private var defaults: UserDefaults {
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.set(true, forKey: "enabled.Antigravity")
        return defaults
    }

    private func waitUntil(_ condition: () async -> Bool) async throws {
        for _ in 0..<200 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("等待刷新状态变更超时")
    }

    @Test func qwenFollowsRefreshAndPinSettings() async throws {
        let prefs = defaults
        defer { prefs.removePersistentDomain(forName: suiteName) }
        let sample = ProviderSnapshot(fetchedAt: Date(), aliyunBalance: .init(currency: "CNY", available: 80, cash: 100))
        let source = FakeProvider(.qwen, sample)
        let store = QuotaMonitorStore(defaults: prefs, providers: [source, FakeProvider(.codex, .init(fetchedAt: Date()))])
        store.pin(.qwen)
        store.setWorkHours(2, for: .qwen)
        store.setAllocationDays(2, for: .qwen)
        #expect(store.workHoursOverrides[.qwen] == nil && store.allocationOverrides[.qwen] == nil)
        store.start()
        try await waitUntil { !store.state(.qwen).isRefreshing }
        #expect(store.state(.qwen).snapshot?.aliyunBalance?.displayAvailable == "¥80.00")
        #expect(store.pinned == .qwen)
        store.refresh(.qwen)
        try await waitUntil { !store.state(.qwen).isRefreshing }
        #expect(await source.calls == 2)
        store.tick(at: Date().addingTimeInterval(901))
        try await waitUntil { !store.state(.qwen).isRefreshing }
        #expect(await source.calls == 3)
        store.setEnabled(.qwen, false)
        store.refreshAll()
        #expect(store.pinned == .codex)
        #expect(store.state(.qwen).snapshot == nil)
        #expect(await source.calls == 3)
    }

    @Test func settingsRoundTripAndFallback() async throws {
        let prefs = defaults
        defer { prefs.removePersistentDomain(forName: suiteName) }
        prefs.set(30, forKey: "refreshIntervalMinutes")
        let sample = ProviderSnapshot(fetchedAt: Date(), groups: [.init(id: "a", name: "Claude"),
                                                                  .init(id: "b", name: "Gemini")])
        let sources = [FakeProvider(.codex, sample), FakeProvider(.antigravity, sample)]
        let store = QuotaMonitorStore(defaults: prefs, providers: sources)
        #expect(store.pinned == .codex)
        #expect(store.interval == .halfHour)
        store.refresh(.antigravity)
        try await waitUntil { !store.state(.antigravity).isRefreshing }
        #expect(store.group(.antigravity)?.id == "b")
        store.selectGroup("a")
        #expect(store.pinned == .codex)
        store.pin(.antigravity)
        store.interval = .hourly
        let restored = QuotaMonitorStore(defaults: prefs, providers: sources)
        restored.refresh(.antigravity)
        try await waitUntil { !restored.state(.antigravity).isRefreshing }
        #expect(restored.group(.antigravity)?.id == "a")
        #expect(restored.pinned == .antigravity)
        #expect(restored.interval == .hourly)
        restored.setEnabled(.antigravity, false)
        restored.setEnabled(.codex, false)
        #expect(restored.pinned == .codex)
        #expect(restored.visible == [.codex])
        #expect(restored.state(.antigravity).snapshot == nil)
        #expect(QuotaMonitorStore(defaults: prefs, providers: sources).visible == [.codex])
    }

    @Test func allocationPreferencesRoundTripAndFollowGlobal() {
        let prefs = defaults
        defer { prefs.removePersistentDomain(forName: suiteName) }
        let source = FakeProvider(.codex, .init(fetchedAt: Date()))
        func load() -> QuotaMonitorStore { QuotaMonitorStore(defaults: prefs, providers: [source]) }
        let store = load()
        #expect(store.defaultAllocationDays == 7 && store.allocationOverrides.isEmpty)
        store.setDefaultAllocationDays(5)
        store.setAllocationDays(5, for: .codex)
        store.setAllocationDays(3, for: .antigravity)
        store.setAllocationDays(1, for: .deepSeek)
        let restored = load()
        #expect(restored.defaultAllocationDays == 5)
        #expect(restored.allocationOverrides == [.codex: 5, .antigravity: 3])
        restored.setDefaultAllocationDays(6)
        #expect(restored.allocationDays(for: .codex) == 5)
        #expect(restored.allocationDays(for: .claude) == 6)
        #expect(restored.allocationDays(for: .antigravity) == 3)
        restored.setAllocationDays(nil, for: .codex)
        #expect(restored.allocationDays(for: .codex) == 6)
        #expect(load().allocationOverrides == [.antigravity: 3])
        prefs.set(8, forKey: "allocationDays")
        prefs.set(-1, forKey: "allocationDays.Antigravity")
        let fallback = load()
        fallback.setDefaultAllocationDays(0)
        fallback.setAllocationDays(8, for: .claude)
        #expect(fallback.defaultAllocationDays == 7 && fallback.allocationOverrides.isEmpty)
    }

    @Test func workHoursFollowGlobalIndependentlyOfDays() {
        let prefs = defaults
        defer { prefs.removePersistentDomain(forName: suiteName) }
        let source = FakeProvider(.codex, .init(fetchedAt: Date()))
        func load() -> QuotaMonitorStore { QuotaMonitorStore(defaults: prefs, providers: [source]) }
        prefs.set(5, forKey: "allocationDays")
        prefs.set(3, forKey: "allocationDays.Antigravity")
        let store = load()
        #expect(store.defaultWorkHours == 24 && store.workHoursOverrides.isEmpty)
        store.setDefaultWorkHours(8)
        store.setWorkHours(5, for: .claude)
        store.setWorkHours(8, for: .codex)
        store.setWorkHours(1, for: .deepSeek)
        let restored = load()
        #expect(restored.defaultWorkHours == 8)
        #expect(restored.workHoursOverrides == [.claude: 5, .codex: 8])
        #expect(restored.defaultAllocationDays == 5)
        #expect(restored.allocationOverrides == [.antigravity: 3])
        restored.setDefaultAllocationDays(6)
        restored.setDefaultWorkHours(7)
        #expect(restored.allocationDays(for: .claude) == 6)
        #expect(restored.workHoursPerDay(for: .claude) == 5)
        #expect(restored.workHoursPerDay(for: .codex) == 8)
        #expect(restored.workHoursPerDay(for: .antigravity) == 7)
        restored.setWorkHours(nil, for: .codex)
        #expect(restored.workHoursPerDay(for: .codex) == 7)
        restored.setWorkHours(7.5, for: .antigravity)
        restored.setAllocationDays(nil, for: .antigravity)
        let final = load()
        #expect(final.workHoursOverrides == [.claude: 5, .antigravity: 7.5])
        #expect(final.allocationOverrides.isEmpty)
    }

    @Test func workHoursValidationPreservesLastValidValues() {
        let prefs = defaults
        defer { prefs.removePersistentDomain(forName: suiteName) }
        prefs.set(25, forKey: "workHoursPerDay")
        prefs.set(-5, forKey: "workHoursPerDay.Codex")
        let store = QuotaMonitorStore(defaults: prefs, providers: [])
        #expect(store.defaultWorkHours == 24 && store.workHoursOverrides.isEmpty)
        store.setDefaultWorkHours(8)
        store.setWorkHours(1, for: .codex)
        for invalid in [0, -2, 24.01, Double.nan, Double.infinity] {
            store.setDefaultWorkHours(invalid)
            store.setWorkHours(invalid, for: .codex)
        }
        #expect(store.defaultWorkHours == 8 && store.workHoursPerDay(for: .codex) == 1)
        #expect(prefs.double(forKey: "workHoursPerDay") == 8)
        #expect(prefs.double(forKey: "workHoursPerDay.Codex") == 1)
        for invalid in ["", "25", "0", "0.5", "1..5", "nan", "5小时", "1e1"] {
            #expect(WeeklyAllocation.parseWorkHours(invalid) == nil)
        }
        #expect(WeeklyAllocation.parseWorkHours(" 7.5 ") == 7.5)
        #expect(WeeklyAllocation.parseWorkHours("7,5") == 7.5)
        #expect(WeeklyAllocation.parseWorkHours("1") == 1)
        #expect(WeeklyAllocation.parseWorkHours("24") == 24)
    }

    @Test func allocationChangesAndPlanEndOnlyRecalculateLocally() async throws {
        let prefs = defaults
        defer { prefs.removePersistentDomain(forName: suiteName) }
        let now = Date()
        let reset = now.addingTimeInterval(36 * 3_600)
        let week = QuotaWindow(period: .week, used: 80, reset: reset, fetchedAt: now)
        let group = QuotaGroup(id: "weekly", name: "Codex", weeklyQuota: week)
        let source = FakeProvider(.codex, .init(fetchedAt: now, groups: [group]))
        let store = QuotaMonitorStore(defaults: prefs, providers: [source])
        store.refresh(.codex)
        try await waitUntil { store.state(.codex).lastSuccess != nil }
        var latest: QuotaDisplay?
        store.onUpdate = { [weak store] in latest = store?.display(.codex) }
        store.setDefaultAllocationDays(5)
        #expect(latest?.planEnded == true)
        #expect(latest?.actualRemaining == 20)
        store.setAllocationDays(7, for: .codex)
        #expect(latest?.timeBalance != nil)
        store.setDefaultAllocationDays(6)
        #expect(latest?.allocation?.end == reset)
        store.setAllocationDays(nil, for: .codex)
        let end = try #require(latest?.allocation?.end)
        #expect(end == reset.addingTimeInterval(-86_400))
        store.setDefaultWorkHours(8)
        #expect(latest?.accessibilityValue.contains("每小时可用 5%") == true)
        store.setWorkHours(5, for: .codex)
        #expect(latest?.accessibilityValue.contains("每小时可用 8%") == true)
        store.setWorkHours(nil, for: .codex)
        #expect(latest?.allocation?.end == end && latest?.allocation?.workHoursPerDay == 8)
        store.tick(at: end.addingTimeInterval(-3 * 3_600 + 1))
        #expect(latest?.accessibilityValue.contains("每小时可用") == false)
        store.tick(at: end)
        #expect(latest?.planEnded == true && latest?.timeBalance == nil)
        #expect(store.group(.codex)?.weeklyQuota?.reset == reset)
        #expect(!store.state(.codex).isRefreshing)
        #expect(await source.calls == 1)
    }

    @Test func changingGroupsAndCountdownTicksDoNotQueryCLI() async throws {
        let prefs = defaults
        defer { prefs.removePersistentDomain(forName: suiteName) }
        let now = Date()
        func group(_ name: String, hours: Double) -> QuotaGroup {
            let week = QuotaWindow(period: .week, used: 30, reset: now.addingTimeInterval(hours * 3600),
                                   fetchedAt: now)
            return QuotaGroup(id: name, name: name, weeklyQuota: week)
        }
        let source = FakeProvider(.antigravity, .init(fetchedAt: now, groups: [
            group("Gemini", hours: 78.5), group("Claude", hours: 49.5)
        ]))
        let store = QuotaMonitorStore(defaults: prefs, providers: [source])
        store.refresh(.antigravity)
        try await waitUntil { store.state(.antigravity).lastSuccess != nil }
        func countdown() -> QuotaCountdown? {
            store.state(.antigravity).display(for: .antigravity, group: store.group(.antigravity),
                                             now: store.now).countdown
        }
        #expect(countdown()?.text == "距周重置 3 天 6 小时")
        store.selectGroup("Claude")
        #expect(countdown()?.text == "距周重置 2 天 1 小时")
        store.tick(at: try #require(countdown()?.nextChange))
        #expect(countdown()?.text == "距周重置 2 天")
        #expect(!store.state(.antigravity).isRefreshing)
        #expect(await source.calls == 1)
    }

    @Test func refreshesAreIndependentAndStaleDataIsMarked() async throws {
        let prefs = defaults
        defer { prefs.removePersistentDomain(forName: suiteName) }
        let sample = ProviderSnapshot(fetchedAt: Date())
        let fast = FakeProvider(.codex, sample)
        let slow = FakeProvider(.antigravity, sample)
        await slow.hold()
        let store = QuotaMonitorStore(defaults: prefs, providers: [fast, slow])
        store.refreshAll()
        try await waitUntil { store.state(.codex).lastSuccess != nil }
        try await waitUntil { await slow.calls == 1 }
        #expect(store.state(.antigravity).isRefreshing)
        await fast.fail()
        store.refresh(.codex)
        try await waitUntil { !store.state(.codex).isRefreshing }
        #expect(store.state(.codex).error != nil)
        #expect(store.state(.codex).lastSuccess == sample.fetchedAt)
        #expect(await slow.calls == 1)
        await slow.release()
        try await waitUntil { !store.state(.antigravity).isRefreshing }
        #expect(store.state(.antigravity).lastSuccess == sample.fetchedAt)
        #expect(store.state(.antigravity).error == nil)
    }

    @Test func resetOnlyQueriesOneSource() async throws {
        let prefs = defaults
        defer { prefs.removePersistentDomain(forName: suiteName) }
        let now = Date()
        let reset = now.addingTimeInterval(180)
        let week = QuotaWindow(period: .week, used: 70, reset: reset, fetchedAt: now)
        let group = QuotaGroup(id: "a", name: "Group", weeklyQuota: week)
        let codex = FakeProvider(.codex, .init(fetchedAt: now, groups: [group]))
        let other = FakeProvider(.antigravity, .init(fetchedAt: now))
        let store = QuotaMonitorStore(defaults: prefs, providers: [codex, other])
        store.refreshAll()
        try await waitUntil { store.state(.codex).lastSuccess != nil && store.state(.antigravity).lastSuccess != nil }
        await codex.fail()
        store.tick(at: reset)
        try await waitUntil { !store.state(.codex).isRefreshing }
        #expect(store.group(.codex)?.weeklyQuota == nil)
        #expect(await codex.calls == 2)
        #expect(await other.calls == 1)
    }

    @Test func changingCredentialsDropsInFlightData() async throws {
        let prefs = defaults
        defer { prefs.removePersistentDomain(forName: suiteName) }
        let keys = FakeKeys()
        let provider = FakeProvider(.deepSeek, .init(fetchedAt: Date()))
        let store = QuotaMonitorStore(defaults: prefs, keys: keys, providers: [provider])
        await provider.hold()
        try await store.changeKey("  example-only  ")
        try await waitUntil { await provider.calls == 1 }
        #expect(await keys.load() == "example-only")
        #expect(!prefs.dictionaryRepresentation().values.contains { ($0 as? String) == "example-only" })
        try await store.changeKey(nil)
        await provider.release()
        try await Task.sleep(for: .milliseconds(10))
        #expect(store.state(.deepSeek).needsKey)
        #expect(store.state(.deepSeek).snapshot == nil)
        #expect(await keys.load() == nil)
        await #expect(throws: DeepSeekError.unconfigured) { try await DeepSeekProvider(keys: keys).read() }
    }

    @Test func alignedSchedule() throws {
        let calendar = Calendar.current
        let sample = try #require(calendar.date(from: .init(year: 2026, month: 10, day: 20, hour: 9, minute: 48, second: 17)))
        let next = RefreshInterval.quarterHour.nextDate(after: sample)
        #expect(calendar.component(.minute, from: next) == 0)
        #expect(calendar.component(.hour, from: next) == 10)
        #expect(calendar.component(.second, from: next) == 0)
    }
}

private final class BalanceStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, url.absoluteString == "https://api.deepseek.com/user/balance",
              request.httpMethod == "GET",
              request.value(forHTTPHeaderField: "Authorization") == "Bearer test-only",
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let json = #"{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"3.70","granted_balance":"1.40","topped_up_balance":"2.30"}]}"#
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

extension StoreTests {
    @Test func deepSeekRequestAndPin() async throws {
        let prefs = defaults
        defer { prefs.removePersistentDomain(forName: suiteName) }
        let keys = FakeKeys()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [BalanceStub.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let deepSeek = DeepSeekProvider(keys: keys, session: session)
        let codex = FakeProvider(.codex, .init(fetchedAt: Date()))
        let store = QuotaMonitorStore(defaults: prefs, keys: keys, providers: [codex, deepSeek])
        store.refreshAll()
        try await waitUntil { store.state(.deepSeek).needsKey }
        store.setEnabled(.deepSeek, false)
        try await store.changeKey("test-only")
        try await waitUntil { !store.state(.deepSeek).isRefreshing }
        store.pin(.deepSeek)
        #expect(store.pinned == .deepSeek)
        #expect(store.state(.deepSeek).snapshot?.wallet?.primary?.displayTotal == "¥3.70")
        try await store.changeKey(nil)
        #expect(store.state(.deepSeek).snapshot == nil)
    }
}
