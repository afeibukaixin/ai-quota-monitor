import Foundation
import StatusLineKit

enum IntegrationError: LocalizedError {
    case conflict, unsupported, missingHelper, unavailable

    var errorDescription: String? {
        switch self {
        case .conflict: "终端配置已在外部更改，为保护现有设置，未覆盖任何配置。"
        case .unsupported: "无法安全修改现有 statusLine，请检查配置是否为标准 JSON 和命令类型。"
        case .missingHelper: "缺少状态栏辅助程序，请重新打包应用。"
        case .unavailable: "未能更新终端配置，请检查本机目录权限。"
        }
    }
}

struct StatusLineIntegration: Sendable {
    enum State { case off, active, conflict }
    private typealias Object = [String: Any]
    let terminal: Terminal
    let config: URL
    let directory: URL
    let bundledHelper: URL

    init(_ terminal: Terminal, config: URL? = nil, directory: URL? = nil, helper: URL? = nil) {
        self.terminal = terminal
        self.config = config ?? terminal.config
        self.directory = directory ?? terminal.directory
        bundledHelper = helper ?? Bundle.main.executableURL!.deletingLastPathComponent()
            .appendingPathComponent("QuotaStatusLine")
    }

    private var backup: URL { directory.appendingPathComponent("active.json") }
    private var helper: URL { directory.appendingPathComponent("QuotaStatusLine") }
    private var files: FileManager { .default }

    private func object(_ data: Data) throws -> Object {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? Object else {
            throw IntegrationError.unsupported
        }
        return obj
    }

    private func readBackup() throws -> Object {
        try object(Data(contentsOf: backup))
    }

    private func matches(_ settings: Object, _ record: Object) -> Bool {
        guard let current = settings["statusLine"] as? NSDictionary,
              let installed = record["installed"] as? NSDictionary else { return false }
        return current.isEqual(installed)
    }

    var state: State {
        guard files.fileExists(atPath: backup.path) else { return .off }
        guard let record = try? readBackup(), let settings = try? object(Data(contentsOf: config)),
              matches(settings, record) else { return .conflict }
        return .active
    }

    private func quote(_ input: String) -> String {
        "'" + input.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func installLine(_ existing: Any?) throws -> Object {
        var line = Object()
        var command = "\(quote(helper.path)) \(terminal.rawValue) \(quote(directory.path))"
        if let existing {
            guard let previous = existing as? Object,
                  (previous["type"] as? String ?? "command") == "command",
                  previous["enabled"] as? Bool != false,
                  let original = previous["command"] as? String, !original.isEmpty,
                  !original.contains(helper.path) else { throw IntegrationError.unsupported }
            line = previous
            // 由原来的 shell 解释原命令，保留多行、重定向、ANSI、工作目录和环境。
            command += " --forward | (\n\(original)\n)"
        } else if terminal == .antigravity {
            line["stack_with_default"] = true
        }
        line["type"] = "command"
        line["command"] = command
        return line
    }

    private func write(_ value: Object, to url: URL) throws {
        let options: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let bytes = try JSONSerialization.data(withJSONObject: value, options: options)
        try (bytes + Data([10])).write(to: url, options: .atomic)
    }

    // 原配置的备份仅含即将改动的字段，避免将 CLI 的其他设置复制到监控目录。
    func setActive(_ enabled: Bool) throws {
        let exists = files.fileExists(atPath: config.path)
        if (try? files.destinationOfSymbolicLink(atPath: config.path)) != nil { throw IntegrationError.unsupported }
        let initial = exists ? try Data(contentsOf: config) : nil
        let document = try StatusLineDocument(initial)
        let settings = document.fields
        let hasBackup = files.fileExists(atPath: backup.path)
        let original = settings["statusLine"]
        if hasBackup {
            let record = try readBackup()
            guard matches(settings, record) else { throw IntegrationError.conflict }
            if enabled { return }
            let restored = try document.restoring(record["original"] as? String)
            let restoredSettings = try object(restored)
            guard try Data(contentsOf: config) == initial else { throw IntegrationError.conflict }
            if restoredSettings.isEmpty && record["created"] as? Bool == true {
                try files.removeItem(at: config)
            } else {
                try restored.write(to: config, options: .atomic)
            }
            try files.removeItem(at: backup)
            for name in ["sample.json", "account", "QuotaStatusLine"] {
                try? files.removeItem(at: directory.appendingPathComponent(name))
            }
            return
        }
        guard enabled else { return }
        let line = try installLine(original)
        guard files.isExecutableFile(atPath: bundledHelper.path) else { throw IntegrationError.missingHelper }
        for folder in [directory, config.deletingLastPathComponent()] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true,
                                      attributes: [.posixPermissions: 0o700])
        }
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try Data(contentsOf: bundledHelper).write(to: helper, options: .atomic)
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        var record: Object = ["created": !exists, "installed": line]
        record["original"] = document.original
        try write(record, to: backup)
        do {
            guard files.fileExists(atPath: config.path) == exists,
                  try !exists || Data(contentsOf: config) == initial else { throw IntegrationError.conflict }
            let output = try document.installing(line)
            guard matches(try object(output), record) else { throw IntegrationError.unsupported }
            try output.write(to: config, options: .atomic)
        } catch {
            try? files.removeItem(at: backup)
            throw error
        }
    }
}
