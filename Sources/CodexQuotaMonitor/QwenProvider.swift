import Foundation

struct AliyunBalance: Sendable {
    let currency: String
    let available, cash: Decimal

    var displayAvailable: String { AccountBalance.format(available, currency: currency) }
    var displayCash: String { AccountBalance.format(cash, currency: currency) }
}

enum QwenError: LocalizedError {
    case missing, signedOut, denied, wrongSite, timedOut, malformed, failed, loginFailed

    var errorDescription: String? {
        switch self {
        case .missing: "请安装或升级阿里云 CLI（3.3.0 或以上版本）"
        case .signedOut: "请登录阿里云或重新授权"
        case .denied: "当前身份无权查询余额，请检查阿里云账务读取权限"
        case .wrongSite: "账号与站点不匹配，请选择正确的站点重新登录"
        case .timedOut: "阿里云请求超时，请重试"
        case .malformed: "阿里云未返回有效的账户余额"
        case .failed: "余额查询失败，请检查网络后重试"
        case .loginFailed: "未完成登录，请检查浏览器授权和 CLI 版本后重试"
        }
    }
}

struct QwenProvider: QuotaProvider {
    enum Site: String, CaseIterable {
        case china = "CN", international = "INTL"
        var label: String { self == .china ? "中国站" : "国际站" }
        var region: String { self == .china ? "cn-hangzhou" : "ap-southeast-1" }
        var profile: String { "quota-monitor-" + rawValue.lowercased() }
    }

    let id = ProviderID.qwen
    let site: Site
    var executable: String? = QwenProvider.cli
    var home = URL.applicationSupportDirectory
        .appending(path: "com.xiaoafei.codex-quota-monitor/Aliyun", directoryHint: .isDirectory)

    static var cli: String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/opt/homebrew/bin/aliyun", "/usr/local/bin/aliyun", home + "/.local/bin/aliyun"]
            .first(where: FileManager.default.isExecutableFile(atPath:))
    }

    // 隔离 CLI 的默认配置与环境凭据，令牌只交由官方 CLI 管理。
    private var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment.filter {
            ["PATH", "TMPDIR", "LANG", "LC_ALL", "HTTPS_PROXY", "HTTP_PROXY", "NO_PROXY",
             "https_proxy", "http_proxy", "no_proxy"].contains($0.key)
        }
        env["HOME"] = home.path
        return env
    }

    func login() async throws {
        guard let executable else { throw QwenError.missing }
        try await Task.detached(priority: .userInitiated) {
            do {
                try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                _ = try CLIJSON.execute(executable: executable,
                    arguments: ["configure", "--mode", "OAuth", "--profile", site.profile],
                    timeout: 300, environment: environment, requireSuccess: true,
                    prompts: [("OAuth Site Type", site.rawValue), ("Default Region Id", site.region),
                              ("Default Language", "zh")])
            } catch CLIJSON.Failure.timedOut { throw QwenError.timedOut }
            catch CLIJSON.Failure.diagnostic(let message) { throw Self.failure(message, fallback: .loginFailed) }
            catch { throw QwenError.loginFailed }
        }.value
    }

    func read() async throws -> ProviderSnapshot {
        guard let executable else { throw QwenError.missing }
        guard FileManager.default.fileExists(atPath: home.appending(path: ".aliyun/config.json").path) else {
            throw QwenError.signedOut
        }
        return try await Task.detached(priority: .utility) {
            let data: Data
            do {
                (data, _) = try CLIJSON.execute(executable: executable,
                    arguments: ["bssopenapi", "QueryAccountBalance", "--profile", site.profile, "--region", site.region],
                    timeout: 20, environment: environment, requireSuccess: true)
            } catch CLIJSON.Failure.timedOut { throw QwenError.timedOut }
            catch CLIJSON.Failure.diagnostic(let message) { throw Self.failure(message) }
            catch { throw QwenError.failed }
            return try Self.decode(data, now: Date())
        }.value
    }

    static func failure(_ message: String, fallback: QwenError = .failed) -> QwenError {
        let text = message.lowercased()
        if text.contains("unknown flag") || text.contains("unexcepted authenticate mode") { return .missing }
        if text.contains("authsitefail") { return .wrongSite }
        if ["nopermission", "notauthorized", "forbidden", "accessdenied", "not allowed", "无权限"]
            .contains(where: text.contains) { return .denied }
        if ["unknown profile", "configurationerror", "expired", "invalid_grant", "refresh token",
            "securitytoken", "invalidaccesskeyid", "重新登录"].contains(where: text.contains) { return .signedOut }
        if text.contains("timeout") || text.contains("timed out") { return .timedOut }
        return fallback
    }

    private struct Reply: Decodable {
        let Success: Bool?
        let Code: String?
        let Data: Amounts?
        struct Amounts: Decodable {
            let AvailableAmount, AvailableCashAmount, Currency: String
        }
    }

    static func decode(_ data: Data, now: Date) throws -> ProviderSnapshot {
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw QwenError.malformed }
        guard reply.Success == true, reply.Code == nil || reply.Code == "200" else {
            throw failure(reply.Code ?? "")
        }
        guard let row = reply.Data, ["CNY", "USD", "JPY"].contains(row.Currency) else { throw QwenError.malformed }
        func parse(_ text: String) throws -> Decimal {
            guard text.wholeMatch(of: /^-?(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)(?:\.[0-9]+)?$/) != nil,
                  let amount = Decimal(string: text.replacingOccurrences(of: ",", with: ""),
                                       locale: Locale(identifier: "en_US_POSIX")), !amount.isNaN
            else { throw QwenError.malformed }
            return amount
        }
        let balance = try AliyunBalance(currency: row.Currency, available: parse(row.AvailableAmount),
                                        cash: parse(row.AvailableCashAmount))
        return ProviderSnapshot(fetchedAt: now, aliyunBalance: balance)
    }
}
