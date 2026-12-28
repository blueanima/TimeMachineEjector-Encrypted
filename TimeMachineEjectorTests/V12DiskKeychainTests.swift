//
//  V12DiskKeychainTests.swift
//  TimeMachineEjectorTests
//
//  v1.2：Disk.mountResult 各分支、钥匙串三态/写入/校验、按口令解锁、同盘其它卷解析。
//  全部通过 mock diskutil 与注入的 KeychainAccessing，不触碰真实磁盘与钥匙串。
//

import Foundation
import os
import Security
import XCTest
@testable import TimeMachineEjector

final class V12DiskKeychainTests: XCTestCase {
    private static let uuid = "321747EB-A237-41A1-9454-741905ECC5D6"
    private static let volumeName = "DATA"
    private static let lockedError = "This is an encrypted and locked APFS Volume; use \"diskutil apfs unlockVolume\""

    // MARK: - Disk.mountResult

    func testMountResultPlainSuccessReturnsNil() async {
        let uuid = Self.uuid
        let mock = CommandMock()
        let keychain = KeychainAccessMock()
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["mount", uuid] }) { _ in
            Self.result(0, output: "Mounted disk5s2")
        })

        let failure = await Command.withExecutor(mock) { await Disk.mountResult(uuid, keychainAccess: keychain) }
        XCTAssertNil(failure)
        let ok = await Command.withExecutor(mock) { await Disk.mount(uuid, keychainAccess: keychain) }
        XCTAssertTrue(ok)
        XCTAssertEqual(mock.invocations.map(\.arguments), [["mount", uuid], ["mount", uuid]])
        XCTAssertTrue(keychain.lookups.isEmpty)
    }

    func testMountResultPlainMountFailedNonEncrypted() async {
        let uuid = Self.uuid
        let mock = CommandMock()
        let keychain = KeychainAccessMock()
        addMountFailure(to: mock, uuid: uuid)
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["info", "-plist", uuid] }) { _ in
            Self.result(0, output: Self.infoPlist(locked: false, mountPoint: "", uuid: uuid))
        })

        let failure = await Command.withExecutor(mock) { await Disk.mountResult(uuid, keychainAccess: keychain) }
        XCTAssertEqual(failure, .mountFailed)
        let ok = await Command.withExecutor(mock) { await Disk.mount(uuid, keychainAccess: keychain) }
        XCTAssertFalse(ok)
        XCTAssertFalse(mock.invocations.contains { $0.executable == "/usr/bin/security" })
        XCTAssertTrue(keychain.lookups.isEmpty)
        XCTAssertEqual(failure?.failureCode, .mountFailed)
    }

    func testMountResultKeychainMissing() async {
        let uuid = Self.uuid
        let mock = CommandMock()
        let keychain = KeychainAccessMock()
        addLockedInfo(mock, uuid: uuid)
        addMountFailure(to: mock, uuid: uuid)

        let failure = await Command.withExecutor(mock) { await Disk.mountResult(uuid, keychainAccess: keychain) }
        XCTAssertEqual(failure, .keychainEntryMissing)
        XCTAssertEqual(failure?.failureCode, .keychainEntryMissing)
        XCTAssertFalse(mock.invocations.contains { $0.arguments.contains("unlockVolume") })
    }

    func testMountResultKeychainUnreadable() async {
        let uuid = Self.uuid
        let mock = CommandMock()
        let keychain = KeychainAccessMock()
        keychain.setLookupErrorStatus(errSecAuthFailed)
        addLockedInfo(mock, uuid: uuid)
        addMountFailure(to: mock, uuid: uuid)

        let failure = await Command.withExecutor(mock) { await Disk.mountResult(uuid, keychainAccess: keychain) }
        XCTAssertEqual(failure, .keychainEntryUnreadable)
        XCTAssertEqual(failure?.failureCode, .keychainEntryUnreadable)
    }

    func testMountResultKeychainEmptyOutputIsUnreadable() async {
        let uuid = Self.uuid
        let mock = CommandMock()
        let keychain = KeychainAccessMock()
        keychain.setPrimary(Data(), for: uuid)
        addLockedInfo(mock, uuid: uuid)
        addMountFailure(to: mock, uuid: uuid)

        let failure = await Command.withExecutor(mock) { await Disk.mountResult(uuid, keychainAccess: keychain) }
        XCTAssertEqual(failure, .keychainEntryUnreadable)
    }

    func testMountResultUnlockFailed() async {
        let uuid = Self.uuid
        let mock = CommandMock()
        let keychain = KeychainAccessMock()
        keychain.setPrimary(Data("ABCDEFGHIJKL".utf8), for: uuid)
        addLockedInfo(mock, uuid: uuid)
        addMountFailure(to: mock, uuid: uuid)
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", uuid, "-stdinpassphrase"] }) { _ in
            Self.result(1, errorOutput: "Passphrase incorrect or user does not exist")
        })

        let failure = await Command.withExecutor(mock) { await Disk.mountResult(uuid, keychainAccess: keychain) }
        XCTAssertEqual(failure, .unlockFailed)
        XCTAssertEqual(failure?.failureCode, .unlockFailed)
    }

    func testMountResultSandboxDeniedPostsNotification() async {
        let uuid = Self.uuid
        let mock = CommandMock()
        let keychain = KeychainAccessMock()
        keychain.setPrimary(Data("ABCDEFGHIJKL".utf8), for: uuid)
        addLockedInfo(mock, uuid: uuid)
        addMountFailure(to: mock, uuid: uuid)
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", uuid, "-stdinpassphrase"] }) { _ in
            Self.result(1, errorOutput: "This operation is restricted by Sandbox (-69464)")
        })

        let expectation = expectation(description: "fullDiskAccessDeniedBySystem posted")
        let token = NotificationCenter.default.addObserver(
            forName: .fullDiskAccessDeniedBySystem,
            object: nil,
            queue: nil
        ) { _ in
            expectation.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let failure = await Command.withExecutor(mock) { await Disk.mountResult(uuid, keychainAccess: keychain) }
        XCTAssertEqual(failure, .sandboxDenied)
        XCTAssertEqual(failure?.failureCode, .sandboxDenied)
        await fulfillment(of: [expectation], timeout: 2)
    }

    func testMountResultUnlockSuccessWithoutMountPointIsMountFailed() async {
        let uuid = Self.uuid
        let mock = CommandMock()
        let keychain = KeychainAccessMock()
        keychain.setPrimary(Data("ABCDEFGHIJKL".utf8), for: uuid)
        addLockedInfo(mock, uuid: uuid)
        addMountFailure(to: mock, uuid: uuid)
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", uuid, "-stdinpassphrase"] }) { _ in
            Self.result(0, output: "Unlocked APFS Volume")
        })
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["info", "-plist", uuid] }) { _ in
            Self.result(0, output: Self.infoPlist(locked: true, mountPoint: "", uuid: uuid))
        })

        let failure = await Command.withExecutor(mock) { await Disk.mountResult(uuid, keychainAccess: keychain) }
        XCTAssertEqual(failure, .mountFailed)
    }

    func testMountResultUnlockSuccessReturnsNil() async {
        let uuid = Self.uuid
        let mock = CommandMock()
        let keychain = KeychainAccessMock()
        keychain.setPrimary(Data("ABCDEFGHIJKL".utf8), for: uuid)
        addLockedInfo(mock, uuid: uuid)
        addMountFailure(to: mock, uuid: uuid)
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", uuid, "-stdinpassphrase"] }) { _ in
            Self.result(0, output: "Unlocked APFS Volume")
        })
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["info", "-plist", uuid] }) { _ in
            Self.result(0, output: Self.infoPlist(locked: false, mountPoint: "/Volumes/DATA", uuid: uuid))
        })

        let failure = await Command.withExecutor(mock) { await Disk.mountResult(uuid, keychainAccess: keychain) }
        XCTAssertNil(failure)
    }

    // MARK: - KeychainLookup

    func testLookupFoundReturnsRawBytesWithNul() async {
        let uuid = Self.uuid
        let expected = Data([0x41, 0x42, 0x00, 0x43])
        let keychain = KeychainAccessMock()
        keychain.setPrimary(expected, for: uuid)

        let lookup = await EncryptedVolumeKeychain.lookup(for: uuid, volumeName: nil, access: keychain)
        XCTAssertEqual(lookup, .found(expected))
    }

    func testLookupMissingFromErrSecItemNotFound() async {
        let uuid = Self.uuid
        let keychain = KeychainAccessMock()

        let lookup = await EncryptedVolumeKeychain.lookup(for: uuid, volumeName: Self.volumeName, access: keychain)
        XCTAssertEqual(lookup, .missing)
        // 主查询 + 卷名 fallback 两次
        XCTAssertEqual(keychain.lookups, [KeychainAccessMock.LookupCall(volumeUUID: uuid, volumeName: Self.volumeName)])
    }

    func testLookupUnreadableOnSecurityError() async {
        let uuid = Self.uuid
        let keychain = KeychainAccessMock()
        keychain.setLookupErrorStatus(errSecAuthFailed)

        let lookup = await EncryptedVolumeKeychain.lookup(for: uuid, volumeName: nil, access: keychain)
        XCTAssertEqual(lookup, .unreadable)
    }

    func testLookupFallbackToVolumeNameLabel() async {
        let uuid = Self.uuid
        let expected = Data([0x01, 0x00, 0x02, 0x00])
        let keychain = KeychainAccessMock()
        keychain.setFallback(expected, for: Self.volumeName)

        let lookup = await EncryptedVolumeKeychain.lookup(for: uuid, volumeName: Self.volumeName, access: keychain)
        XCTAssertEqual(lookup, .found(expected))
    }

    func testHexEncodeUtilityAndRawPassphraseRoundTrip() async {
        let data = Data([0x01, 0x00, 0xAB, 0xFF, 0x00])
        XCTAssertEqual(EncryptedVolumeKeychain.hexEncode(data), "0100abff00")
        let keychain = KeychainAccessMock()
        keychain.setPrimary(data, for: Self.uuid)
        let lookup = await EncryptedVolumeKeychain.lookup(for: Self.uuid, volumeName: nil, access: keychain)
        XCTAssertEqual(lookup, .found(data))
    }

    // MARK: - SecurityKeychainWriter

    func testWriterStoresRawPassphraseWithoutCLIOrHex() async {
        let uuid = Self.uuid
        let passphrase = Data([0x01, 0x00, 0x02, 0x00, 0x33, 0x00])
        let volumeName = "My \"DATA\" \\ Disk"
        let keychain = KeychainAccessMock()
        let recorder = LogRecorder()
        let commandMock = CommandMock()

        let saved = await Command.withExecutor(commandMock) {
            await AppLogger.withSink({ recorder.record($0) }) {
                await SecurityKeychainWriter(access: keychain).save(
                    passphrase: passphrase,
                    volumeUUID: uuid,
                    volumeName: volumeName
                )
            }
        }

        XCTAssertTrue(saved)
        XCTAssertEqual(keychain.saves, [
            KeychainAccessMock.SavedPassphrase(
                volumeUUID: uuid,
                volumeName: volumeName,
                passphrase: passphrase
            )
        ])
        XCTAssertEqual(keychain.lookups, [KeychainAccessMock.LookupCall(volumeUUID: uuid, volumeName: volumeName)])
        XCTAssertTrue(commandMock.invocations.isEmpty, "写入钥匙串不得调用 /usr/bin/security")
        let logs = recorder.messages.joined(separator: "\n")
        XCTAssertFalse(logs.contains(EncryptedVolumeKeychain.hexEncode(passphrase)))
        XCTAssertTrue(logs.contains("Keychain save succeeded"))
    }

    func testWriterAddAttributesOmitsLabelWhenNoVolumeName() {
        let uuid = Self.uuid
        let none = SystemKeychainAccess.addAttributes(
            volumeUUID: uuid,
            volumeName: nil,
            passphrase: Data("aabb".utf8)
        )
        XCTAssertNil(none[kSecAttrLabel as String])
        XCTAssertEqual(none[kSecAttrDescription as String] as? String, SystemKeychainAccess.itemDescription)

        let empty = SystemKeychainAccess.addAttributes(
            volumeUUID: uuid,
            volumeName: "",
            passphrase: Data("aabb".utf8)
        )
        XCTAssertNil(empty[kSecAttrLabel as String])
        XCTAssertEqual(empty[kSecAttrDescription as String] as? String, SystemKeychainAccess.itemDescription)
        XCTAssertEqual(SystemKeychainAccess.itemDescription, "Encrypted Volume Password v2")
    }

    /// 补录升级：旧标记 hex 条目在 save 后 description 升级为 v2，值变为原始字节。
    func testWriterUpgradesLegacyHexEntryToV2RawBytes() async {
        let uuid = Self.uuid
        let legacyPassphrase = Data([0x01, 0x00, 0xFF])
        let legacyHexText = EncryptedVolumeKeychain.hexEncode(legacyPassphrase)
        let newPassphrase = Data("re-entered-pass".utf8)
        let keychain = KeychainAccessMock()
        // 预置 v1.2.0 形态条目：旧标记 + hex 文本值
        keychain.setPrimaryItem(
            KeychainAccessMock.StoredItem(
                description: SystemKeychainAccess.legacyItemDescription,
                value: Data(legacyHexText.utf8)
            ),
            for: uuid
        )

        let saved = await SecurityKeychainWriter(access: keychain).save(
            passphrase: newPassphrase,
            volumeUUID: uuid,
            volumeName: Self.volumeName
        )

        XCTAssertTrue(saved)
        let item = keychain.primaryItem(for: uuid)
        XCTAssertEqual(item?.description, SystemKeychainAccess.itemDescription, "旧条目补录后 description 必须升级为 v2")
        XCTAssertEqual(item?.value, newPassphrase, "旧条目补录后值必须是原始字节")
        // 升级后的读取：v2 标记 → 原始字节直用
        let lookup = await EncryptedVolumeKeychain.lookup(for: uuid, volumeName: nil, access: keychain)
        XCTAssertEqual(lookup, .found(newPassphrase))
        // 补录前预置的旧 hex 文本不得再被当作口令
        XCTAssertNotEqual(lookup, .found(Data(legacyHexText.utf8)))
    }

    func testWriterFailsWhenReadbackDiffers() async {
        let uuid = Self.uuid
        let passphrase = Data([0x01, 0x00, 0xFF])
        let keychain = KeychainAccessMock()
        let recorder = LogRecorder()
        keychain.setCorruptReadback(true)

        let saved = await AppLogger.withSink({ recorder.record($0) }) {
            await SecurityKeychainWriter(access: keychain).save(
                passphrase: passphrase,
                volumeUUID: uuid,
                volumeName: nil
            )
        }
        XCTAssertFalse(saved)
        let logs = recorder.messages.joined(separator: "\n")
        XCTAssertTrue(logs.contains("verification failed"))
        XCTAssertFalse(logs.contains(EncryptedVolumeKeychain.hexEncode(passphrase)))
    }

    func testWriterFailsOnNonZeroSecurityStatus() async {
        let uuid = Self.uuid
        let passphrase = Data([0x01, 0x00, 0xFF])
        let keychain = KeychainAccessMock()
        let recorder = LogRecorder()
        keychain.setSaveStatus(errSecAuthFailed)

        let saved = await AppLogger.withSink({ recorder.record($0) }) {
            await SecurityKeychainWriter(access: keychain).save(
                passphrase: passphrase,
                volumeUUID: uuid,
                volumeName: nil
            )
        }
        XCTAssertFalse(saved)
        XCTAssertTrue(keychain.lookups.isEmpty)
        XCTAssertTrue(recorder.messages.joined(separator: "\n").contains("\(errSecAuthFailed)"))
    }

    func testWriterRejectsEmptyPassphrase() async {
        let keychain = KeychainAccessMock()
        let saved = await SecurityKeychainWriter(access: keychain).save(
            passphrase: Data(),
            volumeUUID: Self.uuid,
            volumeName: nil
        )
        XCTAssertFalse(saved)
        XCTAssertTrue(keychain.saves.isEmpty)
    }

    func testPrintableHexLikePassphraseSavedAndReadBackVerbatim() async {
        for literal in ["12345678", "deadbeef"] {
            let uuid = Self.uuid
            let bytes = Data(literal.utf8)
            let keychain = KeychainAccessMock()
            let saved = await SecurityKeychainWriter(access: keychain).save(
                passphrase: bytes,
                volumeUUID: uuid,
                volumeName: nil
            )
            XCTAssertTrue(saved)
            let lookup = await EncryptedVolumeKeychain.lookup(for: uuid, volumeName: nil, access: keychain)
            XCTAssertEqual(lookup, .found(bytes), "Literal \(literal) must not be hex-decoded")
        }
    }

    // MARK: - Disk.unlockWithPassphrase

    func testUnlockWithPassphraseSuccess() async {
        let uuid = Self.uuid
        let passphrase = Data("5000-correct-horse".utf8)
        let mock = CommandMock()
        let recorder = LogRecorder()
        let captured = DataBox()
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", uuid, "-stdinpassphrase"] }) { stdin in
            captured.set(stdin)
            return Self.result(0, output: "Unlocked APFS Volume")
        })
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["info", "-plist", uuid] }) { _ in
            Self.result(0, output: Self.infoPlist(locked: false, mountPoint: "/Volumes/DATA", uuid: uuid))
        })

        let outcome = await Command.withExecutor(mock) {
            await AppLogger.withSink({ recorder.record($0) }) {
                await Disk.unlockWithPassphrase(uuid, passphrase: passphrase)
            }
        }
        XCTAssertEqual(outcome, .success)
        XCTAssertEqual(captured.value, passphrase)
        let logs = recorder.messages.joined(separator: "\n")
        XCTAssertFalse(logs.contains("5000-correct-horse"))
        XCTAssertFalse(logs.contains(EncryptedVolumeKeychain.hexEncode(passphrase)))
        XCTAssertTrue(logs.contains("Unlocked encrypted volume"))
    }

    func testUnlockWithPassphraseIncorrect() async {
        let uuid = Self.uuid
        let passphrase = Data("wrong-pass".utf8)
        let mock = CommandMock()
        let recorder = LogRecorder()
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", uuid, "-stdinpassphrase"] }) { stdin in
            XCTAssertEqual(stdin, passphrase)
            return Self.result(1, errorOutput: "Passphrase incorrect or user does not exist")
        })

        let outcome = await Command.withExecutor(mock) {
            await AppLogger.withSink({ recorder.record($0) }) {
                await Disk.unlockWithPassphrase(uuid, passphrase: passphrase)
            }
        }
        XCTAssertEqual(outcome, .incorrect)
        XCTAssertEqual(mock.invocations.count, 1)
        let logs = recorder.messages.joined(separator: "\n")
        XCTAssertFalse(logs.contains("wrong-pass"))
        XCTAssertTrue(logs.contains("(1)"))
    }

    func testUnlockWithPassphrasePermissionDenied() async {
        let uuid = Self.uuid
        let passphrase = Data("secret".utf8)
        let mock = CommandMock()
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", uuid, "-stdinpassphrase"] }) { _ in
            Self.result(1, errorOutput: "This operation is restricted by Sandbox (-69464)")
        })

        let outcome = await Command.withExecutor(mock) {
            await Disk.unlockWithPassphrase(uuid, passphrase: passphrase)
        }
        XCTAssertEqual(outcome, .permissionDenied)
    }

    func testUnlockWithPassphraseFailedAfterUnlockWithoutMountPoint() async {
        let uuid = Self.uuid
        let passphrase = Data("secret".utf8)
        let mock = CommandMock()
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", uuid, "-stdinpassphrase"] }) { _ in
            Self.result(0, output: "Unlocked APFS Volume")
        })
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["info", "-plist", uuid] }) { _ in
            Self.result(0, output: Self.infoPlist(locked: true, mountPoint: "", uuid: uuid))
        })

        let outcome = await Command.withExecutor(mock) {
            await Disk.unlockWithPassphrase(uuid, passphrase: passphrase)
        }
        XCTAssertEqual(outcome, .failed)
    }

    func testUnlockWithPassphraseFailedWhenCommandCannotRun() async {
        let uuid = Self.uuid
        let mock = CommandMock()
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", uuid, "-stdinpassphrase"] }) { _ in
            nil
        })

        let outcome = await Command.withExecutor(mock) {
            await Disk.unlockWithPassphrase(uuid, passphrase: Data("secret".utf8))
        }
        XCTAssertEqual(outcome, .failed)
    }

    // MARK: - Disk.otherMountedVolumes

    private static let listPlist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>AllDisksAndPartitions</key>
            <array>
                <dict>
                    <key>DeviceIdentifier</key><string>disk5</string>
                    <key>Size</key><integer>1000000</integer>
                    <key>Volumes</key>
                    <array>
                        <dict>
                            <key>DeviceIdentifier</key><string>disk5s1</string>
                            <key>VolumeName</key><string>DATA</string>
                            <key>MountPoint</key><string>/Volumes/DATA</string>
                        </dict>
                        <dict>
                            <key>DeviceIdentifier</key><string>disk5s2</string>
                            <key>VolumeName</key><string>Other</string>
                            <key>MountPoint</key><string>/Volumes/Other</string>
                        </dict>
                        <dict>
                            <key>DeviceIdentifier</key><string>disk5s3</string>
                            <key>VolumeName</key><string>Unmounted</string>
                            <key>MountPoint</key><string></string>
                        </dict>
                    </array>
                    <key>APFSContainers</key>
                    <array>
                        <dict>
                            <key>APFSContainerReference</key><string>disk6</string>
                            <key>Volumes</key>
                            <array>
                                <dict>
                                    <key>DeviceIdentifier</key><string>disk6s1</string>
                                    <key>VolumeName</key><string>Other</string>
                                    <key>MountPoint</key><string>/Volumes/OtherBackup</string>
                                </dict>
                                <dict>
                                    <key>DeviceIdentifier</key><string>disk6s2</string>
                                    <key>VolumeName</key><string></string>
                                    <key>MountPoint</key><string>/Volumes/Extra</string>
                                </dict>
                            </array>
                        </dict>
                    </array>
                </dict>
            </array>
        </dict>
        </plist>
        """

    func testOtherMountedVolumesParsesPlistAndExcludes() async {
        let mock = CommandMock()
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["list", "-plist", "disk5"] }) { _ in
            Self.result(0, output: Data(Self.listPlist.utf8))
        })

        let names = await Command.withExecutor(mock) {
            await Disk.otherMountedVolumes(
                onPhysicalDisk: "disk5",
                excludingMountPoint: "/Volumes/DATA",
                excludingVolumeName: "DATA"
            )
        }
        XCTAssertEqual(names, ["Other", "Extra"])
    }

    func testParseOtherMountedVolumesExcludesByMountPointAndDeduplicates() {
        let data = Data(Self.listPlist.utf8)
        let names = Disk.parseOtherMountedVolumes(
            data,
            excludingMountPoint: "/Volumes/Other",
            excludingVolumeName: nil
        )
        // 第一个 Other 按挂载点排除；APFS 容器里的同名卷仍保留（去重后只出现一次）
        XCTAssertFalse(names.contains("Unmounted"))
        XCTAssertEqual(names.filter { $0 == "Other" }.count, 1)
        XCTAssertTrue(names.contains("Extra"))
        XCTAssertTrue(names.contains("DATA"))
    }

    func testOtherMountedVolumesReturnsEmptyOnCommandFailureOrBadData() async {
        let mock = CommandMock()
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["list", "-plist", "disk9"] }) { _ in
            Self.result(1, errorOutput: "Could not find disk: disk9")
        })
        let failed = await Command.withExecutor(mock) {
            await Disk.otherMountedVolumes(onPhysicalDisk: "disk9", excludingMountPoint: nil, excludingVolumeName: nil)
        }
        XCTAssertEqual(failed, [])

        let invalid = Disk.parseOtherMountedVolumes(Data("not a plist".utf8), excludingMountPoint: nil, excludingVolumeName: nil)
        XCTAssertEqual(invalid, [])

        let mockNil = CommandMock()
        mockNil.add(.init(match: { _, _ in true }) { _ in nil })
        let nilResult = await Command.withExecutor(mockNil) {
            await Disk.otherMountedVolumes(onPhysicalDisk: "disk9", excludingMountPoint: nil, excludingVolumeName: nil)
        }
        XCTAssertEqual(nilResult, [])
    }

    // MARK: - Helpers

    private func addMountFailure(to mock: CommandMock, uuid: String) {
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["mount", uuid] }) { _ in
            Self.result(1, errorOutput: Self.lockedError)
        })
    }

    private func addLockedInfo(_ mock: CommandMock, uuid: String) {
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["info", "-plist", uuid] }) { _ in
            Self.result(0, output: Self.infoPlist(locked: true, mountPoint: "", uuid: uuid))
        }, oneShot: true)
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

/// 线程安全的 Data 捕获盒，用于断言 stdin 内容。
private final class DataBox: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock<Data?>(initialState: nil)

    func set(_ data: Data?) {
        lock.withLock { $0 = data }
    }

    var value: Data? {
        lock.withLock { $0 }
    }
}
