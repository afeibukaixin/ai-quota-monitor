import StatusLineKit
import Foundation

enum AntigravityError: LocalizedError {
    case missing, signedOut, outdated, timedOut, failed, unsupported

    var errorDescription: String? {
        switch self {
        case .missing: "未找到 Antigravity CLI，请安装 agy"
        case .signedOut: "请先用 Google 账号登录 agy"
        case .outdated: "当前 agy 不支持 usage，请升级至 1.5.22 或更高版本"
        case .timedOut: "读取 Antigravity 额度超时"
        case .failed: "读取失败，请检查 agy 登录状态和网络"
        case .unsupported: "未获取到有效的模型额度，请检查 agy 版本和登录方式"
        }
    }
}

struct AntigravityProvider: QuotaProvider {
    let id = ProviderID.antigravity

    static var executable: String? {
        let files = FileManager.default
        let home = files.homeDirectoryForCurrentUser.path
        let bundled = "/Applications/Antigravity.app/Contents/Resources/bin/agy"
        return ["\(home)/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy",
                bundled, home + bundled].first(where: files.isExecutableFile(atPath:))
    }

    func read() async throws -> ProviderSnapshot {
        try await Task.detached(priority: .utility) {
            guard let executable = Self.executable else { throw AntigravityError.missing }
            let data: Data
            do {
                data = try CLIJSON.run(executable: executable, arguments: ["usage", "--json"])
            } catch CLIJSON.Failure.timedOut { throw AntigravityError.timedOut }
            catch CLIJSON.Failure.diagnostic(let message) { throw Self.failure(message) }
            catch { throw AntigravityError.failed }
            return try Self.decode(data, now: Date())
        }.value
    }

    private static func failure(_ message: String) -> AntigravityError {
        let text = message.lowercased()
        if ["unknown command", "unknown subcommand", "unrecognized command"].contains(where: text.contains) {
            return .outdated
        }
        if ["login", "authentication", "sign in", "logged in", "api key", "unauthenticated"].contains(where: text.contains) {
            return .signedOut
        }
        return .failed
    }

    private struct Reply: Decodable {
        let status: String
        let error: String?
        let command: Command?
        struct Command: Decodable {
            let name: String
            let data: Usage?
        }
        struct Usage: Decodable { let groups: [Group] }
        struct Group: Decodable {
            let name: String
            let buckets: [Bucket]
        }
        struct Bucket: Decodable {
            let id, name, window, reset_time: String?
            let remaining_fraction: Double?
            let remaining_count, remaining_amount: Int?
        }
    }

    static func decode(_ data: Data, now: Date) throws -> ProviderSnapshot {
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw AntigravityError.unsupported
        }
        guard reply.status == "SUCCESS" else { throw failure(reply.error ?? "") }
        guard reply.command?.name == "usage", let source = reply.command?.data?.groups else {
            throw AntigravityError.unsupported
        }
        let parser = ISO8601DateFormatter()
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var groups = [QuotaGroup]()
        var resets = [String: Date]()
        for item in source {
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !groups.contains(where: { $0.id == name }) else { continue }
            var group = QuotaGroup(id: name, name: name)
            for bucket in item.buckets {
                let reset = bucket.reset_time.flatMap { parser.date(from: $0) ?? precise.date(from: $0) }
                if let reset, reset <= now { continue }
                if let id = bucket.id, let reset { resets[id] = reset }
                let label = bucket.name ?? bucket.window ?? "剩余次数"
                if let fraction = bucket.remaining_fraction, (0...1).contains(fraction) {
                    func window(_ period: QuotaWindow.Period) -> QuotaWindow {
                        QuotaWindow(period: period, used: 100 - fraction * 100, reset: reset, fetchedAt: now)
                    }
                    switch bucket.window {
                    case "weekly": group.weeklyQuota = window(.week)
                    case "5h": group.fiveHourQuota = window(.fiveHours)
                    default:
                        group.otherLimits.append(.init(label: label, remaining: .percent(fraction * 100), reset: reset))
                    }
                } else if let count = bucket.remaining_count ?? bucket.remaining_amount, count >= 0 {
                    group.otherLimits.append(.init(label: label, remaining: .count(count), reset: reset))
                }
            }
            if !group.isEmpty { groups.append(group) }
        }
        guard !groups.isEmpty else { throw AntigravityError.unsupported }
        return ProviderSnapshot(fetchedAt: now, groups: groups, agyResets: resets)
    }
}
