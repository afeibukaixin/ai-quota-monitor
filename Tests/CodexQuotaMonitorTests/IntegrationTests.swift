import Foundation
import Testing
import StatusLineKit
@testable import CodexQuotaMonitor

private final class TestBundleMarker: NSObject {}

private struct Sandbox {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("Quota's test \(UUID().uuidString)")
    var settings: URL { root.appendingPathComponent("config/settings.json") }
    var support: URL { root.appendingPathComponent("Application Support") }
    var helper: URL {
        Bundle(for: TestBundleMarker.self).bundleURL.deletingLastPathComponent().appendingPathComponent("QuotaStatusLine")
    }

    init() throws {
        try FileManager.default.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    func integration(_ terminal: Terminal) -> StatusLineIntegration {
        StatusLineIntegration(terminal, config: settings, directory: support, helper: helper)
    }

    func dispose() { try? FileManager.default.removeItem(at: root) }

    func json() throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any])
    }

    func set(_ input: [String: Any]) throws {
        try JSONSerialization.data(withJSONObject: input).write(to: settings)
    }

    func run(_ command: String, input: Data) throws -> Data {
        let process = Process()
        let stdin = Pipe(), stdout = Pipe()
        process.currentDirectoryURL = root
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.standardInput = stdin
        process.standardOutput = stdout
        process.environment = ["PATH": "/usr/bin:/bin", "SAMPLE_VALUE": "unchanged"]
        try process.run()
        try stdin.fileHandleForWriting.write(contentsOf: input)
        try stdin.fileHandleForWriting.close()
        let result = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        return result
    }
}

struct IntegrationTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let input = Data(#"""
    {"rate_limits":{"five_hour":{"used_percentage":10.25,"resets_at":1800000300},
                    "seven_day":{"used_percentage":42,"resets_at":1800302400}},
     "email":"ignored@example.org","session_id":"private","transcript_path":"/private/path","workspace":{"current_dir":"secret"}}
    """#.utf8)

    @Test func navigationSeparatesBrowsingFromPinning() {
        var nav = PanelNavigation()
        let all = Set(ProviderID.allCases)
        #expect(nav.current(in: all, pinned: .claude) == .claude)
        nav.selected = .deepSeek
        #expect(nav.current(in: all, pinned: .claude) == .deepSeek)
        #expect(nav.current(in: [.codex, .claude], pinned: .claude) == .claude)
        nav = PanelNavigation()
        #expect(nav.current(in: all, pinned: .antigravity) == .antigravity)
    }

    @Test func providerBadges() {
        #expect(MembershipPlan.parse("pro", for: .codex) == .pro)
        #expect(MembershipPlan.parse("Google AI Pro", for: .antigravity) == .googlePro)
        #expect(MembershipPlan.parse("Ultra", for: .antigravity) == .googleUltra)
        #expect(MembershipPlan.parse("pro", for: .claude) == .claudePro)
        #expect(MembershipPlan.parse("max", for: .claude) == .claudeMax)
        #expect(MembershipPlan.parse("ULTRA", for: .claude) == .claudeUltra)
        #expect(MembershipPlan.parse("Team", for: .claude) == .claudeTeam)
        #expect(MembershipPlan.parse("enterprise", for: .claude) == .claudeEnterprise)
        #expect(MembershipPlan.parse("pro", for: .deepSeek) == nil)
        #expect(MembershipPlan.parse("other", for: .antigravity) == nil)
        #expect(MembershipPlan.parse("plus", for: .claude) == nil)
    }

    @Test func claudeReadsOnlyVerifiedAccountsAndExpiresIndependently() throws {
        let sandbox = try Sandbox()
        defer { sandbox.dispose() }
        let dir = sandbox.root
        let account = Data(#"{"loggedIn":true,"authMethod":"claude.ai","email":"first@example.org","orgId":"one","subscriptionType":"max","loginExpiresAt":"2027-02-01T00:00:00Z"}"#.utf8)
        let initial = try ClaudeProvider.decode(account, directory: dir, now: now)
        #expect(initial.claudeState == .waiting)
        #expect(initial.membershipExpiresAt == nil)
        #expect(initial.plan == .claudeMax)
        let tag = try String(contentsOf: dir.appendingPathComponent("account"), encoding: .utf8)
        #expect(!tag.contains("@"))
        let sample = try StatusSample.parse(input, for: .claude, now: now, accountTag: tag)
        try sample.write(in: dir)
        let stored = try String(contentsOf: dir.appendingPathComponent("sample.json"), encoding: .utf8)
        #expect(!stored.contains("private") && !stored.contains("@") && !stored.contains("secret"))
        let latest = try ClaudeProvider.decode(account, directory: dir, now: now.addingTimeInterval(180))
        #expect(latest.claudeState == .ready)
        #expect(latest.sampledAt == now)
        #expect(latest.groups.first?.weeklyQuota?.actualRemaining == 58)
        #expect(latest.groups.first?.fiveHourQuota?.actualRemaining == 89.75)
        #expect(latest.groups.first?.weeklyQuota?.fetchedAt == now)
        let elapsed = try ClaudeProvider.decode(account, directory: dir, now: now.addingTimeInterval(300))
        #expect(elapsed.groups.first?.weeklyQuota != nil)
        #expect(elapsed.groups.first?.fiveHourQuota == nil)
        let expired = try ClaudeProvider.decode(account, directory: dir, now: now.addingTimeInterval(302400))
        #expect(expired.groups.isEmpty)
        #expect(expired.claudeState == .waiting)
        let switched = Data(#"{"loggedIn":true,"authMethod":"claude.ai","email":"first@example.org","orgId":"two"}"#.utf8)
        let next = try ClaudeProvider.decode(switched, directory: dir, now: now)
        #expect(next.groups.isEmpty && next.plan == nil)
        #expect(StatusSample.load(in: dir) == nil)
        try sample.write(in: dir)
        #expect(try ClaudeProvider.decode(switched, directory: dir, now: now).groups.isEmpty)
        let signedOut = try ClaudeProvider.decode(Data(#"{"loggedIn":false}"#.utf8), directory: dir, now: now)
        #expect(signedOut.claudeState == .loggedOut)
        #expect(StatusSample.load(in: dir) == nil)
    }

    @Test func noGuessingWhenDisabledOrMissingFields() throws {
        let login = Data(#"{"loggedIn":true,"authMethod":"claude.ai","subscriptionType":"pro"}"#.utf8)
        let disabled = try ClaudeProvider.decode(login, directory: nil, now: now)
        #expect(disabled.claudeState == .disabled)
        #expect(disabled.plan == .claudePro)
        let key = Data(#"{"loggedIn":true,"authMethod":"api_key","subscriptionType":"pro"}"#.utf8)
        let unsupported = try ClaudeProvider.decode(key, directory: nil, now: now)
        #expect(unsupported.claudeState == .unsupported)
        #expect(unsupported.plan == nil)
        let invalid = Data(#"{"rate_limits":{"five_hour":{"used_percentage":101,"resets_at":1800000300}}}"#.utf8)
        #expect(try StatusSample.parse(invalid, for: .claude, now: now).fiveHour == nil)
        #expect(try StatusSample.parse(Data("{}".utf8), for: .claude, now: now).sevenDay == nil)
        let partial = Data(#"{"rate_limits":{"five_hour":{"used_percentage":86},"seven_day":{"used_percentage":7,"resets_at":1800000300}}}"#.utf8)
        #expect(try StatusSample.parse(partial, for: .claude, now: now).sevenDay?.used_percentage == 7)
    }

    @Test func antigravityNeedsLiveSessionAndMatchingLoginAndQuota() throws {
        let data = Data(#"""
        {"email":"persona@example.org","plan_tier":"Ultra","quota":{
        "gemini-weekly":{"remaining_fraction":0.6,"reset_time":"2027-01-15T09:00:00Z"}}}
        """#.utf8)
        let revision = now.addingTimeInterval(-1)
        let sample = try StatusSample.parse(data, for: .antigravity, now: now, agyPID: 42, loginRevision: revision)
        let expected = ["gemini-weekly": now.addingTimeInterval(3600)]
        #expect(sample.matchesUsage(expected, fetchedAt: now, revision: revision, now: now, isLive: { $0 == 42 }))
        #expect(!sample.matchesUsage(expected, fetchedAt: now, revision: now, now: now, isLive: { _ in true }))
        #expect(!sample.matchesUsage(expected, fetchedAt: now, revision: revision, now: now, isLive: { _ in false }))
        #expect(!sample.matchesUsage([:], fetchedAt: now, revision: revision, now: now, isLive: { _ in true }))
        #expect(!sample.matchesUsage(expected, fetchedAt: now, revision: revision, now: now.addingTimeInterval(3600), isLive: { _ in true }))
        #expect(sample.tier == "ultra")
        #expect(try !String(decoding: JSONEncoder().encode(sample), as: UTF8.self).contains("persona"))
        #expect(try StatusSample.parse(data, for: .antigravity, now: now).tier == nil)
    }

    @Test func rollingFiveHourResetRequiresAnotherVerifiedBucket() throws {
        let data = Data(#"""
        {"email":"test@example.org","plan_tier":"Pro","quota":{
        "gemini-5h":{"reset_time":"2027-01-15T13:00:00Z"},
        "gemini-weekly":{"reset_time":"2027-01-15T09:00:00Z"}}}
        """#.utf8)
        let revision = now.addingTimeInterval(-60)
        var sample = try StatusSample.parse(data, for: .antigravity, now: now, agyPID: 42, loginRevision: revision)
        let readAt = now.addingTimeInterval(300)
        let rolling = readAt.addingTimeInterval(18_000)
        var usage = ["gemini-weekly": now.addingTimeInterval(3600), "gemini-5h": rolling]
        func matches(_ date: Date) -> Bool {
            sample.matchesUsage(usage, fetchedAt: date, revision: revision, now: readAt, isLive: { _ in true })
        }
        #expect(matches(readAt))
        #expect(!matches(revision.addingTimeInterval(-1)))
        usage["gemini-weekly"] = now.addingTimeInterval(3602)
        #expect(!matches(readAt))
        usage["gemini-weekly"] = now.addingTimeInterval(3600)
        usage["gemini-5h"] = rolling.addingTimeInterval(-600)
        #expect(!matches(readAt))
        usage["gemini-5h"] = rolling
        sample.resets?["gemini-weekly"] = nil
        #expect(!matches(readAt))
    }

    @Test(arguments: Terminal.allCases)
    func preservesTerminalCommandAndRestoresSettings(_ terminal: Terminal) throws {
        let sandbox = try Sandbox()
        defer { sandbox.dispose() }
        let bridge = sandbox.integration(terminal)
        let original: [String: Any] = ["type": "command", "padding": 2, "refreshInterval": 60,
                                       "command": #"printf '%s\n' "$SAMPLE_VALUE"; cat"#]
        try sandbox.set(["statusLine": original, "extra": ["untouched": true]])
        try bridge.setActive(true)
        try bridge.setActive(true)
        #expect(bridge.state == .active)
        var settings = try sandbox.json()
        let line = try #require(settings["statusLine"] as? [String: Any])
        #expect(line["padding"] as? Int == 2)
        let command = try #require(line["command"] as? String)
        let testInput = Data(#"{"session_id":"secret","rate_limits":{"five_hour":{"used_percentage":12,"resets_at":2100000000}}}"#.utf8)
        let output = try sandbox.run(command, input: testInput)
        #expect(output == Data("unchanged\n".utf8) + testInput)
        if terminal == .claude {
            #expect(StatusSample.load(in: sandbox.support)?.fiveHour?.used_percentage == 12)
        }
        settings["later"] = "preserved"
        try sandbox.set(settings)
        try bridge.setActive(false)
        let restored = try sandbox.json()
        #expect((restored["statusLine"] as? NSDictionary)?.isEqual(original as NSDictionary) == true)
        #expect(restored["later"] as? String == "preserved")
        #expect(bridge.state == .off && StatusSample.load(in: sandbox.support) == nil)
    }

    @Test func newConfigIsReversibleAndDoesNotReplaceAgyDisplay() throws {
        let sandbox = try Sandbox()
        defer { sandbox.dispose() }
        let agy = sandbox.integration(.antigravity)
        #expect(agy.state == .off)
        try agy.setActive(true)
        let line = try #require(sandbox.json()["statusLine"] as? [String: Any])
        #expect(line["stack_with_default"] as? Bool == true)
        let command = try #require(line["command"] as? String)
        #expect(try sandbox.run(command, input: Data("{}".utf8)).isEmpty)
        try agy.setActive(false)
        #expect(!FileManager.default.fileExists(atPath: sandbox.settings.path))
    }

    @Test func preservesExactBytesAndPrivatePermissions() throws {
        let sandbox = try Sandbox()
        defer { sandbox.dispose() }
        let bridge = sandbox.integration(.claude)
        let fixtures = [
            #"{ "theme": "dark", "settings":{"statusLine":{"command":"other"}} }"#,
            #"{ "statusLine" : { "command" : "printf 'a \", } {'", "type":"command" }, "x": 12.00 }"#,
            #"{ "array" : ["statusLine", { "a":12 }], "statusLine": {"command":"cat"} }"#,
            "{  \n  }\n"
        ]
        for fixture in fixtures {
            let raw = Data(fixture.utf8)
            try raw.write(to: sandbox.settings)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: sandbox.settings.path)
            try bridge.setActive(true)
            try bridge.setActive(false)
            #expect(try Data(contentsOf: sandbox.settings) == raw)
            let mode = try FileManager.default.attributesOfItem(atPath: sandbox.settings.path)[.posixPermissions] as? Int
            #expect(mode == 0o600)
        }
    }

    @Test func neverOverwritesExternalChangesOrMalformedConfig() throws {
        let sandbox = try Sandbox()
        defer { sandbox.dispose() }
        let bridge = sandbox.integration(.claude)
        try Data("{".utf8).write(to: sandbox.settings)
        #expect(throws: IntegrationError.unsupported) { try bridge.setActive(true) }
        #expect(try Data(contentsOf: sandbox.settings) == Data("{".utf8))
        try sandbox.set(["theme": "dark"])
        try bridge.setActive(true)
        try sandbox.set(["statusLine": ["command": "echo edited"]])
        let changed = try Data(contentsOf: sandbox.settings)
        #expect(bridge.state == .conflict)
        #expect(throws: IntegrationError.conflict) { try bridge.setActive(false) }
        #expect(try Data(contentsOf: sandbox.settings) == changed)
    }
}
