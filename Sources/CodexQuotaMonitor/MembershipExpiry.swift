import Foundation

// 只提取本机当前登录的订阅信息。原始凭据不进入额度快照或持久化存储。
enum MembershipExpiry {
    private struct Login: Decodable {
        struct Tokens: Decodable {
            let accountId: String
            let idToken: String
        }
        let authMode: String?
        let tokens: Tokens
    }

    private struct Claims: Decodable {
        struct Subscription: Decodable {
            let chatgptAccountId: String
            let chatgptPlanType: String
            let chatgptSubscriptionActiveUntil: String
        }
        let email: String?
        let subscription: Subscription

        enum CodingKeys: String, CodingKey {
            case email
            case subscription = "https://api.openai.com/auth"
        }
    }

    static func read(plan: MembershipPlan, email: String) -> Date? {
        let home = ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap {
            $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true)
        } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        guard let data = try? Data(contentsOf: home.appendingPathComponent("auth.json")) else { return nil }
        return expiration(in: data, plan: plan, email: email)
    }

    static func expiration(in data: Data, plan: MembershipPlan, email: String) -> Date? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let login = try? decoder.decode(Login.self, from: data),
              login.authMode == nil || login.authMode == "chatgpt",
              !login.tokens.accountId.isEmpty, !email.isEmpty else { return nil }

        // JWT 的第二段采用 Base64URL。这里只读取显示信息，不用于身份认证。
        let segments = login.tokens.idToken.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3, segments.allSatisfy({ !$0.isEmpty }) else { return nil }
        var encoded = segments[1].replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard let payload = Data(base64Encoded: encoded),
              let claims = try? decoder.decode(Claims.self, from: payload),
              claims.email?.caseInsensitiveCompare(email) == .orderedSame,
              claims.subscription.chatgptAccountId == login.tokens.accountId,
              claims.subscription.chatgptPlanType.lowercased() == plan.rawValue else { return nil }

        // 订阅本期截止时间与登录令牌的 exp、额度窗口的 resetsAt 分别独立。
        let value = claims.subscription.chatgptSubscriptionActiveUntil
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = parser.date(from: value) { return date }
        parser.formatOptions = [.withInternetDateTime]
        return parser.date(from: value)
    }
}

struct QuotaCountdown {
    enum Kind { case membership, weeklyReset }
    enum Level { case normal, warning, urgent }

    let kind: Kind
    let level: Level
    let text: String
    let nextChange: Date

    var accessibilityLabel: String { kind == .membership ? "会员\(text)" : text }

    init?(provider: ProviderID, expiresAt: Date?, weekReset: Date?, now: Date) {
        guard provider != .deepSeek else { return nil }
        let end: Date
        if let expiresAt, expiresAt > now {
            end = expiresAt
            kind = .membership
        } else if provider == .antigravity || provider == .claude, let weekReset, weekReset > now {
            end = weekReset
            kind = .weeklyReset
        } else {
            return nil
        }

        let seconds = end.timeIntervalSince(now)
        level = seconds <= 86_400 ? .urgent : (seconds <= 3 * 86_400 ? .warning : .normal)
        let hours = Int(seconds / 3_600)
        let duration: String
        if hours >= 24 {
            let rest = hours % 24
            duration = "\(hours / 24) 天" + (rest == 0 ? "" : " \(rest) 小时")
        } else if hours > 0 {
            duration = "\(hours) 小时"
        } else if seconds >= 60 {
            duration = "\(Int(seconds / 60)) 分钟"
        } else {
            duration = "不足 1 分钟"
        }
        text = (kind == .weeklyReset ? "距周重置 " : (seconds < 60 ? "" : "剩 ")) + duration

        // 只在可见的数字或颜色改变时重绘，最后一分钟直接等到截止时刻。
        let unit: TimeInterval = hours > 0 ? 3_600 : 60
        let wholeUnits = floor(seconds / unit)
        let change = wholeUnits == 0 ? end : end.addingTimeInterval(-wholeUnits * unit + 0.01)
        let threshold: TimeInterval = seconds > 3 * 86_400 ? 3 * 86_400 : 86_400
        if kind == .membership && seconds > threshold {
            nextChange = min(change, end.addingTimeInterval(-threshold))
        } else {
            nextChange = change
        }
    }
}
