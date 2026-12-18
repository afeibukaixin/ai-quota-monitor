import Darwin
import Foundation
import StatusLineKit

// 作为原命令的管道前置过滤器。即使监控程序退出或采样失败，原输入也应保持不变。
let arguments = CommandLine.arguments
guard arguments.count >= 3, let terminal = Terminal(rawValue: arguments[1]) else { exit(2) }
let directory = URL(fileURLWithPath: arguments[2], isDirectory: true)
let forward = arguments.contains("--forward")
let now = Date()
umask(0o077)
let input = FileHandle.standardInput.readDataToEndOfFile()
if forward { FileHandle.standardOutput.write(input) }
guard input.count <= 2_097_152,
      FileManager.default.fileExists(atPath: directory.appendingPathComponent("active.json").path) else { exit(0) }
let tag = try? String(contentsOf: directory.appendingPathComponent("account"), encoding: .utf8)
guard let sample = try? StatusSample.parse(input, for: terminal, now: now, accountTag: tag,
                                            agyPID: terminal == .antigravity ? CLIProcess.agyAncestor() : nil,
                                            loginRevision: terminal.loginRevision) else { exit(0) }
// 新开的 Claude 会话在首条回复前没有 rate_limits，不能覆盖其他会话的有效读数。
if terminal == .claude, sample.fiveHour == nil, sample.sevenDay == nil { exit(0) }
try? sample.write(in: directory)
