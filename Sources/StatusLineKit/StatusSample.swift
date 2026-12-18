import Darwin
import Foundation

public enum Terminal: String, Codable, Sendable, CaseIterable {
    case claude, antigravity

    public var config: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        if self == .claude, let path = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], path.hasPrefix("/") {
            return URL(fileURLWithPath: path).appendingPathComponent("settings.json")
        }
        let folder = self == .claude ? ".claude" : ".gemini/antigravity-cli"
        return home.appendingPathComponent(folder).appendingPathComponent("settings.json")
    }

    public var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.xiaoafei.codex-quota-monitor/StatusLine")
            .appendingPathComponent(rawValue)
    }

    // 只比较本机登录文件的修改时间，不打开文件或读取任何凭据。
    public var loginRevision: Date? {
        guard self == .antigravity else { return nil }
        let file = config.deletingLastPathComponent().appendingPathComponent("antigravity-oauth-token")
        return try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}

public struct UsageWindow: Codable, Equatable, Sendable {
    public let used_percentage: Double
    public let resets_at: TimeInterval

    public var reset: Date { Date(timeIntervalSince1970: resets_at) }

    public func valid(at now: Date) -> Bool {
        (0...100).contains(used_percentage) && resets_at.isFinite && reset > now
    }
}

public struct StatusSample: Codable, Equatable, Sendable {
    public var sampledAt: Date
    public var fiveHour: UsageWindow?
    public var sevenDay: UsageWindow?
    public var tier: String?
    public var resets: [String: Date]?
    public var agyPID: Int32?
    public var loginRevision: Date?
    public var accountTag: String?

    private struct ClaudeInput: Decodable {
        let rate_limits: Limits?
        struct Limits: Decodable {
            let five_hour, seven_day: UsageWindow?
            enum CodingKeys: String, CodingKey { case five_hour, seven_day }

            init(from decoder: Decoder) throws {
                let windows = try decoder.container(keyedBy: CodingKeys.self)
                five_hour = try? windows.decode(UsageWindow.self, forKey: .five_hour)
                seven_day = try? windows.decode(UsageWindow.self, forKey: .seven_day)
            }
        }
    }

    private struct AgyInput: Decodable {
        let plan_tier, email: String?
        let quota: [String: Bucket]?
        struct Bucket: Decodable {
            let reset_time: String?
            let disabled: Bool?
        }
    }

    public static func parse(_ data: Data, for terminal: Terminal, now: Date,
                             accountTag: String? = nil, agyPID: Int32? = nil,
                             loginRevision: Date? = nil) throws -> StatusSample {
        var result = StatusSample(sampledAt: now)
        switch terminal {
        case .claude:
            let limits = try JSONDecoder().decode(ClaudeInput.self, from: data).rate_limits
            if let window = limits?.five_hour, window.valid(at: now) { result.fiveHour = window }
            if let window = limits?.seven_day, window.valid(at: now) { result.sevenDay = window }
            result.accountTag = accountTag
        case .antigravity:
            let input = try JSONDecoder().decode(AgyInput.self, from: data)
            guard input.email?.isEmpty == false, let tier = input.plan_tier?.lowercased(),
                  ["free", "plus", "pro", "ultra", "google ai plus", "google ai pro", "google ai ultra"].contains(tier),
                  let agyPID, let loginRevision else { return result }
            let normal = ISO8601DateFormatter()
            let precise = ISO8601DateFormatter()
            precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let resets = input.quota?.compactMapValues { bucket -> Date? in
                guard bucket.disabled != true, let text = bucket.reset_time,
                      let reset = normal.date(from: text) ?? precise.date(from: text), reset > now else { return nil }
                return reset
            }
            guard let resets, !resets.isEmpty else { return result }
            result.tier = tier
            result.resets = resets
            result.agyPID = agyPID
            result.loginRevision = loginRevision
        }
        return result
    }

    public func matchesUsage(_ usage: [String: Date], fetchedAt: Date, revision: Date?, now: Date,
                             isLive: (Int32) -> Bool) -> Bool {
        guard let agyPID, isLive(agyPID), let revision, revision == loginRevision,
              let resets, sampledAt <= now, sampledAt >= revision, fetchedAt >= revision else { return false }
        var confirmed = false
        for (id, reset) in resets where reset > now {
            guard let other = usage[id], other > now else { return false }
            // agy 对部分 5 小时窗口返回「查询时刻 + 5 小时」，两次查询的
            // 绝对时间会不同。这类窗口不能单独用来核对账号。
            if id.hasSuffix("-5h"),
               abs(reset.timeIntervalSince(sampledAt) - 18_000) < 30,
               abs(other.timeIntervalSince(fetchedAt) - 18_000) < 30 {
                continue
            }
            guard abs(reset.timeIntervalSince(other)) < 1 else { return false }
            confirmed = true
        }
        return confirmed
    }

    public static func load(in directory: URL) -> StatusSample? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("sample.json")) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    public func write(in directory: URL) throws {
        if var previous = Self.load(in: directory) {
            guard previous.sampledAt <= sampledAt else { return }
            // 终端光标、目录或上下文变化不会产生新的额度采样。
            previous.sampledAt = sampledAt
            if previous == self { return }
        }
        try JSONEncoder().encode(self).write(to: directory.appendingPathComponent("sample.json"), options: .atomic)
    }
}

// 核对 agy 进程仍在运行。只读进程名与父进程 ID，不读取参数或环境变量。
public enum CLIProcess {
    private static func info(_ pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return info
    }

    public static func isAgy(_ pid: Int32) -> Bool {
        guard var entry = info(pid), entry.pbi_uid == getuid() else { return false }
        return withUnsafeBytes(of: &entry.pbi_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) == "agy" }
    }

    public static func agyAncestor() -> Int32? {
        var pid = getppid()
        for _ in 0..<6 {
            if isAgy(pid) { return pid }
            guard pid > 1, let parent = info(pid)?.pbi_ppid else { break }
            pid = Int32(parent)
        }
        return nil
    }
}
