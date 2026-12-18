import CryptoKit
import Foundation
import StatusLineKit

enum ClaudeConnection: Sendable {
    case notInstalled, loggedOut, unsupported, unknownAccount, disabled, waiting, ready, failed

    var message: String {
        switch self {
        case .notInstalled: "未找到 Claude Code"
        case .loggedOut: "请先登录 Claude Code"
        case .unsupported: "当前登录方式不提供订阅额度"
        case .unknownAccount: "无法核对当前 Claude 账号"
        case .disabled: "尚未启用 Claude 额度同步"
        case .waiting: "等待 Claude Code 返回额度"
        case .ready: "已同步"
        case .failed: "无法读取 Claude Code 登录状态"
        }
    }
}

struct ClaudeProvider: QuotaProvider {
    let id = ProviderID.claude
    var integration = StatusLineIntegration(.claude)

    static var executable: String? {
        let files = FileManager.default
        let home = files.homeDirectoryForCurrentUser.path
        var candidates = ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
                          "\(home)/.claude/local/claude"]
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            candidates += path.split(separator: ":").filter { $0.hasPrefix("/") }.map { "\($0)/claude" }
        }
        return candidates.first(where: files.isExecutableFile(atPath:))
    }

    struct Account: Decodable {
        let loggedIn: Bool
        let authMethod, subscriptionType, accountId, email, orgId: String?

        // 不保存账号原文。切换组织或账号时，之前会话的采样也要失效。
        var tag: String? {
            guard let identity = [accountId, email].compactMap({ $0 }).first(where: { !$0.isEmpty }) else {
                return nil
            }
            let value = identity.lowercased() + "\n" + (orgId ?? "")
            return Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
        }
    }

    func read() async throws -> ProviderSnapshot {
        try await Task.detached(priority: .utility) {
            guard let executable = Self.executable else {
                return ProviderSnapshot(fetchedAt: Date(), claudeState: .notInstalled)
            }
            let data: Data
            do {
                data = try CLIJSON.run(executable: executable, arguments: ["auth", "status"], timeout: 10)
            } catch {
                return ProviderSnapshot(fetchedAt: Date(), claudeState: .failed)
            }
            return try Self.decode(data, directory: integration.state == .active ? integration.directory : nil,
                                   now: Date())
        }.value
    }

    static func decode(_ data: Data, directory: URL?, now: Date) throws -> ProviderSnapshot {
        var result = ProviderSnapshot(fetchedAt: now, claudeState: .failed)
        guard let account = try? JSONDecoder().decode(Account.self, from: data) else { return result }
        guard account.loggedIn && account.authMethod == "claude.ai" else {
            if let directory {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent("account"))
                try? FileManager.default.removeItem(at: directory.appendingPathComponent("sample.json"))
            }
            result.claudeState = account.loggedIn ? .unsupported : .loggedOut
            return result
        }
        result.plan = MembershipPlan.parse(account.subscriptionType, for: .claude)
        guard let directory else { result.claudeState = .disabled; return result }
        guard let tag = account.tag else {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("account"))
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("sample.json"))
            result.claudeState = .unknownAccount
            return result
        }
        let marker = directory.appendingPathComponent("account")
        result.claudeState = .waiting
        if (try? String(contentsOf: marker, encoding: .utf8)) != tag {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("sample.json"))
            try tag.write(to: marker, atomically: true, encoding: .utf8)
            return result
        }
        guard let sample = StatusSample.load(in: directory), sample.accountTag == tag,
              sample.sampledAt <= now else { return result }

        func window(_ input: UsageWindow?, _ period: QuotaWindow.Period) -> QuotaWindow? {
            guard let input, input.valid(at: now) else { return nil }
            return QuotaWindow(period: period, used: input.used_percentage, reset: input.reset,
                               fetchedAt: sample.sampledAt)
        }
        let group = QuotaGroup(id: "claude", name: "Claude", weeklyQuota: window(sample.sevenDay, .week),
                               fiveHourQuota: window(sample.fiveHour, .fiveHours))
        result.sampledAt = sample.sampledAt
        if !group.isEmpty {
            result.claudeState = .ready
            result.groups = [group]
        }
        return result
    }
}
