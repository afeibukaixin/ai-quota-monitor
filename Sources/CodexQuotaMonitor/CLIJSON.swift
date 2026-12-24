import Darwin
import Foundation

enum CLIJSON {
    enum Failure: Error { case failed, timedOut, diagnostic(String) }

    static func run(executable: String, arguments: [String], timeout: TimeInterval = 20) throws -> Data {
        let (output, errors) = try execute(executable: executable, arguments: arguments, timeout: timeout)
        if output.first(where: { ![9, 10, 13, 32].contains($0) }) != 0x7b {
            throw Failure.diagnostic(String(decoding: errors + output, as: UTF8.self))
        }
        return output
    }

    static func execute(executable: String, arguments: [String], timeout: TimeInterval,
                        environment custom: [String: String]? = nil,
                        requireSuccess: Bool = false, prompts: [(String, String)] = []) throws -> (Data, Data) {
        let process = Process()
        let output = Pipe(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        var environment = custom ?? ProcessInfo.processInfo.environment
        let folder = URL(fileURLWithPath: executable).deletingLastPathComponent().path
        let inherited = environment["PATH"] ?? "/usr/bin:/bin"
        environment["PATH"] = "\(folder):/opt/homebrew/bin:/usr/local/bin:\(inherited)"
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        let input = prompts.isEmpty ? nil : Pipe()
        if let input { process.standardInput = input }
        else { process.standardInput = FileHandle.nullDevice }
        var pending = prompts
        defer { try? input?.fileHandleForWriting.close() }
        process.standardOutput = output
        process.standardError = errors
        do { try process.run() } catch { throw Failure.failed }
        defer {
            if process.isRunning { process.terminate() }
        }

        // 同时排空两条管道，诊断文字只在本地分类，不能原样进入界面或日志。
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var pipes = [output, errors].map {
            pollfd(fd: $0.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)
        }
        var streams = [Data(), Data()]
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while pipes.contains(where: { $0.fd >= 0 }) {
            let seconds = deadline - ProcessInfo.processInfo.systemUptime
            guard seconds > 0 else { throw Failure.timedOut }
            let ready = poll(&pipes, 2, Int32(ceil(seconds * 1_000)))
            if ready == 0 { throw Failure.timedOut }
            if ready < 0 && errno == EINTR { continue }
            guard ready > 0 else { throw Failure.failed }
            for i in pipes.indices where pipes[i].revents != 0 {
                let count = Darwin.read(pipes[i].fd, &buffer, buffer.count)
                if count < 0 && errno == EINTR { continue }
                guard count >= 0 else { throw Failure.failed }
                if count == 0 { pipes[i].fd = -1; continue }
                guard streams[i].count + count <= 2_097_152 else { throw Failure.failed }
                streams[i].append(contentsOf: buffer.prefix(count))
                // 每次只回复已出现的提示，避免 CLI 的行缓冲吞掉下一项输入。
                if let input, !pending.isEmpty, count > 0 {
                    let tail = String(decoding: streams[i].suffix(512), as: UTF8.self)
                    if let index = pending.firstIndex(where: { tail.contains($0.0) }) {
                        let (_, answer) = pending.remove(at: index)
                        try input.fileHandleForWriting.write(contentsOf: Data((answer + "\n").utf8))
                    }
                }
            }
        }
        if requireSuccess {
            while process.isRunning {
                guard ProcessInfo.processInfo.systemUptime < deadline else { throw Failure.timedOut }
                Thread.sleep(forTimeInterval: 0.01)
            }
            guard process.terminationStatus == 0 else {
                throw Failure.diagnostic(String(decoding: streams[1] + streams[0], as: UTF8.self))
            }
        }
        return (streams[0], streams[1])
    }
}
