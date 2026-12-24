import Foundation
import Combine
import StatusLineKit

enum RefreshInterval: Int, CaseIterable {
    case fiveMinutes = 5
    case quarterHour = 15
    case halfHour = 30
    case hourly = 60

    // 按本地时钟的分钟刻度定位下一次刷新，手动刷新和请求耗时不会推迟后续刻度。
    func nextDate(after now: Date) -> Date {
        let calendar = Calendar.current
        let minute = calendar.component(.minute, from: now)
        let nextMinute = ((minute / rawValue + 1) * rawValue) % 60
        return calendar.nextDate(after: now, matching: DateComponents(minute: nextMinute, second: 0),
                                 matchingPolicy: .nextTime) ?? now.addingTimeInterval(TimeInterval(rawValue * 60))
    }
}

struct ProviderState {
    var snapshot: ProviderSnapshot?
    var isRefreshing = false
    var needsKey = false
    var qwenError: QwenError?
    var error: String?

    var lastSuccess: Date? {
        guard let snapshot else { return nil }
        return snapshot.claudeState == nil ? snapshot.fetchedAt : snapshot.sampledAt
    }

    func display(for id: ProviderID, group: QuotaGroup?, now: Date,
                 allocationDays: Int = WeeklyAllocation.defaultDays,
                 workHoursPerDay: Double = WeeklyAllocation.defaultWorkHours) -> QuotaDisplay {
        var reason = error
        if id == .codex, reason == nil, snapshot != nil, group?.weeklyQuota == nil,
           group?.fiveHourQuota == nil, !isRefreshing {
            reason = QuotaReadError.noWeeklyWindow.localizedDescription
        }
        return QuotaDisplay(weeklyQuota: group?.weeklyQuota, fiveHourQuota: group?.fiveHourQuota, now: now,
                            plan: error == nil ? snapshot?.plan : nil,
                            membershipExpiresAt: error == nil ? snapshot?.membershipExpiresAt : nil,
                            error: reason, provider: id, wallet: snapshot?.wallet,
                            allocationDays: allocationDays, workHoursPerDay: workHoursPerDay)
    }
}

@MainActor
final class QuotaMonitorStore: ObservableObject {
    private let defaults: UserDefaults
    private var providers: [ProviderID: any QuotaProvider]
    private let keys: any APIKeyStore
    private var tasks: [ProviderID: Task<Void, Never>] = [:]
    private var pending = Set<ProviderID>()
    private var timer: Timer?
    private var nextRegular: Date?
    private var syncTimer: Timer?
    private var lastClaudeSample: Date?
    @Published private(set) var integrations: [Terminal: StatusLineIntegration.State] = [:]
    @Published private(set) var syncErrors: [Terminal: String] = [:]
    @Published private(set) var changingSync = Set<Terminal>()
    var onUpdate: (() -> Void)?

    @Published private(set) var now = Date()
    @Published private(set) var states: [ProviderID: ProviderState] = [:]
    @Published private(set) var enabled: Set<ProviderID>
    @Published private(set) var pinned: ProviderID
    @Published private(set) var preferredGroup: String?
    @Published private(set) var defaultAllocationDays: Int
    @Published private(set) var allocationOverrides: [ProviderID: Int] = [:]
    @Published private(set) var defaultWorkHours: Double
    @Published private(set) var workHoursOverrides: [ProviderID: Double] = [:]
    @Published private(set) var changingKey = false
    @Published private(set) var loggingInToQwen = false
    @Published private(set) var qwenSite: QwenProvider.Site
    @Published var interval: RefreshInterval {
        didSet {
            guard interval != oldValue else { return }
            defaults.set(interval.rawValue, forKey: "refreshIntervalMinutes")
            if nextRegular != nil { nextRegular = interval.nextDate(after: Date()) }
            update()
        }
    }

    init(defaults: UserDefaults = .standard, keys: any APIKeyStore = DeepSeekKeychain(),
         providers custom: [any QuotaProvider]? = nil) {
        self.defaults = defaults
        self.keys = keys
        let site = defaults.string(forKey: "qwenSite").flatMap(QwenProvider.Site.init(rawValue:)) ?? .china
        qwenSite = site
        let list: [any QuotaProvider] = custom ?? [
            CodexProvider(), AntigravityProvider(), DeepSeekProvider(keys: keys), ClaudeProvider(), QwenProvider(site: site)
        ]
        providers = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        interval = RefreshInterval(rawValue: defaults.integer(forKey: "refreshIntervalMinutes")) ?? .quarterHour
        var visible = Set(list.map(\.id))
        for id in visible {
            let initial = id != .antigravity || AntigravityProvider.executable != nil
            let saved = defaults.object(forKey: "enabled.\(id.rawValue)") as? Bool
            if !(saved ?? initial) { visible.remove(id) }
        }
        if visible.isEmpty { visible.insert(.codex) }
        enabled = visible
        let saved = defaults.string(forKey: "pinnedProvider").flatMap(ProviderID.init(rawValue:))
        pinned = saved.flatMap { visible.contains($0) ? $0 : nil }
            ?? ProviderID.allCases.first(where: visible.contains) ?? .codex
        preferredGroup = defaults.string(forKey: "antigravityGroup")
        let days = defaults.integer(forKey: "allocationDays")
        defaultAllocationDays = WeeklyAllocation.validDays.contains(days) ? days : WeeklyAllocation.defaultDays
        let hours = defaults.double(forKey: "workHoursPerDay")
        defaultWorkHours = WeeklyAllocation.validWorkHours.contains(hours) ? hours : WeeklyAllocation.defaultWorkHours
        for id in ProviderID.allCases where !id.showsMoney {
            let value = defaults.integer(forKey: "allocationDays.\(id.rawValue)")
            if WeeklyAllocation.validDays.contains(value) { allocationOverrides[id] = value }
            let hours = defaults.double(forKey: "workHoursPerDay.\(id.rawValue)")
            if WeeklyAllocation.validWorkHours.contains(hours) { workHoursOverrides[id] = hours }
        }
    }

    var visible: [ProviderID] { ProviderID.allCases.filter(enabled.contains) }

    func state(_ id: ProviderID) -> ProviderState { states[id] ?? ProviderState() }

    func group(_ id: ProviderID) -> QuotaGroup? {
        state(id).snapshot?.selectedGroup(preference: id == .antigravity ? preferredGroup : nil)
    }

    func allocationDays(for id: ProviderID) -> Int {
        allocationOverrides[id] ?? defaultAllocationDays
    }

    func workHoursPerDay(for id: ProviderID) -> Double {
        workHoursOverrides[id] ?? defaultWorkHours
    }

    func display(_ id: ProviderID) -> QuotaDisplay {
        state(id).display(for: id, group: group(id), now: now,
                          allocationDays: allocationDays(for: id), workHoursPerDay: workHoursPerDay(for: id))
    }

    func setDefaultAllocationDays(_ days: Int) {
        guard WeeklyAllocation.validDays.contains(days), days != defaultAllocationDays else { return }
        defaultAllocationDays = days
        defaults.set(days, forKey: "allocationDays")
        now = Date()
        update()
    }

    // 即使天数与全局相同，也要保留明确指定的值。只有 nil 表示跟随全局。
    func setAllocationDays(_ days: Int?, for id: ProviderID) {
        guard !id.showsMoney, days != allocationOverrides[id] else { return }
        if let days, !WeeklyAllocation.validDays.contains(days) { return }
        allocationOverrides[id] = days
        defaults.set(days, forKey: "allocationDays.\(id.rawValue)")
        now = Date()
        update()
    }

    func setDefaultWorkHours(_ hours: Double) {
        guard WeeklyAllocation.validWorkHours.contains(hours), hours != defaultWorkHours else { return }
        defaultWorkHours = hours
        defaults.set(hours, forKey: "workHoursPerDay")
        now = Date()
        update()
    }

    func setWorkHours(_ hours: Double?, for id: ProviderID) {
        guard !id.showsMoney, hours != workHoursOverrides[id] else { return }
        if let hours, !WeeklyAllocation.validWorkHours.contains(hours) { return }
        workHoursOverrides[id] = hours
        defaults.set(hours, forKey: "workHoursPerDay.\(id.rawValue)")
        now = Date()
        update()
    }

    func pin(_ id: ProviderID) {
        guard enabled.contains(id) else { return }
        pinned = id
        defaults.set(id.rawValue, forKey: "pinnedProvider")
        update()
    }

    func selectGroup(_ id: String) {
        guard state(.antigravity).snapshot?.groups.contains(where: { $0.id == id }) == true else { return }
        preferredGroup = id
        defaults.set(id, forKey: "antigravityGroup")
        update()
    }

    func setEnabled(_ id: ProviderID, _ value: Bool) {
        guard enabled.contains(id) != value, value || enabled.count > 1 else { return }
        defaults.set(value, forKey: "enabled.\(id.rawValue)")
        if value {
            enabled.insert(id)
            refresh(id)
        } else {
            enabled.remove(id)
            clear(id)
            if pinned == id, let next = visible.first { pin(next) }
            update()
        }
    }

    private func clear(_ id: ProviderID) {
        tasks.removeValue(forKey: id)?.cancel()
        pending.remove(id)
        states[id] = nil
    }

    func changeKey(_ newValue: String?) async throws {
        guard !changingKey else { return }
        let value = newValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value, value.isEmpty || !value.utf8.allSatisfy({ (33...126).contains($0) }) {
            throw DeepSeekError.invalidKey
        }
        changingKey = true
        defer { changingKey = false }
        try await keys.replace(with: value)
        // 取消旧请求并清除旧账户余额，阻止迟到的响应覆盖新账户。
        clear(.deepSeek)
        if value == nil {
            states[.deepSeek] = ProviderState(needsKey: true)
        } else if enabled.contains(.deepSeek) {
            refresh(.deepSeek)
        } else {
            setEnabled(.deepSeek, true)
        }
        update()
    }

    func loginToQwen(site: QwenProvider.Site) {
        guard enabled.contains(.qwen), !loggingInToQwen, tasks[.qwen] == nil else { return }
        let provider = QwenProvider(site: site)
        loggingInToQwen = true
        clear(.qwen)
        update()
        Task {
            do {
                try await provider.login()
                providers[.qwen] = provider
                qwenSite = site
                defaults.set(site.rawValue, forKey: "qwenSite")
                loggingInToQwen = false
                refresh(.qwen)
            } catch {
                loggingInToQwen = false
                if enabled.contains(.qwen) { finish(.qwen, .failure(error)) }
            }
        }
    }

    func checkIntegrations() {
        let status = Dictionary(uniqueKeysWithValues: Terminal.allCases.map { ($0, StatusLineIntegration($0).state) })
        if integrations != status {
            let wasActive = integrations[.claude] == .active
            integrations = status
            if wasActive && status[.claude] != .active {
                clear(.claude)
                refresh(.claude)
            }
        }
        syncTimer?.invalidate()
        syncTimer = nil
        guard status.values.contains(.active) else {
            checkSamples()
            return
        }
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkSamples() }
        }
        timer.tolerance = 0.5
        syncTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        checkSamples()
    }

    func setSync(_ terminal: Terminal, enabled value: Bool) {
        guard changingSync.insert(terminal).inserted else { return }
        syncErrors[terminal] = nil
        Task {
            defer { changingSync.remove(terminal) }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try StatusLineIntegration(terminal).setActive(value)
                }.value
                if terminal == .claude {
                    clear(.claude)
                    lastClaudeSample = nil
                    if value && !enabled.contains(.claude) { setEnabled(.claude, true) }
                }
                checkIntegrations()
                if terminal == .claude && tasks[.claude] == nil { refresh(.claude) }
            } catch {
                syncErrors[terminal] = (error as? IntegrationError ?? .unavailable).localizedDescription
                checkIntegrations()
            }
        }
    }

    private func checkSamples() {
        if integrations[.claude] == .active, enabled.contains(.claude),
           let sample = StatusSample.load(in: Terminal.claude.directory), sample.sampledAt != lastClaudeSample {
            lastClaudeSample = sample.sampledAt
            if tasks[.claude] == nil { refresh(.claude) } else { pending.insert(.claude) }
        }
        if updateAgyPlan() { update() }
    }

    @discardableResult
    private func updateAgyPlan() -> Bool {
        guard let snapshot = states[.antigravity]?.snapshot, !snapshot.agyResets.isEmpty else { return false }
        var plan: MembershipPlan?
        if integrations[.antigravity] == .active,
           let sample = StatusSample.load(in: Terminal.antigravity.directory),
           sample.matchesUsage(snapshot.agyResets, fetchedAt: snapshot.fetchedAt,
                               revision: Terminal.antigravity.loginRevision, now: Date(), isLive: CLIProcess.isAgy) {
            plan = MembershipPlan.parse(sample.tier, for: .antigravity)
        }
        guard plan != snapshot.plan else { return false }
        states[.antigravity]?.snapshot?.plan = plan
        return true
    }

    func start() {
        checkIntegrations()
        nextRegular = interval.nextDate(after: Date())
        refreshAll()
    }

    func refreshAll() {
        now = Date()
        for id in visible where !state(id).needsKey { refresh(id) }
        update()
    }

    func refresh(_ id: ProviderID) {
        guard enabled.contains(id), let provider = providers[id] else { return }
        if id == .qwen && loggingInToQwen { return }
        now = Date()
        let expired = states[id]?.snapshot?.discardExpired(at: now) == true
        if tasks[id] != nil {
            if expired { pending.insert(id) }
            return
        }
        states[id, default: ProviderState()].isRefreshing = true
        tasks[id] = Task { [weak self] in
            let result: Result<ProviderSnapshot, Error>
            do { result = .success(try await provider.read()) }
            catch { result = .failure(error) }
            guard !Task.isCancelled else { return }
            self?.finish(id, result)
        }
        update()
    }

    private func finish(_ id: ProviderID, _ result: Result<ProviderSnapshot, Error>) {
        tasks.removeValue(forKey: id)
        now = Date()
        var current = state(id)
        switch result {
        case .success(let snapshot):
            current = ProviderState(snapshot: snapshot)
        case .failure(DeepSeekError.unconfigured):
            current = ProviderState(needsKey: true)
        case .failure(let error as QwenError):
            if [.signedOut, .denied, .wrongSite, .missing, .loginFailed].contains(error) {
                current = ProviderState()
            }
            current.isRefreshing = false
            current.qwenError = error
            current.error = error.localizedDescription
        case .failure(let error):
            current.isRefreshing = false
            current.error = error.localizedDescription
        }
        let expired = current.snapshot?.discardExpired(at: now) == true
        states[id] = current
        if id == .antigravity { updateAgyPlan() }
        if pending.remove(id) != nil || expired {
            refresh(id)
        } else {
            update()
        }
    }

    // 只有跨过自动刷新刻度才全部查询，单个窗口到期只触发对应的平台。
    func tick(at time: Date) {
        now = time
        let allDue = nextRegular.map { $0 <= time } ?? false
        if allDue { nextRegular = interval.nextDate(after: time) }
        for id in visible {
            let expired = states[id]?.snapshot?.discardExpired(at: time) == true
            if expired && tasks[id] != nil { pending.insert(id) }
            if (allDue || expired) && !state(id).needsKey { refresh(id) }
        }
        update()
    }

    private func update() {
        onUpdate?()
        guard var next = nextRegular else { return }
        timer?.invalidate()
        for (id, state) in states {
            guard let snapshot = state.snapshot else { continue }
            if let reset = snapshot.nextReset { next = min(next, reset) }
            if state.error != nil { continue }
            if let change = display(id).countdown?.nextChange {
                next = min(next, change)
            }
            for group in snapshot.groups {
                guard let reset = group.weeklyQuota?.reset else { continue }
                let allocation = WeeklyAllocation(reset: reset, days: allocationDays(for: id),
                                                  workHoursPerDay: workHoursPerDay(for: id))
                if let change = allocation.nextChange(after: now) { next = min(next, change) }
                let reminder = reset.addingTimeInterval(-86_400)
                if reminder > now { next = min(next, reminder) }
            }
        }
        let scheduled = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.tick(at: Date()) }
        }
        timer = scheduled
        RunLoop.main.add(scheduled, forMode: .common)
    }
}
