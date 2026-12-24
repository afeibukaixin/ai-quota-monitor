import Foundation
import Testing
@testable import CodexQuotaMonitor

struct QwenTests {
    private func decode(available: String, cash: String = "100.00", currency: String = "CNY") throws -> AliyunBalance {
        let payload = """
        {"Code":"200","Success":true,"Data":{"AvailableAmount":"\(available)",
        "AvailableCashAmount":"\(cash)","Currency":"\(currency)","CreditAmount":"500.00"}}
        """
        return try #require(QwenProvider.decode(Data(payload.utf8), now: Date()).aliyunBalance)
    }

    @Test func distinguishesSharedAmounts() throws {
        let balance = try decode(available: "80.00")
        #expect(balance.displayAvailable == "¥80.00")
        #expect(balance.displayCash == "¥100.00")
        #expect(try decode(available: "-12.34").available == Decimal(string: "-12.34"))
        #expect(try decode(available: "0", currency: "USD").displayAvailable == "$0.00")
        #expect(try decode(available: "1,024.56", currency: "JPY").displayAvailable == "JPY 1024.56")
        #expect(try decode(available: "0.001").displayAvailable == "<¥0.01")
    }

    @Test func invalidDataIsNeverZero() {
        for value in ["", "1,0", "1.3元", "NaN", "100\n", "null"] {
            #expect(throws: QwenError.malformed) { try decode(available: value) }
        }
        #expect(throws: QwenError.malformed) { try decode(available: "1", cash: "") }
        #expect(throws: QwenError.malformed) { try decode(available: "1", currency: "") }
        let denied = Data(#"{"Success":false,"Code":"NoPermission"}"#.utf8)
        #expect(throws: QwenError.denied) { try QwenProvider.decode(denied, now: Date()) }
        #expect(QwenProvider.failure("AuthSiteFail") == .wrongSite)
        #expect(QwenProvider.failure("refresh token expired") == .signedOut)
        #expect(QwenProvider.failure("i/o timeout") == .timedOut)
        #expect(!QwenProvider.failure("private data").localizedDescription.contains("private data"))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["QWEN_LIVE_SITE"] != nil))
    func configuredAccount() async throws {
        let raw = ProcessInfo.processInfo.environment["QWEN_LIVE_SITE"] ?? ""
        let site = try #require(QwenProvider.Site(rawValue: raw))
        let snapshot = try await QwenProvider(site: site).read()
        let received = snapshot.aliyunBalance != nil
        #expect(received)
    }

    @Test(arguments: QwenProvider.Site.allCases)
    func isolatedOAuthAndBalance(site: QwenProvider.Site) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let cli = root.appending(path: "aliyun")
        let home = root.appending(path: "test home")
        let script = """
        #!/bin/sh
        set -eu
        test "$HOME" = "\(home.path)"
        if [ "$1" = configure ]; then
            test "$*" = "configure --mode OAuth --profile \(site.profile)"
            mkdir -p "$HOME/.aliyun"
            if [ ! -f "$HOME/.aliyun/config.json" ]; then
                printf 'OAuth Site Type (CN: 0 or INTL: 1, default: CN): '
                read -r site
                test "$site" = "\(site.rawValue)"
            fi
            printf 'Default Region Id []: '
            read -r region
            test "$region" = "\(site.region)"
            printf 'Default Language [zh|en] en: '
            read -r language
            test "$language" = zh
            touch "$HOME/.aliyun/config.json"
        else
            test "$*" = "bssopenapi QueryAccountBalance --profile \(site.profile) --region \(site.region)"
            echo '{"Success":true,"Data":{"Currency":"CNY","AvailableAmount":"8","AvailableCashAmount":"10"}}'
        fi
        """
        try script.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        let provider = QwenProvider(site: site, executable: cli.path, home: home)
        await #expect(throws: QwenError.signedOut) { try await provider.read() }
        try await provider.login()
        try await provider.login()
        let result = try await provider.read()
        #expect(result.aliyunBalance?.available == 8)
        #expect(result.aliyunBalance?.cash == 10)
        #expect(result.wallet == nil)
        #expect(result.groups.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: ".aliyun").path))
    }
}
