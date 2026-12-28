//
//  EncryptedVolumeMountTests.swift
//  TimeMachineEjectorTests
//
//  Mock `diskutil` / 钥匙串访问 で暗号化 APFS ボリュームの解錠マウントを検証する。
//  実機のディスクや钥匙串には一切触れない。
//

import Foundation
import os
import Security
import XCTest
@testable import TimeMachineEjector

final class EncryptedVolumeMountTests: XCTestCase {
    private static let uuid = "321747EB-A237-41A1-9454-741905ECC5D6"
    private static let volumeName = "DATA"
    private static let lockedError = "This is an encrypted and locked APFS Volume; use \"diskutil apfs unlockVolume\""

    // MARK: - 未暗号化ボリューム

    func testUnencryptedVolumeUsesPlainMountOnly() async {
        let uuid = Self.uuid
        let mock = CommandMock()
        let keychain = KeychainAccessMock()
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["mount", uuid] }) { _ in
            Self.result(0, output: "Mounted disk5s2")
        })

        let succeeded = await Command.withExecutor(mock) {
            await Disk.mount(uuid, keychainAccess: keychain)
        }

        XCTAssertTrue(succeeded)
        XCTAssertEqual(mock.invocations, [Invocation(executable: "/usr/sbin/diskutil", arguments: ["mount", uuid], stdin: nil)])
        XCTAssertTrue(keychain.lookups.isEmpty)
    }

    // MARK: - 暗号化 Locked + 生バイト（NUL を含む 12 バイト）

    func testEncryptedLockedRawPassphraseUnlocksViaStdin() async {
        let uuid = Self.uuid
        // 合成テスト値（実機のパスフレーズではない）。NUL バイトを含む 12 バイト。
        let expectedStdin = Data([0x01, 0x00, 0x02, 0x00, 0x33, 0x00, 0x44, 0x00, 0x55, 0x00, 0x66, 0x00])
        let mock = CommandMock()
        let keychain = KeychainAccessMock()
        let recorder = LogRecorder()
        keychain.setPrimary(expectedStdin, for: uuid)

        addMountFailure(to: mock, uuid: uuid)
        addLockedInfo(to: mock, uuid: uuid, oneShot: true)
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", uuid, "-stdinpassphrase"] }) { stdin in
            XCTAssertEqual(stdin, expectedStdin)
            return Self.result(0, output: "Unlocked and mounted APFS Volume")
        })
        addMountedInfo(to: mock, uuid: uuid, oneShot: true)

        let succeeded = await Command.withExecutor(mock) {
            await AppLogger.withSink({ recorder.record($0) }) {
                await Disk.mount(uuid, keychainAccess: keychain)
            }
        }

        XCTAssertTrue(succeeded)
        XCTAssertEqual(mock.invocations.map(\.arguments), [
            ["mount", uuid],
            ["info", "-plist", uuid],
            ["apfs", "unlockVolume", uuid, "-stdinpassphrase"],
            ["info", "-plist", uuid],
        ])
        // NUL を含む生バイトがそのまま stdin に渡り、切り詰められていないこと。
        XCTAssertEqual(mock.invocations[2].stdin, expectedStdin)
        XCTAssertEqual(mock.invocations[2].stdin?.count, 12)
        XCTAssertFalse(mock.invocations.contains { $0.executable == "/usr/bin/security" })
        let logs = recorder.messages.joined(separator: "\n")
        XCTAssertFalse(logs.contains("010002003300440055006600"), "口令字节不得出现在日志中")
        XCTAssertTrue(logs.contains("Unlocked and mounted encrypted volume"))
    }

    // MARK: - 可打印且形似 hex 的口令不得被 hex 解码

    func testPrintableHexLikePassphrasesAreSentVerbatim() async throws {
        for literal in ["12345678", "deadbeef", "cafeBABE", "not-a-hex-passphrase!"] {
            let uuid = Self.uuid
            let expectedStdin = Data(literal.utf8)
            let mock = CommandMock()
            let keychain = KeychainAccessMock()
            keychain.setPrimary(expectedStdin, for: uuid)

            addMountFailure(to: mock, uuid: uuid)
            addLockedInfo(to: mock, uuid: uuid, oneShot: true)
            mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", uuid, "-stdinpassphrase"] }) { _ in
                Self.result(0, output: "Unlocked and mounted APFS Volume")
            })
            addMountedInfo(to: mock, uuid: uuid, oneShot: true)

            let succeeded = await Command.withExecutor(mock) {
                await Disk.mount(uuid, keychainAccess: keychain)
            }

            XCTAssertTrue(succeeded, "Failed for literal \(literal)")
            let stdin = try XCTUnwrap(mock.invocations.first { $0.arguments.contains("unlockVolume") }?.stdin)
            XCTAssertEqual(stdin, expectedStdin, "Literal \(literal) must not be hex-decoded")
        }
    }

    // MARK: - 钥匙串エントリ無し

    func testMissingKeychainEntryFailsAndLogsNoSecrets() async {
        let uuid = Self.uuid
        let mock = CommandMock()
        let keychain = KeychainAccessMock()
        let recorder = LogRecorder()

        addMountFailure(to: mock, uuid: uuid)
        addLockedInfo(to: mock, uuid: uuid)

        let succeeded = await Command.withExecutor(mock) {
            await AppLogger.withSink({ recorder.record($0) }) {
                await Disk.mount(uuid, keychainAccess: keychain)
            }
        }

        XCTAssertFalse(succeeded)
        XCTAssertFalse(mock.invocations.contains { $0.arguments.contains("unlockVolume") })
        XCTAssertFalse(mock.invocations.contains { $0.executable == "/usr/bin/security" })
        let logs = recorder.messages.joined(separator: "\n")
        XCTAssertTrue(logs.contains("No keychain passphrase for encrypted volume \(uuid)"))
    }

    // MARK: - 解錠失敗

    func testUnlockFailureReturnsFalseAndLogsStatusOnly() async {
        let uuid = Self.uuid
        let passphrase = Data("synthetic-unlock-failure-pass".utf8)
        let mock = CommandMock()
        let keychain = KeychainAccessMock()
        let recorder = LogRecorder()
        keychain.setPrimary(passphrase, for: uuid)

        addMountFailure(to: mock, uuid: uuid)
        addLockedInfo(to: mock, uuid: uuid, oneShot: true)
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", uuid, "-stdinpassphrase"] }) { _ in
            Self.result(1, errorOutput: "Passphrase incorrect or user does not exist")
        })

        let succeeded = await Command.withExecutor(mock) {
            await AppLogger.withSink({ recorder.record($0) }) {
                await Disk.mount(uuid, keychainAccess: keychain)
            }
        }

        XCTAssertFalse(succeeded)
        let logs = recorder.messages.joined(separator: "\n")
        XCTAssertTrue(logs.contains("(1)"))
        XCTAssertTrue(logs.contains("Passphrase incorrect or user does not exist"))
        XCTAssertFalse(logs.contains("synthetic-unlock-failure-pass"))
    }

    // MARK: - 実プロセスの stdin パイプ

    func testProcessCommandExecutorWritesBinaryStdinWithoutTruncation() async {
        let expected = Data([0x01, 0x00, 0x02, 0x00, 0x33, 0x00, 0x44, 0x00, 0x55, 0x00, 0x66, 0x00])
        let result = await ProcessCommandExecutor().run(executable: "/bin/cat", arguments: [], stdin: expected)
        XCTAssertEqual(result?.exitStatus, 0)
        XCTAssertEqual(result?.output, expected)
    }

    func testProcessCommandExecutorDoesNotDieFromSigpipeWhenChildExitsEarly() async {
        // 子进程不读 stdin 即退出，同时写入超过管道缓冲的数据。
        // 若未设置 F_SETNOSIGPIPE，宿主测试进程会被 SIGPIPE（141）直接杀死。
        let largeStdin = Data(repeating: 0x41, count: 1024 * 1024)
        let result = await ProcessCommandExecutor().run(
            executable: "/bin/sh",
            arguments: ["-c", "exit 0"],
            stdin: largeStdin
        )
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.exitStatus, 0)
        let followUp = await ProcessCommandExecutor().run(executable: "/bin/cat", arguments: [], stdin: Data("ok".utf8))
        XCTAssertEqual(followUp?.exitStatus, 0)
        XCTAssertEqual(followUp?.output, Data("ok".utf8))
    }

    // MARK: - Security.framework 查询构造

    func testSystemKeychainAccessQueriesUseRawDataAndUUID() {
        let primary = SystemKeychainAccess.lookupQuery(for: Self.uuid)
        XCTAssertEqual(primary[kSecClass as String] as? String, kSecClassGenericPassword as String)
        XCTAssertEqual(primary[kSecAttrService as String] as? String, Self.uuid)
        XCTAssertEqual(primary[kSecAttrAccount as String] as? String, Self.uuid)
        XCTAssertEqual(primary[kSecReturnData as String] as? Bool, true)
        // 主查询必须取回属性，才能按 description 分流值格式
        XCTAssertEqual(primary[kSecReturnAttributes as String] as? Bool, true)
        XCTAssertEqual(primary[kSecMatchLimit as String] as? String, kSecMatchLimitOne as String)

        // fallback 按旧标记过滤：命中的都是 v1.1 / v1.2.0 的 hex 文本条目
        let fallback = SystemKeychainAccess.fallbackQuery(for: Self.volumeName)
        XCTAssertEqual(fallback[kSecAttrLabel as String] as? String, Self.volumeName)
        XCTAssertEqual(fallback[kSecAttrDescription as String] as? String, SystemKeychainAccess.legacyItemDescription)
        XCTAssertEqual(fallback[kSecReturnData as String] as? Bool, true)
        // 必须与主查询一样取回属性：否则命中返回纯 Data，无法按 description 分流解码旧条目的 hex
        XCTAssertEqual(fallback[kSecReturnAttributes as String] as? Bool, true)

        let update = SystemKeychainAccess.updateQuery(for: Self.uuid)
        XCTAssertNil(update[kSecAttrLabel as String])
        XCTAssertNil(update[kSecValueData as String])

        // 更新属性同时写原始字节与 v2 标记（旧条目补录时顺带升级格式）
        let updates = SystemKeychainAccess.updateAttributes(passphrase: Data("12345678".utf8))
        XCTAssertEqual(updates[kSecValueData as String] as? Data, Data("12345678".utf8))
        XCTAssertEqual(updates[kSecAttrDescription as String] as? String, SystemKeychainAccess.itemDescription)

        let attributes = SystemKeychainAccess.addAttributes(
            volumeUUID: Self.uuid,
            volumeName: Self.volumeName,
            passphrase: Data("12345678".utf8)
        )
        XCTAssertEqual(attributes[kSecValueData as String] as? Data, Data("12345678".utf8))
        XCTAssertEqual(attributes[kSecAttrLabel as String] as? String, Self.volumeName)
        XCTAssertEqual(attributes[kSecAttrDescription as String] as? String, SystemKeychainAccess.itemDescription)
        XCTAssertEqual(SystemKeychainAccess.itemDescription, "Encrypted Volume Password v2")
        XCTAssertEqual(SystemKeychainAccess.legacyItemDescription, "Encrypted Volume Password")
        XCTAssertEqual(attributes[kSecAttrAccessible as String] as? String, kSecAttrAccessibleWhenUnlocked as String)
    }

    // MARK: - 条目值格式分流（description 是唯一判据）

    func testHexDecodeUtility() {
        XCTAssertEqual(SystemKeychainAccess.hexDecode("010002003300440055006600"), Data([0x01, 0x00, 0x02, 0x00, 0x33, 0x00, 0x44, 0x00, 0x55, 0x00, 0x66, 0x00]))
        // 大小写混用同样可解码（hexEncode 恒为小写，此处只验证解码器宽容度）
        XCTAssertEqual(SystemKeychainAccess.hexDecode("aB"), Data([0xAB]))
        XCTAssertNil(SystemKeychainAccess.hexDecode(""), "空串不解码")
        XCTAssertNil(SystemKeychainAccess.hexDecode("abc"), "奇数长度不解码")
        XCTAssertNil(SystemKeychainAccess.hexDecode("zz"), "非 hex 字符不解码")
        XCTAssertNil(SystemKeychainAccess.hexDecode("deadbeef "), "尾随空白不解码（分流侧才做修剪）")
    }

    func testPassphraseBranchingByDescription() {
        let raw = Data("deadbeef".utf8)
        // v2 标记：原始字节直用，hex 形似口令绝不解码
        XCTAssertEqual(SystemKeychainAccess.passphrase(fromStoredValue: raw, description: SystemKeychainAccess.itemDescription), raw)
        // 无 description（Finder/系统条目）：原始字节直用
        XCTAssertEqual(SystemKeychainAccess.passphrase(fromStoredValue: raw, description: nil), raw)
        // 无关 description：原始字节直用
        XCTAssertEqual(SystemKeychainAccess.passphrase(fromStoredValue: raw, description: "Something Else"), raw)
        // 旧标记：值是 hex 文本，解码为原始字节
        let hexText = Data("010002003300440055006600".utf8)
        let expected = Data([0x01, 0x00, 0x02, 0x00, 0x33, 0x00, 0x44, 0x00, 0x55, 0x00, 0x66, 0x00])
        XCTAssertEqual(SystemKeychainAccess.passphrase(fromStoredValue: hexText, description: SystemKeychainAccess.legacyItemDescription), expected)
        // 旧标记 + 尾随换行（CLI 输出形态）：修剪后解码
        XCTAssertEqual(SystemKeychainAccess.passphrase(fromStoredValue: Data("0100ab\n".utf8), description: SystemKeychainAccess.legacyItemDescription), Data([0x01, 0x00, 0xAB]))
        // 旧标记但值不是合法 hex：按原文原始字节返回（v1.1.0 兜底语义）
        let notHex = Data("not-a-hex-passphrase!".utf8)
        XCTAssertEqual(SystemKeychainAccess.passphrase(fromStoredValue: notHex, description: SystemKeychainAccess.legacyItemDescription), notHex)
        // SecItemCopyMatching 返回的属性字典整体归一化
        let item: NSDictionary = [
            kSecAttrDescription as String: SystemKeychainAccess.legacyItemDescription,
            kSecValueData as String: hexText
        ]
        XCTAssertEqual(SystemKeychainAccess.passphrase(fromItem: item), expected)
        // 纯 Data 返回（未带属性）按原始字节处理
        XCTAssertEqual(SystemKeychainAccess.passphrase(fromItem: raw as NSData), raw)
    }

    // MARK: - 补强：非加密卷、挂载点校验、钥匙串 fallback、加密状态与中文文案

    func testPlainMountFailureDoesNotConsultKeychain() async {
        let uuid = Self.uuid
        let mock = CommandMock()
        let keychain = KeychainAccessMock()
        addMountFailure(to: mock, uuid: uuid)
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["info", "-plist", uuid] }) { _ in
            Self.result(0, output: Self.infoPlist(locked: false, mountPoint: "", uuid: uuid))
        })

        let succeeded = await Command.withExecutor(mock) {
            await Disk.mount(uuid, keychainAccess: keychain)
        }

        XCTAssertFalse(succeeded)
        XCTAssertEqual(mock.invocations.map(\.arguments), [
            ["mount", uuid],
            ["info", "-plist", uuid],
        ])
        XCTAssertTrue(keychain.lookups.isEmpty)
        XCTAssertFalse(mock.invocations.contains { $0.executable == "/usr/bin/security" })
    }

    func testUnlockSucceedsButEmptyMountPointReturnsFalse() async {
        let uuid = Self.uuid
        let passphrase = Data("synthetic-passphrase".utf8)
        let mock = CommandMock()
        let keychain = KeychainAccessMock()
        let recorder = LogRecorder()
        keychain.setPrimary(passphrase, for: uuid)

        addMountFailure(to: mock, uuid: uuid)
        addLockedInfo(to: mock, uuid: uuid, oneShot: true)
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", uuid, "-stdinpassphrase"] }) { _ in
            Self.result(0, output: "Unlocked APFS Volume")
        })
        addLockedInfo(to: mock, uuid: uuid, oneShot: true)

        let succeeded = await Command.withExecutor(mock) {
            await AppLogger.withSink({ recorder.record($0) }) {
                await Disk.mount(uuid, keychainAccess: keychain)
            }
        }

        XCTAssertFalse(succeeded)
        let logs = recorder.messages.joined(separator: "\n")
        XCTAssertTrue(logs.contains("has no mount point"))
        XCTAssertFalse(logs.contains("synthetic-passphrase"))
    }

    func testKeychainLabelDescriptionFallback() async {
        let uuid = Self.uuid
        let bytes = Data([0x11, 0x00, 0x22, 0x00, 0x33, 0x00])
        let mock = CommandMock()
        let keychain = KeychainAccessMock()
        keychain.setFallback(bytes, for: Self.volumeName)

        addMountFailure(to: mock, uuid: uuid)
        addLockedInfo(to: mock, uuid: uuid, oneShot: true)
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", uuid, "-stdinpassphrase"] }) { stdin in
            XCTAssertEqual(stdin, bytes)
            return Self.result(0, output: "Unlocked and mounted APFS Volume")
        })
        addMountedInfo(to: mock, uuid: uuid, oneShot: true)

        let succeeded = await Command.withExecutor(mock) {
            await Disk.mount(uuid, keychainAccess: keychain)
        }

        XCTAssertTrue(succeeded)
        XCTAssertEqual(keychain.lookups, [KeychainAccessMock.LookupCall(volumeUUID: uuid, volumeName: Self.volumeName)])
        XCTAssertEqual(mock.invocations[2].stdin, bytes)
        XCTAssertFalse(mock.invocations.contains { $0.executable == "/usr/bin/security" })
    }

    func testIsEncryptedLockedWithFileVaultOnlyPlist() {
        let uuid = Self.uuid
        let fileVaultOnly = Self.plist("""
            <key>ParentWholeDisk</key><string>disk5</string>
            <key>VolumeUUID</key><string>\(uuid)</string>
            <key>VolumeName</key><string>\(Self.volumeName)</string>
            <key>MountPoint</key><string></string>
            <key>FileVault</key><true/>
            <key>Locked</key><true/>
            """)
        let info = Disk.parseInfo(fileVaultOnly)
        XCTAssertNil(info?.encryption)
        XCTAssertEqual(info?.fileVault, true)
        XCTAssertEqual(info?.locked, true)
        XCTAssertTrue(info?.isEncryptedLocked == true)
        XCTAssertFalse(info?.isMounted == true)

        let encryptionOnly = Self.plist("""
            <key>ParentWholeDisk</key><string>disk5</string>
            <key>VolumeUUID</key><string>\(uuid)</string>
            <key>MountPoint</key><string></string>
            <key>Encryption</key><true/>
            <key>Locked</key><true/>
            """)
        XCTAssertTrue(Disk.parseInfo(encryptionOnly)?.isEncryptedLocked == true)

        let unencryptedLocked = Self.plist("""
            <key>ParentWholeDisk</key><string>disk5</string>
            <key>VolumeUUID</key><string>\(uuid)</string>
            <key>MountPoint</key><string></string>
            <key>FileVault</key><false/>
            <key>Encryption</key><false/>
            <key>Locked</key><true/>
            """)
        XCTAssertFalse(Disk.parseInfo(unencryptedLocked)?.isEncryptedLocked == true)
    }

    func testChineseStatusTitlesAndProgress() {
        let destination = TimeMachine.Destination(id: "11111111-2222-3333-4444-555555555555", name: "DATA", mountPoint: "/Volumes/DATA", lastDestination: 1)
        let idle = TimeMachine.Status(isRunning: false, percent: -1)
        let running = TimeMachine.Status(isRunning: true, percent: 0.49)
        let mounted = Disk.Info(parentWholeDisk: "disk5", volumeUUID: Self.uuid, mountPoint: "/Volumes/DATA", physicalStores: nil)
        let unmounted = Disk.Info(parentWholeDisk: "disk5", volumeUUID: Self.uuid, mountPoint: "", physicalStores: nil)

        let backingUp = BackupDiskStatus(destination: destination, status: running, volume: mounted, didFailToEject: false)
        XCTAssertEqual(backingUp.title(destinationName: "DATA", language: .zhHans), "DATA：正在备份… 49%")
        XCTAssertEqual(backingUp.progress, 49)

        let starting = BackupDiskStatus(destination: destination, status: idle, volume: unmounted, didFailToEject: false, isStartingBackup: true)
        XCTAssertEqual(starting.title(destinationName: "DATA", language: .zhHans), "DATA：正在启动备份…")

        let ejected = BackupDiskStatus(destination: destination, status: idle, volume: unmounted, didFailToEject: false)
        XCTAssertEqual(ejected.title(destinationName: "DATA", language: .zhHans), "DATA：已卸载（可安全拔出）")

        let connected = BackupDiskStatus(destination: destination, status: idle, volume: mounted, didFailToEject: false)
        XCTAssertEqual(connected.title(destinationName: "DATA", language: .zhHans), "DATA：已挂载")

        let failed = BackupDiskStatus(destination: destination, status: idle, volume: mounted, didFailToEject: true)
        XCTAssertEqual(failed.title(destinationName: "DATA", language: .zhHans), "DATA：卸载失败")

        XCTAssertEqual(BackupDiskStatus.noDestination.title(destinationName: nil, language: .zhHans), "无备份磁盘")
        let utc = TimeZone(identifier: "UTC")!
        XCTAssertEqual(
            BackupDiskStatus.latestBackupTitle(Date(timeIntervalSince1970: 1_000_000), language: .zhHans, timeZone: utc),
            "最近备份：1970年1月12日 13:46"
        )
    }

    func testChineseEncryptedStatusTitle() {
        let locked = Disk.Info(
            parentWholeDisk: "disk5",
            volumeUUID: Self.uuid,
            mountPoint: "",
            physicalStores: nil,
            volumeName: Self.volumeName,
            fileVault: true,
            encryption: true,
            locked: true
        )
        let unlocked = Disk.Info(
            parentWholeDisk: "disk5",
            volumeUUID: Self.uuid,
            mountPoint: "/Volumes/DATA",
            physicalStores: nil,
            volumeName: Self.volumeName,
            fileVault: true,
            encryption: true,
            locked: false
        )
        let plain = Disk.Info(parentWholeDisk: "disk5", volumeUUID: Self.uuid, mountPoint: "/Volumes/DATA", physicalStores: nil)

        XCTAssertEqual(BackupDiskStatus.encryptionStatusTitle(for: locked, language: .zhHans), "DATA：已加密 · 已锁定")
        XCTAssertEqual(BackupDiskStatus.encryptionStatusTitle(for: unlocked, language: .zhHans), "DATA：已加密 · 已解锁")
        XCTAssertEqual(BackupDiskStatus.encryptionStatusTitle(for: locked, language: .english), "DATA: Encrypted · Locked")
        XCTAssertEqual(BackupDiskStatus.encryptionStatusTitle(for: unlocked, language: .english), "DATA: Encrypted · Unlocked")
        XCTAssertNil(BackupDiskStatus.encryptionStatusTitle(for: plain, language: .zhHans))
        XCTAssertNil(BackupDiskStatus.encryptionStatusTitle(for: plain, language: .english))
        XCTAssertNil(BackupDiskStatus.encryptionStatusTitle(for: nil, language: .zhHans))
        XCTAssertNil(BackupDiskStatus.encryptionStatusTitle(for: nil, language: .english))
    }

    // MARK: - bundle id 迁移

    func testVolumeUUIDsMigratesFromLegacyDomainOnce() async {
        let suiteName = "com.blueanima.TMEVolumeUUIDMigrationTests.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            XCTFail("无法创建隔离 UserDefaults")
            return
        }
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let destinationID = "F057B560-E118-4195-9ABE-1C6C42BFE213"
        let volumeUUID = "321747EB-A237-41A1-9454-741905ECC5D6"
        let legacy = [destinationID: volumeUUID]
        let recorder = LogRecorder()

        let migrated = await AppLogger.withSink({ recorder.record($0) }) {
            Settings.volumeUUIDs(from: suite, legacyVolumeUUIDs: { legacy })
        }
        XCTAssertEqual(migrated, legacy)
        XCTAssertEqual(Settings.volumeUUIDs(from: suite), legacy)
        // 新域已有值时不再走迁移
        XCTAssertEqual(Settings.volumeUUIDs(from: suite, legacyVolumeUUIDs: { ["other": "other"] }), legacy)
        // 清空新域后，一次性迁移标记阻止再次回填
        suite.removeObject(forKey: "volumeUUIDs")
        XCTAssertEqual(Settings.volumeUUIDs(from: suite, legacyVolumeUUIDs: { legacy }), [:])

        let logs = recorder.messages.joined(separator: "\n")
        XCTAssertTrue(logs.contains("Migrated 1 volume UUID mapping(s)"))
        XCTAssertFalse(logs.contains(volumeUUID))
        XCTAssertFalse(logs.contains(destinationID))
    }

    func testVolumeUUIDsReadsLegacyPersistentDomain() {
        let suiteName = "com.blueanima.TMEPersistentDomainTests.\(UUID().uuidString)"
        let legacyDomain = "test.blueanima.legacy.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            XCTFail("无法创建隔离 UserDefaults")
            return
        }
        defer {
            suite.removePersistentDomain(forName: legacyDomain)
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
        }

        let legacy = ["F057B560-E118-4195-9ABE-1C6C42BFE213": "321747EB-A237-41A1-9454-741905ECC5D6"]
        suite.setPersistentDomain(["volumeUUIDs": legacy], forName: legacyDomain)

        let migrated = Settings.volumeUUIDs(from: suite, legacyDomain: legacyDomain)
        XCTAssertEqual(migrated, legacy)
        XCTAssertEqual(Settings.volumeUUIDs(from: suite), legacy)
    }

    // MARK: - v1.2.0 条目值格式兼容（description 分流）

    /// v1.2.0（3704dfa）补录条目：description 为旧标记，值是 hexEncode(口令) 的 hex 文本。
    /// 读取时必须解码为原始字节再交给 diskutil，否则解锁必失败。
    func testV120LegacyHexEntryIsDecodedBeforeUnlock() async throws {
        let uuid = Self.uuid
        // 合成测试值：含 NUL 的 12 字节口令，hex 文本形态即 v1.2.0 写入的字节
        let expectedStdin = Data([0x01, 0x00, 0x02, 0x00, 0x33, 0x00, 0x44, 0x00, 0x55, 0x00, 0x66, 0x00])
        let hexText = EncryptedVolumeKeychain.hexEncode(expectedStdin)
        let mock = CommandMock()
        let keychain = KeychainAccessMock()
        let recorder = LogRecorder()
        keychain.setPrimaryItem(
            KeychainAccessMock.StoredItem(
                description: SystemKeychainAccess.legacyItemDescription,
                value: Data(hexText.utf8)
            ),
            for: uuid
        )

        addMountFailure(to: mock, uuid: uuid)
        addLockedInfo(to: mock, uuid: uuid, oneShot: true)
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", uuid, "-stdinpassphrase"] }) { stdin in
            XCTAssertEqual(stdin, expectedStdin, "hex 文本必须解码为原始口令字节")
            return Self.result(0, output: "Unlocked and mounted APFS Volume")
        })
        addMountedInfo(to: mock, uuid: uuid, oneShot: true)

        let succeeded = await Command.withExecutor(mock) {
            await AppLogger.withSink({ recorder.record($0) }) {
                await Disk.mount(uuid, keychainAccess: keychain)
            }
        }

        XCTAssertTrue(succeeded)
        let stdin = try XCTUnwrap(mock.invocations.first { $0.arguments.contains("unlockVolume") }?.stdin)
        XCTAssertEqual(stdin, expectedStdin)
        XCTAssertEqual(stdin.count, 12)
        let logs = recorder.messages.joined(separator: "\n")
        XCTAssertFalse(logs.contains(hexText), "hex 文本不得出现在日志中")
        XCTAssertFalse(logs.contains("010002003300440055006600"), "口令字节不得出现在日志中")
    }

    /// v2 标记条目：值即原始字节；hex 形似口令原样透传，绝不解码。
    func testV2EntryHexLikePassphraseIsUsedVerbatim() async throws {
        for literal in ["12345678", "deadbeef", "cafeBABE"] {
            let uuid = Self.uuid
            let expectedStdin = Data(literal.utf8)
            let mock = CommandMock()
            let keychain = KeychainAccessMock()
            keychain.setPrimaryItem(
                KeychainAccessMock.StoredItem(
                    description: SystemKeychainAccess.itemDescription,
                    value: expectedStdin
                ),
                for: uuid
            )

            addMountFailure(to: mock, uuid: uuid)
            addLockedInfo(to: mock, uuid: uuid, oneShot: true)
            mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", uuid, "-stdinpassphrase"] }) { stdin in
                XCTAssertEqual(stdin, expectedStdin, "Literal \(literal) must not be hex-decoded")
                return Self.result(0, output: "Unlocked and mounted APFS Volume")
            })
            addMountedInfo(to: mock, uuid: uuid, oneShot: true)

            let succeeded = await Command.withExecutor(mock) {
                await Disk.mount(uuid, keychainAccess: keychain)
            }
            XCTAssertTrue(succeeded, "Failed for literal \(literal)")
        }
    }

    /// 无 description（Finder/系统条目形态）：值即原始字节，直接使用。
    func testNoDescriptionEntryIsUsedVerbatim() async throws {
        let uuid = Self.uuid
        let expectedStdin = Data("5000-correct-horse".utf8)
        let mock = CommandMock()
        let keychain = KeychainAccessMock()
        keychain.setPrimaryItem(
            KeychainAccessMock.StoredItem(description: nil, value: expectedStdin),
            for: uuid
        )

        addMountFailure(to: mock, uuid: uuid)
        addLockedInfo(to: mock, uuid: uuid, oneShot: true)
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", uuid, "-stdinpassphrase"] }) { stdin in
            XCTAssertEqual(stdin, expectedStdin)
            return Self.result(0, output: "Unlocked and mounted APFS Volume")
        })
        addMountedInfo(to: mock, uuid: uuid, oneShot: true)

        let succeeded = await Command.withExecutor(mock) {
            await Disk.mount(uuid, keychainAccess: keychain)
        }
        XCTAssertTrue(succeeded)
    }

    /// v1.2.0 卷名条目（fallback 命中，旧标记）：hex 文本同样解码后使用。
    func testV120LegacyHexFallbackEntryIsDecodedBeforeUnlock() async throws {
        let uuid = Self.uuid
        let expectedStdin = Data([0x11, 0x00, 0x22, 0x00, 0x33, 0x00])
        let hexText = EncryptedVolumeKeychain.hexEncode(expectedStdin)
        let mock = CommandMock()
        let keychain = KeychainAccessMock()
        keychain.setFallback(Data(hexText.utf8), for: Self.volumeName)

        addMountFailure(to: mock, uuid: uuid)
        addLockedInfo(to: mock, uuid: uuid, oneShot: true)
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", uuid, "-stdinpassphrase"] }) { stdin in
            XCTAssertEqual(stdin, expectedStdin, "fallback 命中的 hex 文本必须解码")
            return Self.result(0, output: "Unlocked and mounted APFS Volume")
        })
        addMountedInfo(to: mock, uuid: uuid, oneShot: true)

        let succeeded = await Command.withExecutor(mock) {
            await Disk.mount(uuid, keychainAccess: keychain)
        }

        XCTAssertTrue(succeeded)
        XCTAssertEqual(keychain.lookups, [KeychainAccessMock.LookupCall(volumeUUID: uuid, volumeName: Self.volumeName)])
    }

    /// 回归防护：fallback 查询必须请求属性，否则命中返回纯 Data、旧条目 hex 文本不会被解码。
    /// 用 mock 的查询形态模拟（query 是否带 kSecReturnAttributes 决定返回字典还是纯 Data）验证。
    func testFallbackQueryRequestsAttributesSoLegacyHexIsDecoded() {
        let expected = Data([0x01, 0x00, 0x02, 0x00, 0x33, 0x00])
        let item = KeychainAccessMock.StoredItem(
            description: SystemKeychainAccess.legacyItemDescription,
            value: Data(EncryptedVolumeKeychain.hexEncode(expected).utf8)
        )

        let query = SystemKeychainAccess.fallbackQuery(for: Self.volumeName)
        XCTAssertEqual(query[kSecReturnAttributes as String] as? Bool, true, "fallbackQuery 必须请求属性")
        XCTAssertEqual(
            KeychainAccessMock.simulatedLookup(for: item, query: query),
            .found(expected),
            "真实 fallback 查询形态下，旧标记 hex 条目必须解码为原始口令"
        )

        // 对照：若查询不请求属性（纯 Data 返回），无法按 description 分流 —— 这正是本次缺陷的成因。
        var attributesLess = query
        attributesLess.removeValue(forKey: kSecReturnAttributes as String)
        XCTAssertEqual(
            KeychainAccessMock.simulatedLookup(for: item, query: attributesLess),
            .found(item.value),
            "纯 Data 返回不带 description，不做 hex 解码"
        )
    }

    /// 纯 Data 入 `passphrase(fromItem:)` 时不做 hex 解码（保护无 description 的 Finder 条目语义）。
    func testPassphraseFromPureDataIsNeverHexDecoded() {
        let expected = Data([0x01, 0x00, 0x02, 0x00, 0x33, 0x00, 0x44, 0x00, 0x55, 0x00, 0x66, 0x00])
        let hexText = Data(EncryptedVolumeKeychain.hexEncode(expected).utf8)
        XCTAssertEqual(
            SystemKeychainAccess.passphrase(fromItem: hexText as NSData),
            hexText,
            "纯 Data 没有 description 可判据，必须原样使用，不得猜测为 hex"
        )
        // 带属性但无 description：同属「无标记」分支，同样是原始字节
        let attributesItem: NSDictionary = [kSecValueData as String: hexText]
        XCTAssertEqual(SystemKeychainAccess.passphrase(fromItem: attributesItem), hexText)
    }

    // MARK: - Helpers

    private func addMountFailure(to mock: CommandMock, uuid: String) {
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["mount", uuid] }) { _ in
            Self.result(1, errorOutput: Self.lockedError)
        })
    }

    private func addLockedInfo(to mock: CommandMock, uuid: String, oneShot: Bool = false) {
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["info", "-plist", uuid] }) { _ in
            Self.result(0, output: Self.infoPlist(locked: true, mountPoint: "", uuid: uuid))
        }, oneShot: oneShot)
    }

    private func addMountedInfo(to mock: CommandMock, uuid: String, oneShot: Bool = false) {
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["info", "-plist", uuid] }) { _ in
            Self.result(0, output: Self.infoPlist(locked: false, mountPoint: "/Volumes/DATA", uuid: uuid))
        }, oneShot: oneShot)
    }

    private static func result(_ exitStatus: Int32, output: String = "", errorOutput: String = "") -> CommandResult {
        CommandResult(exitStatus: exitStatus, output: Data(output.utf8), errorOutput: errorOutput)
    }

    private static func result(_ exitStatus: Int32, output: Data, errorOutput: String = "") -> CommandResult {
        CommandResult(exitStatus: exitStatus, output: output, errorOutput: errorOutput)
    }

    private static func infoPlist(locked: Bool, mountPoint: String, uuid: String) -> Data {
        plist("""
            <key>DeviceIdentifier</key><string>disk5s2</string>
            <key>ParentWholeDisk</key><string>disk5</string>
            <key>VolumeUUID</key><string>\(uuid)</string>
            <key>VolumeName</key><string>\(Self.volumeName)</string>
            <key>MountPoint</key><string>\(mountPoint)</string>
            <key>FileVault</key><\(locked ? "true" : "false")/>
            <key>Encryption</key><\(locked ? "true" : "false")/>
            <key>Locked</key><\(locked ? "true" : "false")/>
            <key>APFSPhysicalStores</key>
            <array><dict><key>APFSPhysicalStore</key><string>disk4s2</string></dict></array>
            """)
    }

    private static func plist(_ body: String) -> Data {
        Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0"><dict>\(body)</dict></plist>
            """.utf8)
    }
}

struct Invocation: Equatable, Sendable {
    let executable: String
    let arguments: [String]
    let stdin: Data?
}

final class LogRecorder: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: [String]())

    func record(_ message: String) {
        lock.withLock { $0.append(message) }
    }

    var messages: [String] {
        lock.withLock { $0 }
    }
}

/// 钥匙串访问 mock：只保存自造测试字节，不触碰真实钥匙串。
/// 存储形态模拟真实条目（description + 值），读取走与 SystemKeychainAccess 相同的值格式分流。
final class KeychainAccessMock: KeychainAccessing, @unchecked Sendable {
    struct StoredItem: Equatable, Sendable {
        let description: String?
        let value: Data
    }

    struct SavedPassphrase: Equatable, Sendable {
        let volumeUUID: String
        let volumeName: String?
        let passphrase: Data
    }

    struct LookupCall: Equatable, Sendable {
        let volumeUUID: String
        let volumeName: String?
    }

    private let state = OSAllocatedUnfairLock<(
        primary: [String: StoredItem],
        fallback: [String: StoredItem],
        lookupErrorStatus: OSStatus,
        saveStatus: OSStatus,
        corruptReadback: Bool,
        lookups: [LookupCall],
        saves: [SavedPassphrase]
    )>(
        initialState: (
            primary: [:],
            fallback: [:],
            lookupErrorStatus: errSecItemNotFound,
            saveStatus: errSecSuccess,
            corruptReadback: false,
            lookups: [],
            saves: []
        )
    )

    /// 默认无 description（Finder/系统条目形态）：值即原始字节。
    func setPrimary(_ data: Data?, for volumeUUID: String, description: String? = nil) {
        setPrimaryItem(data.map { StoredItem(description: description, value: $0) }, for: volumeUUID)
    }

    /// 直接设置完整条目（例如 v1.2.0 的旧标记 hex 文本条目）。
    func setPrimaryItem(_ item: StoredItem?, for volumeUUID: String) {
        state.withLock { storage in
            if let item {
                storage.primary[volumeUUID] = item
            } else {
                storage.primary.removeValue(forKey: volumeUUID)
            }
        }
    }

    /// 卷名 fallback 默认按旧标记存储（与 fallbackQuery 的 description 过滤一致）。
    func setFallback(_ data: Data?, for volumeName: String, description: String? = SystemKeychainAccess.legacyItemDescription) {
        state.withLock { storage in
            if let data {
                storage.fallback[volumeName] = StoredItem(description: description, value: data)
            } else {
                storage.fallback.removeValue(forKey: volumeName)
            }
        }
    }

    func setLookupErrorStatus(_ status: OSStatus) {
        state.withLock { $0.lookupErrorStatus = status }
    }

    func setSaveStatus(_ status: OSStatus) {
        state.withLock { $0.saveStatus = status }
    }

    func setCorruptReadback(_ enabled: Bool) {
        state.withLock { $0.corruptReadback = enabled }
    }

    func lookup(for volumeUUID: String, volumeName: String?) async -> KeychainLookup {
        state.withLock { storage in
            storage.lookups.append(LookupCall(volumeUUID: volumeUUID, volumeName: volumeName))
            if storage.corruptReadback {
                return .found(Data("different-bytes".utf8))
            }
            if let item = storage.primary[volumeUUID] {
                // 与真实实现一致：按主查询是否请求属性决定 SecItemCopyMatching 的返回形态。
                let query = SystemKeychainAccess.lookupQuery(for: volumeUUID)
                return Self.simulatedLookup(for: item, query: query)
            }
            // 与真实 fallbackQuery 一致：只有旧标记条目才会按卷名命中。
            if let volumeName,
               let item = storage.fallback[volumeName],
               item.description == SystemKeychainAccess.legacyItemDescription {
                let query = SystemKeychainAccess.fallbackQuery(for: volumeName)
                return Self.simulatedLookup(for: item, query: query)
            }
            return storage.lookupErrorStatus == errSecItemNotFound ? .missing : .unreadable
        }
    }

    /// 模拟 `SecItemCopyMatching` 的真实返回形态并走真实的归一化入口：
    /// - 查询带 `kSecReturnAttributes` → 返回属性字典（含 description 与值），由
    ///   `SystemKeychainAccess.passphrase(fromItem:)` 按 description 分流；
    /// - 查询未带 `kSecReturnAttributes` → 只返回纯 `Data`，不经过 description 分流
    ///   （这正是 fallbackQuery 漏属性时 v1.2.0 旧条目拿到未解码 hex 文本的成因）。
    static func simulatedLookup(for item: StoredItem, query: [String: Any]) -> KeychainLookup {
        let requestsAttributes = query[kSecReturnAttributes as String] as? Bool == true
        let rawItem: CFTypeRef
        if requestsAttributes {
            var dictionary: [String: Any] = [kSecValueData as String: item.value]
            if let description = item.description {
                dictionary[kSecAttrDescription as String] = description
            }
            rawItem = dictionary as NSDictionary
        } else {
            rawItem = item.value as NSData
        }
        guard let data = SystemKeychainAccess.passphrase(fromItem: rawItem), !data.isEmpty else {
            return .unreadable
        }
        return .found(data)
    }

    func save(passphrase: Data, volumeUUID: String, volumeName: String?) async -> OSStatus {
        state.withLock { storage in
            storage.saves.append(SavedPassphrase(
                volumeUUID: volumeUUID,
                volumeName: volumeName,
                passphrase: passphrase
            ))
            guard storage.saveStatus == errSecSuccess else {
                return storage.saveStatus
            }
            // 与真实实现一致：写入原始字节并升级为 v2 标记。
            storage.primary[volumeUUID] = StoredItem(
                description: SystemKeychainAccess.itemDescription,
                value: passphrase
            )
            return errSecSuccess
        }
    }

    var lookups: [LookupCall] {
        state.withLock { $0.lookups }
    }

    var saves: [SavedPassphrase] {
        state.withLock { $0.saves }
    }

    /// 读取主存储条目（供升级断言：description 与值）。
    func primaryItem(for volumeUUID: String) -> StoredItem? {
        state.withLock { $0.primary[volumeUUID] }
    }
}

final class CommandMock: CommandExecuting, @unchecked Sendable {
    struct Response {
        let match: @Sendable (String, [String]) -> Bool
        let handle: @Sendable (Data?) -> CommandResult?
        let oneShot: Bool

        init(
            match: @escaping @Sendable (String, [String]) -> Bool,
            handle: @escaping @Sendable (Data?) -> CommandResult?,
            oneShot: Bool = false
        ) {
            self.match = match
            self.handle = handle
            self.oneShot = oneShot
        }
    }

    private let lock = OSAllocatedUnfairLock(initialState: (responses: [Response](), calls: [Invocation]()))

    func add(_ response: Response, oneShot: Bool = false) {
        let response = oneShot ? Response(match: response.match, handle: response.handle, oneShot: true) : response
        lock.withLock { $0.responses.append(response) }
    }

    func run(executable: String, arguments: [String], stdin: Data?) async -> CommandResult? {
        let response = lock.withLock { state -> Response? in
            state.calls.append(Invocation(executable: executable, arguments: arguments, stdin: stdin))
            guard let index = state.responses.firstIndex(where: { $0.match(executable, arguments) }) else {
                return nil
            }
            let matched = state.responses[index]
            if matched.oneShot {
                state.responses.remove(at: index)
            }
            return matched
        }
        guard let response else {
            return CommandResult(exitStatus: 99, output: Data(), errorOutput: "unexpected command: \(executable) \(arguments)")
        }
        return response.handle(stdin)
    }

    var invocations: [Invocation] {
        lock.withLock { $0.calls }
    }
}
