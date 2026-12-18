import Foundation
import Security

enum DeepSeekError: LocalizedError {
    case unconfigured, keychain, invalidKey, throttled, failed, timedOut, malformed

    var errorDescription: String? {
        switch self {
        case .unconfigured: "添加 API Key 后查看账户余额"
        case .keychain: "无法访问钥匙串，请检查系统授权"
        case .invalidKey: "API Key 无效或没有权限，请在设置中更换"
        case .throttled: "查询过于频繁，请稍后重试"
        case .failed: "余额查询失败，请检查网络或稍后重试"
        case .timedOut: "查询 DeepSeek 余额超时"
        case .malformed: "未获取到有效的 DeepSeek 余额"
        }
    }
}

protocol APIKeyStore: Sendable {
    func load() async throws -> String?
    func replace(with value: String?) async throws
}

// 钥匙串访问可能等待用户授权，独立于主线程串行执行。
actor DeepSeekKeychain: APIKeyStore {
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.xiaoafei.codex-quota-monitor.deepseek",
         kSecAttrAccount as String: "api-key"]
    }

    func load() throws -> String? {
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = result as? Data,
              let value = String(data: bytes, encoding: .utf8), !value.isEmpty else {
            throw DeepSeekError.keychain
        }
        return value
    }

    func replace(with value: String?) throws {
        guard let value else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw DeepSeekError.keychain }
            return
        }
        let change = [kSecValueData as String: Data(value.utf8)]
        var status = SecItemUpdate(query as CFDictionary, change as CFDictionary)
        if status == errSecItemNotFound {
            var entry = query
            entry[kSecValueData as String] = Data(value.utf8)
            entry[kSecAttrLabel as String] = "AI 额度监控 · DeepSeek"
            status = SecItemAdd(entry as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw DeepSeekError.keychain }
    }
}

struct DeepSeekProvider: QuotaProvider {
    let id = ProviderID.deepSeek
    let keys: any APIKeyStore
    private let session: URLSession

    init(keys: any APIKeyStore, session: URLSession? = nil) {
        self.keys = keys
        self.session = session ?? Self.balanceSession
    }

    private static let balanceSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 20
        config.urlCache = nil
        config.httpCookieStorage = nil
        return URLSession(configuration: config)
    }()

    private final class DirectRequest: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    func read() async throws -> ProviderSnapshot {
        guard let key = try await keys.load() else { throw DeepSeekError.unconfigured }
        var request = URLRequest(url: URL(string: "https://api.deepseek.com/user/balance")!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request, delegate: DirectRequest())
        } catch let error as URLError where error.code == .timedOut {
            throw DeepSeekError.timedOut
        } catch {
            throw DeepSeekError.failed
        }
        guard let http = result.1 as? HTTPURLResponse else { throw DeepSeekError.failed }
        return try Self.decode(result.0, status: http.statusCode, now: Date())
    }

    private struct Reply: Decodable {
        let is_available: Bool
        let balance_infos: [Info]
        struct Info: Decodable {
            let currency, total_balance, granted_balance, topped_up_balance: String
        }
    }

    static func decode(_ data: Data, status: Int, now: Date) throws -> ProviderSnapshot {
        switch status {
        case 200: break
        case 401, 403: throw DeepSeekError.invalidKey
        case 429: throw DeepSeekError.throttled
        default: throw DeepSeekError.failed
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data), !reply.balance_infos.isEmpty else {
            throw DeepSeekError.malformed
        }
        func parse(_ text: String) throws -> Decimal {
            let scanner = Scanner(string: text)
            scanner.locale = Locale(identifier: "en_US_POSIX")
            scanner.charactersToBeSkipped = nil
            guard let amount = scanner.scanDecimal(), scanner.isAtEnd, !amount.isNaN else {
                throw DeepSeekError.malformed
            }
            return amount
        }
        let balances = try reply.balance_infos.map { row in
            guard row.currency == "CNY" || row.currency == "USD" else { throw DeepSeekError.malformed }
            return try AccountBalance(currency: row.currency, total: parse(row.total_balance),
                                      granted: parse(row.granted_balance), toppedUp: parse(row.topped_up_balance))
        }
        return ProviderSnapshot(fetchedAt: now, wallet: Wallet(isAvailable: reply.is_available, balances: balances))
    }
}
