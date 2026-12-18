import Darwin
import Foundation

enum QuotaReadError: LocalizedError {
    case missingCLI
    case signedOut
    case unavailable
    case timedOut
    case noWeeklyWindow

    var errorDescription: String? {
        switch self {
        case .missingCLI: "未找到 Codex CLI"
        case .signedOut: "请先登录 Codex"
        case .unavailable: "读取失败，请检查 Codex 登录状态和网络"
        case .timedOut: "读取 Codex 额度超时"
        case .noWeeklyWindow: "未获取到有效的 Codex 周额度"
        }
    }
}

struct CodexProvider: QuotaProvider {
    let id = ProviderID.codex

    private struct Reply: Decodable {
        struct Failure: Decodable { let message: String }
        let error: Failure?
        let id: Int
        let result: Payload?
    }

    private struct Payload: Decodable {
        let rateLimitsByLimitId: [String: Bucket]?
        let rateLimits: Bucket?
        let account: Account?

        // 优先使用按额度类型分组的响应，缺失字段再从兼容格式中读取。
        var codexBuckets: [Bucket] {
            [rateLimitsByLimitId?["codex"], rateLimits]
                .compactMap { $0 }
                .filter { $0.limitId == nil || $0.limitId == "codex" }
        }
    }

    private struct Account: Decodable {
        let type: String?
        let email: String?
        let planType: String?
    }

    private struct Bucket: Decodable {
        let limitId: String?
        let planType: String?
        let primary: Window?
        let secondary: Window?

        func quota(for period: QuotaWindow.Period, at now: Date) -> QuotaWindow? {
            // 两种窗口的位置可能互换，按接口返回的分钟数分别查找。
            for case let window? in [primary, secondary] {
                guard window.windowDurationMins == period.rawValue,
                      let used = window.usedPercent, (0...100).contains(used),
                      let timestamp = window.resetsAt else { continue }
                let reset = Date(timeIntervalSince1970: timestamp)
                guard reset > now else { continue }
                return QuotaWindow(period: period, used: used, reset: reset, fetchedAt: now)
            }
            return nil
        }
    }

    private struct Window: Decodable {
        let windowDurationMins: Int?
        let usedPercent: Double?
        let resetsAt: TimeInterval?
    }

    func read() async throws -> ProviderSnapshot {
        try await Task.detached(priority: .utility) {
            do {
                return try Self.query()
            } catch let error as QuotaReadError {
                throw error
            } catch {
                throw QuotaReadError.unavailable
            }
        }.value
    }

    private static func query() throws -> ProviderSnapshot {
        let files = FileManager.default
        // Finder 启动的应用不会加载用户的 shell 配置。
        let candidates = [
            files.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/codex").path,
            "/opt/homebrew/bin/codex", "/usr/local/bin/codex",
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"
        ]
        guard let executable = candidates.first(where: files.isExecutableFile(atPath:)) else {
            throw QuotaReadError.missingCLI
        }

        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["app-server", "--stdio"]
        process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let writer = input.fileHandleForWriting
        let reader = output.fileHandleForReading
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
        defer {
            // 关闭标准输入，让本次查询启动的子进程自行退出。
            try? writer.close()
            try? reader.close()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
                if process.isRunning { process.terminate() }
            }
        }

        return try readSnapshot(from: reader.fileDescriptor, writer: writer)
    }

    private static func readSnapshot(from descriptor: Int32, writer: FileHandle) throws -> ProviderSnapshot {
        func send(_ json: String) throws {
            try writer.write(contentsOf: Data((json + "\n").utf8))
        }

        let deadline = ProcessInfo.processInfo.systemUptime + 20
        var buffer = [UInt8](repeating: 0, count: 16_384)
        var pending = Data()
        let decoder = JSONDecoder()

        // 所有请求共用同一进程和超时上限。按行拆分，跳过不属于当前请求的通知。
        func receive(id: Int) throws -> Payload? {
            while true {
                while let end = pending.firstIndex(of: 0x0A) {
                    let line = pending[..<end]
                    pending.removeSubrange(...end)
                    guard let reply = try? decoder.decode(Reply.self, from: line),
                          reply.id == id else { continue }
                    if let message = reply.error?.message.lowercased(),
                       ["not logged in", "login required", "authentication required", "unauthorized", "sign in"]
                        .contains(where: message.contains) { throw QuotaReadError.signedOut }
                    return reply.result
                }

                let remaining = deadline - ProcessInfo.processInfo.systemUptime
                guard remaining > 0 else { throw QuotaReadError.timedOut }
                var pipe = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
                let ready = poll(&pipe, 1, Int32(ceil(remaining * 1_000)))
                if ready == 0 { throw QuotaReadError.timedOut }
                if ready < 0 && errno == EINTR { continue }
                guard ready > 0 else { throw QuotaReadError.unavailable }

                let count = Darwin.read(descriptor, &buffer, buffer.count)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw QuotaReadError.unavailable }
                pending.append(contentsOf: buffer.prefix(count))
            }
        }

        func readAccount() throws -> Account? {
            try send(#"{"method":"account/read","id":3,"params":{"refreshToken":false}}"#)
            return try receive(id: 3)?.account
        }

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
        try send(#"{"method":"initialize","id":1,"params":{"clientInfo":{"name":"codex_quota_monitor","title":"AI Quota Monitor","version":"\#(version)"}}}"#)
        guard try receive(id: 1) != nil else { throw QuotaReadError.unavailable }
        try send(#"{"method":"initialized","params":{}}"#)
        try send(#"{"method":"account/rateLimits/read","id":2}"#)
        let limits = try receive(id: 2)
        let now = Date()
        // 同一个本地 CLI 会话核对当前账号，不刷新令牌。核对失败不影响额度显示。
        let account = try? readAccount()
        return try Self.snapshot(limits: limits, account: account, now: now)
    }

    static func decodeLimits(_ data: Data, now: Date) throws -> ProviderSnapshot {
        try snapshot(limits: JSONDecoder().decode(Payload.self, from: data), account: nil, now: now)
    }

    private static func snapshot(limits: Payload?, account: Account?, now: Date) throws -> ProviderSnapshot {
        let buckets = limits?.codexBuckets ?? []
        let weekly = buckets.lazy.compactMap { $0.quota(for: .week, at: now) }.first
        let fiveHour = buckets.lazy.compactMap { $0.quota(for: .fiveHours, at: now) }.first
        let planType = buckets.compactMap(\.planType).first { !$0.isEmpty } ?? account?.planType
        let plan = MembershipPlan.parse(planType, for: .codex)
        guard limits != nil || plan != nil else { throw QuotaReadError.unavailable }
        let expiration: Date?
        if let plan, let account, account.type == "chatgpt", let email = account.email,
           account.planType?.lowercased() == plan.rawValue {
            expiration = MembershipExpiry.read(plan: plan, email: email)
        } else {
            expiration = nil
        }
        let group = QuotaGroup(id: "codex", name: "Codex", weeklyQuota: weekly, fiveHourQuota: fiveHour)
        return ProviderSnapshot(fetchedAt: now, groups: [group], plan: plan, membershipExpiresAt: expiration)
    }
}
