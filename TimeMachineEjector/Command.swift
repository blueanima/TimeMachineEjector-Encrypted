//
//  Command.swift
//  TimeMachineEjector
//

import Darwin
import Foundation
import os

struct CommandResult: Sendable {
    let exitStatus: Int32
    let output: Data
    let errorOutput: String

    var isSuccess: Bool { exitStatus == 0 }
}

/// 只读高频命令的进程级短时结果缓存，避免菜单刷新时重复 fork 相同子进程。
/// 缓存键仅含可执行路径与参数（UUID/挂载点/设备名，非密钥），绝不缓存写操作或带 stdin 的命令。
final class CommandCache: @unchecked Sendable {
    struct Key: Hashable, Sendable {
        let executable: String
        let arguments: [String]
    }

    private struct Entry: Sendable {
        let date: Date
        let result: CommandResult
        let ttl: TimeInterval
    }

    private let lock = OSAllocatedUnfairLock<[Key: Entry]>(initialState: [:])
    static let shared = CommandCache()

    private static let enabledLock = OSAllocatedUnfairLock<Bool>(initialState: false)

    /// 全局开关。默认关闭；真实应用启动时打开，单元测试不打开以免污染 mock 注入。
    static var enabled: Bool {
        get { enabledLock.withLock { $0 } }
        set { enabledLock.withLock { $0 = newValue } }
    }

    /// 取缓存；过期（含恰好等于 TTL）即移除并返回 nil。
    func value(forKey key: Key, now: Date = .now) -> CommandResult? {
        lock.withLock { entries in
            guard let entry = entries[key], now.timeIntervalSince(entry.date) < entry.ttl else {
                entries.removeValue(forKey: key)
                return nil
            }
            return entry.result
        }
    }

    func store(_ result: CommandResult, forKey key: Key, ttl: TimeInterval, now: Date = .now) {
        lock.withLock { entries in
            entries[key] = Entry(date: now, result: result, ttl: ttl)
        }
    }

    func invalidate(matching predicate: (Key) -> Bool) {
        lock.withLock { entries in
            for key in entries.keys where predicate(key) {
                entries.removeValue(forKey: key)
            }
        }
    }

    func invalidateAll() {
        lock.withLock { $0.removeAll() }
    }

    /// 只缓存确定的只读命令；写操作与带 stdin 的命令一律不缓存。
    static func isCacheable(executable: String, arguments: [String]) -> Bool {
        switch executable {
        case "/usr/bin/tmutil":
            return arguments == ["destinationinfo", "-X"] || arguments == ["status", "-X"]
        case "/usr/sbin/diskutil":
            if arguments.count >= 2, arguments[0] == "info", arguments[1] == "-plist" {
                return true
            }
            if arguments.count >= 3, arguments[0] == "list", arguments[1] == "-plist" {
                return true
            }
            return false
        default:
            return false
        }
    }

    /// TTL（秒）。`status` 保持 1s 以保证备份进度逐秒准确；其余只读命令 2s；`diskutil list` 5s。
    static func ttl(executable: String, arguments: [String]) -> TimeInterval {
        switch executable {
        case "/usr/bin/tmutil":
            return arguments == ["status", "-X"] ? 1.0 : 2.0
        case "/usr/sbin/diskutil":
            return arguments.first == "list" ? 5.0 : 2.0
        default:
            return 2.0
        }
    }
}

/// 外部命令执行抽象。默认由 `ProcessCommandExecutor` 跑真实命令，单元测试可注入 mock 输出。
protocol CommandExecuting: Sendable {
    func run(executable: String, arguments: [String], stdin: Data?) async -> CommandResult?
}

enum Command {
    private static let executorLock = OSAllocatedUnfairLock<(any CommandExecuting)?>(initialState: nil)
    private static let defaultExecutor: any CommandExecuting = ProcessCommandExecutor()

    static var executor: any CommandExecuting {
        executorLock.withLock { $0 ?? defaultExecutor }
    }

    /// 仅用于单元测试的作用域注入，退出作用域后自动恢复默认执行器。
    static func withExecutor<T>(_ executor: any CommandExecuting, operation: () async throws -> T) async rethrows -> T {
        let previous = executorLock.withLock { current -> (any CommandExecuting)? in
            let old = current
            current = executor
            return old
        }
        defer {
            executorLock.withLock { $0 = previous }
        }
        return try await operation()
    }

    static func tmutil(_ arguments: String...) async -> CommandResult? {
        await run("/usr/bin/tmutil", arguments)
    }

    static func diskutil(_ arguments: String...) async -> CommandResult? {
        await run("/usr/sbin/diskutil", arguments)
    }

    static func diskutil(_ arguments: [String], stdin: Data? = nil) async -> CommandResult? {
        await run("/usr/sbin/diskutil", arguments, stdin: stdin)
    }

    /// Process の終了待ちでメインスレッドを止めないよう、専用のキューで実行して結果だけを返す。
    /// `stdin` を渡した場合は Pipe 経由で生バイトを書き込む（パスフレーズの NUL バイトも保持される）。
    /// 缓存开启且为白名单只读命令时，命中缓存则直接返回，避免重复 fork。
    static func run(_ path: String, _ arguments: [String], stdin: Data? = nil) async -> CommandResult? {
        guard stdin == nil, CommandCache.enabled, CommandCache.isCacheable(executable: path, arguments: arguments) else {
            return await executor.run(executable: path, arguments: arguments, stdin: stdin)
        }
        let key = CommandCache.Key(executable: path, arguments: arguments)
        if let cached = CommandCache.shared.value(forKey: key) {
            return cached
        }
        guard let result = await executor.run(executable: path, arguments: arguments, stdin: nil) else {
            return nil
        }
        CommandCache.shared.store(result, forKey: key, ttl: CommandCache.ttl(executable: path, arguments: arguments))
        return result
    }

    /// 写操作（mount/unmount/startbackup/解锁）成功后调用，清空只读命令缓存，避免读到过期挂载状态。
    static func invalidateCache() {
        CommandCache.shared.invalidateAll()
    }

    /// 针对某卷 UUID 的写操作成功后，失效该卷的 `diskutil info` 缓存与 `tmutil` 状态缓存。
    static func invalidateCache(forUUID uuid: String) {
        CommandCache.shared.invalidate { key in
            key.executable == "/usr/sbin/diskutil" && key.arguments.contains(uuid)
        }
        CommandCache.shared.invalidate { key in
            key.executable == "/usr/bin/tmutil"
        }
    }
}

struct ProcessCommandExecutor: CommandExecuting {
    /// 複数スレッドからパイプの出力を安全に集めるためのバッファ。
    private final class PipeBuffer: @unchecked Sendable {
        private let lock = OSAllocatedUnfairLock(initialState: Data())

        func set(_ newValue: Data) {
            lock.withLock { $0 = newValue }
        }

        func value() -> Data {
            lock.withLock { $0 }
        }
    }

    func run(executable: String, arguments: [String], stdin: Data?) async -> CommandResult? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                let outputPipe = Pipe()
                let errorPipe = Pipe()
                process.standardOutput = outputPipe
                process.standardError = errorPipe
                let inputPipe = stdin == nil ? nil : Pipe()
                if let inputPipe {
                    // 子进程提前退出时避免写端触发 SIGPIPE（退出码 141）直接杀死宿主进程。
                    let writeFD = inputPipe.fileHandleForWriting.fileDescriptor
                    if fcntl(writeFD, F_SETNOSIGPIPE, 1) == -1 {
                        AppLogger.error("Failed to disable SIGPIPE on stdin pipe: \(String(cString: strerror(errno)))")
                    }
                    process.standardInput = inputPipe
                }
                do {
                    try process.run()
                } catch {
                    AppLogger.error("Failed to run \(executable): \(error.localizedDescription)")
                    continuation.resume(returning: nil)
                    return
                }

                let outputBuffer = PipeBuffer()
                let errorBuffer = PipeBuffer()
                let ioQueue = DispatchQueue.global(qos: .utility)
                let ioGroup = DispatchGroup()

                // stdout / stderr の読み取りと stdin への書き込みを並行して行い、
                // 子プロセスの出力でパイプが詰まることや大きな入力で書き込みが止まることを防ぐ。
                ioGroup.enter()
                ioQueue.async {
                    defer { ioGroup.leave() }
                    outputBuffer.set(outputPipe.fileHandleForReading.readDataToEndOfFile())
                }
                ioGroup.enter()
                ioQueue.async {
                    defer { ioGroup.leave() }
                    errorBuffer.set(errorPipe.fileHandleForReading.readDataToEndOfFile())
                }
                if let stdin, let inputPipe {
                    ioGroup.enter()
                    ioQueue.async {
                        defer {
                            try? inputPipe.fileHandleForWriting.close()
                            ioGroup.leave()
                        }
                        do {
                            try inputPipe.fileHandleForWriting.write(contentsOf: stdin)
                        } catch {
                            // 子プロセスが早期終了した場合など。入力バイト列は絶対にログに出さない。
                            AppLogger.error("Failed to write stdin for \(executable): \(error.localizedDescription)")
                        }
                    }
                }

                ioGroup.wait()
                process.waitUntilExit()
                let result = CommandResult(
                    exitStatus: process.terminationStatus,
                    output: outputBuffer.value(),
                    errorOutput: String(decoding: errorBuffer.value(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                )
                continuation.resume(returning: result)
            }
        }
    }
}

/// 単体テストでログを捕捉できるようにした出口。既定では os.Logger へそのまま流す。
enum AppLogger {
    private static let sinkLock = OSAllocatedUnfairLock<(@Sendable (String) -> Void)?>(initialState: nil)
    /// 最近 50 条日志的环形缓冲，用于「复制诊断信息」。
    private static let recentLock = OSAllocatedUnfairLock<[String]>(initialState: [])
    private static let recentLimit = 50

    static func withSink<T>(_ sink: @escaping @Sendable (String) -> Void, operation: () async throws -> T) async rethrows -> T {
        let previous = sinkLock.withLock { current -> (@Sendable (String) -> Void)? in
            let old = current
            current = sink
            return old
        }
        defer {
            sinkLock.withLock { $0 = previous }
        }
        return try await operation()
    }

    private static func emit(_ message: String, level: OSLogType) {
        let sink = sinkLock.withLock { $0 }
        sink?(message)
        recentLock.withLock { recent in
            recent.append(message)
            if recent.count > recentLimit {
                recent.removeFirst(recent.count - recentLimit)
            }
        }
        Logger.app.log(level: level, "\(message, privacy: .public)")
    }

    /// 最近日志（最多 50 条，旧 → 新）。
    static func recentMessages() -> [String] {
        recentLock.withLock { $0 }
    }

    /// 清空内存日志缓冲（供测试隔离）。
    static func clearRecentMessages() {
        recentLock.withLock { $0.removeAll() }
    }

    static func notice(_ message: String) {
        emit(message, level: .default)
    }

    static func error(_ message: String) {
        emit(message, level: .error)
    }
}

extension Logger {
    static let app = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.blueanima.TimeMachineEjectorEncrypted", category: "app")
}
