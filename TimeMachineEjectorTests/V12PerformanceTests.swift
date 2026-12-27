//
//  V12PerformanceTests.swift
//  TimeMachineEjectorTests
//
//  v1.2 性能优化：只读命令短时缓存（命中不重复 fork、白名单、TTL 过期、写后失效）。
//

import Foundation
import XCTest
@testable import TimeMachineEjector

final class V12PerformanceTests: XCTestCase {
    private static let uuid = "321747EB-A237-41A1-9454-741905ECC5D6"

    override func setUp() {
        super.setUp()
        CommandCache.enabled = false
        CommandCache.shared.invalidateAll()
    }

    override func tearDown() {
        CommandCache.enabled = false
        CommandCache.shared.invalidateAll()
        super.tearDown()
    }

    // MARK: - 缓存白名单

    func testCacheWhitelistOnlyReadOnlyCommands() {
        XCTAssertTrue(CommandCache.isCacheable(executable: "/usr/bin/tmutil", arguments: ["destinationinfo", "-X"]))
        XCTAssertTrue(CommandCache.isCacheable(executable: "/usr/bin/tmutil", arguments: ["status", "-X"]))
        XCTAssertTrue(CommandCache.isCacheable(executable: "/usr/sbin/diskutil", arguments: ["info", "-plist", Self.uuid]))
        XCTAssertTrue(CommandCache.isCacheable(executable: "/usr/sbin/diskutil", arguments: ["info", "-plist", "/Volumes/DATA"]))
        XCTAssertTrue(CommandCache.isCacheable(executable: "/usr/sbin/diskutil", arguments: ["list", "-plist", "disk5"]))

        // 写操作、带 stdin 的解锁、security、startbackup 均不可缓存
        XCTAssertFalse(CommandCache.isCacheable(executable: "/usr/sbin/diskutil", arguments: ["mount", Self.uuid]))
        XCTAssertFalse(CommandCache.isCacheable(executable: "/usr/sbin/diskutil", arguments: ["unmountDisk", "disk5"]))
        XCTAssertFalse(CommandCache.isCacheable(executable: "/usr/sbin/diskutil", arguments: ["apfs", "unlockVolume", Self.uuid, "-stdinpassphrase"]))
        XCTAssertFalse(CommandCache.isCacheable(executable: "/usr/bin/tmutil", arguments: ["startbackup"]))
        XCTAssertFalse(CommandCache.isCacheable(executable: "/usr/bin/security", arguments: ["find-generic-password", "-s", Self.uuid, "-w"]))
    }

    func testCacheTTLMapping() {
        XCTAssertEqual(CommandCache.ttl(executable: "/usr/bin/tmutil", arguments: ["status", "-X"]), 1.0)
        XCTAssertEqual(CommandCache.ttl(executable: "/usr/bin/tmutil", arguments: ["destinationinfo", "-X"]), 2.0)
        XCTAssertEqual(CommandCache.ttl(executable: "/usr/sbin/diskutil", arguments: ["info", "-plist", Self.uuid]), 2.0)
        XCTAssertEqual(CommandCache.ttl(executable: "/usr/sbin/diskutil", arguments: ["list", "-plist", "disk5"]), 5.0)
    }

    // MARK: - 命中不重复 fork

    func testCacheHitAvoidsSecondFork() async {
        CommandCache.enabled = true
        defer {
            CommandCache.enabled = false
            CommandCache.shared.invalidateAll()
        }
        let mock = CommandMock()
        mock.add(.init(match: { $0 == "/usr/bin/tmutil" && $1 == ["status", "-X"] }) { _ in
            CommandResult(exitStatus: 0, output: Data(), errorOutput: "")
        })

        await Command.withExecutor(mock) {
            _ = await Command.tmutil("status", "-X")
            _ = await Command.tmutil("status", "-X")
        }

        // 第二次命中缓存，不再调用底层执行器。
        XCTAssertEqual(mock.invocations.count, 1)
    }

    func testWriteCommandsAreNotCached() async {
        CommandCache.enabled = true
        defer {
            CommandCache.enabled = false
            CommandCache.shared.invalidateAll()
        }
        let mock = CommandMock()
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["mount", Self.uuid] }) { _ in
            CommandResult(exitStatus: 0, output: Data(), errorOutput: "")
        })

        await Command.withExecutor(mock) {
            _ = await Command.diskutil("mount", Self.uuid)
            _ = await Command.diskutil("mount", Self.uuid)
        }

        XCTAssertEqual(mock.invocations.count, 2)
    }

    func testStdinCommandsAreNotCached() async {
        CommandCache.enabled = true
        defer {
            CommandCache.enabled = false
            CommandCache.shared.invalidateAll()
        }
        let mock = CommandMock()
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", Self.uuid, "-stdinpassphrase"] }) { _ in
            CommandResult(exitStatus: 0, output: Data(), errorOutput: "")
        })

        await Command.withExecutor(mock) {
            _ = await Command.diskutil(["apfs", "unlockVolume", Self.uuid, "-stdinpassphrase"], stdin: Data("x".utf8))
            _ = await Command.diskutil(["apfs", "unlockVolume", Self.uuid, "-stdinpassphrase"], stdin: Data("x".utf8))
        }

        XCTAssertEqual(mock.invocations.count, 2)
    }

    // MARK: - 菜单轮询降频

    func testMenuPollingIntervalThrottlesWhenIdle() {
        XCTAssertEqual(MenuPollingInterval.interval(isBackupInProgress: true), .seconds(1))
        XCTAssertEqual(MenuPollingInterval.interval(isBackupInProgress: false), .seconds(3))
    }

    // MARK: - TTL 过期与写后失效

    func testCacheEntryExpiresAfterTTL() {
        let key = CommandCache.Key(executable: "/usr/sbin/diskutil", arguments: ["info", "-plist", Self.uuid])
        let result = CommandResult(exitStatus: 0, output: Data(), errorOutput: "")
        CommandCache.shared.store(result, forKey: key, ttl: 0.5, now: .now)

        XCTAssertEqual(CommandCache.shared.value(forKey: key, now: .now)?.exitStatus, 0)
        XCTAssertNil(CommandCache.shared.value(forKey: key, now: .now.addingTimeInterval(0.5)))
    }

    func testInvalidateAfterWriteRemovesTargetCache() {
        let key = CommandCache.Key(executable: "/usr/sbin/diskutil", arguments: ["info", "-plist", Self.uuid])
        CommandCache.shared.store(CommandResult(exitStatus: 0, output: Data(), errorOutput: ""), forKey: key, ttl: 60)

        XCTAssertNotNil(CommandCache.shared.value(forKey: key))
        Command.invalidateCache(forUUID: Self.uuid)
        XCTAssertNil(CommandCache.shared.value(forKey: key))
    }

    func testInvalidateAllRemovesEverything() {
        let key = CommandCache.Key(executable: "/usr/bin/tmutil", arguments: ["status", "-X"])
        CommandCache.shared.store(CommandResult(exitStatus: 0, output: Data(), errorOutput: ""), forKey: key, ttl: 60)

        XCTAssertNotNil(CommandCache.shared.value(forKey: key))
        Command.invalidateCache()
        XCTAssertNil(CommandCache.shared.value(forKey: key))
    }
}
