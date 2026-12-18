import Darwin
import Foundation

enum CLIJSON {
    enum Failure: Error { case failed, timedOut, diagnostic(String) }

    static func run(executable: String, arguments: [String], timeout: TimeInterval = 20) throws -> Data {
        let process = Process()
        let output = Pipe(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        let folder = URL(fileURLWithPath: executable).deletingLastPathComponent().path
        let inherited = environment["PATH"] ?? "/usr/bin:/bin"
        environment["PATH"] = "\(folder):/opt/homebrew/bin:/usr/local/bin:\(inherited)"
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        process.standardInput = FileHandle.nullDevice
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
            }
        }
        if streams[0].first(where: { ![9, 10, 13, 32].contains($0) }) != 0x7b {
            throw Failure.diagnostic(String(decoding: streams[1] + streams[0], as: UTF8.self))
        }
        return streams[0]
    }
}
