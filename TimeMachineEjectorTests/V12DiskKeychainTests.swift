//
//  V12DiskKeychainTests.swift
//  TimeMachineEjectorTests
//
//  v1.2：Disk.mountResult 各分支、钥匙串三态/写入/校验、按口令解锁、同盘其它卷解析。
//  全部通过 mock diskutil/security，不触碰真实磁盘与钥匙串。
//

import Foundation
import os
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
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["mount", uuid] }) { _ in
            Self.result(0, output: "Mounted disk5s2")
        })

        let failure = await Command.withExecutor(mock) { await Disk.mountResult(uuid) }
        XCTAssertNil(failure)
        let ok = await Command.withExecutor(mock) { await Disk.mount(uuid) }
        XCTAssertTrue(ok)
        XCTAssertEqual(mock.invocations.map(\.arguments), [["mount", uuid], ["mount", uuid]])
    }

    func testMountResultPlainMountFailedNonEncrypted() async {
        let uuid = Self.uuid
        let mock = CommandMock()
        addMountFailure(to: mock, uuid: uuid)
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["info", "-plist", uuid] }) { _ in
            Self.result(0, output: Self.infoPlist(locked: false, mountPoint: "", uuid: uuid))
        })

        let failure = await Command.withExecutor(mock) { await Disk.mountResult(uuid) }
        XCTAssertEqual(failure, .mountFailed)
        let ok = await Command.withExecutor(mock) { await Disk.mount(uuid) }
        XCTAssertFalse(ok)
        XCTAssertFalse(mock.invocations.contains { $0.executable == "/usr/bin/security" })
        XCTAssertEqual(failure?.failureCode, .mountFailed)
    }

    func testMountResultKeychainMissing() async {
        let uuid = Self.uuid
        let mock = CommandMock()
        addLockedInfo(mock, uuid: uuid)
        addMountFailure(to: mock, uuid: uuid)
        mock.add(.init(match: { executable, _ in executable == "/usr/bin/security" }) { _ in
            Self.result(44, errorOutput: "The specified item could not be found in the keychain")
        })

        let failure = await Command.withExecutor(mock) { await Disk.mountResult(uuid) }
        XCTAssertEqual(failure, .keychainEntryMissing)
        XCTAssertEqual(failure?.failureCode, .keychainEntryMissing)
        XCTAssertFalse(mock.invocations.contains { $0.arguments.contains("unlockVolume") })
    }

    func testMountResultKeychainUnreadable() async {
        let uuid = Self.uuid
        let mock = CommandMock()
        addLockedInfo(mock, uuid: uuid)
        addMountFailure(to: mock, uuid: uuid)
        mock.add(.init(match: { executable, _ in executable == "/usr/bin/security" }) { _ in
            Self.result(1, errorOutput: "keychain error")
        })

        let failure = await Command.withExecutor(mock) { await Disk.mountResult(uuid) }
        XCTAssertEqual(failure, .keychainEntryUnreadable)
        XCTAssertEqual(failure?.failureCode, .keychainEntryUnreadable)
    }

    func testMountResultKeychainEmptyOutputIsUnreadable() async {
        let uuid = Self.uuid
        let mock = CommandMock()
        addLockedInfo(mock, uuid: uuid)
        addMountFailure(to: mock, uuid: uuid)
        mock.add(.init(match: { executable, _ in executable == "/usr/bin/security" }) { _ in
            Self.result(0, output: "\n")
        })

        let failure = await Command.withExecutor(mock) { await Disk.mountResult(uuid) }
        XCTAssertEqual(failure, .keychainEntryUnreadable)
    }

    func testMountResultUnlockFailed() async {
        let uuid = Self.uuid
        let hex = "4142434445464748494A4B"
        let mock = CommandMock()
        addLockedInfo(mock, uuid: uuid)
        addMountFailure(to: mock, uuid: uuid)
        mock.add(.init(match: { executable, _ in executable == "/usr/bin/security" }) { _ in
            Self.result(0, output: hex + "\n")
        })
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", uuid, "-stdinpassphrase"] }) { _ in
            Self.result(1, errorOutput: "Passphrase incorrect or user does not exist")
        })

        let failure = await Command.withExecutor(mock) { await Disk.mountResult(uuid) }
        XCTAssertEqual(failure, .unlockFailed)
        XCTAssertEqual(failure?.failureCode, .unlockFailed)
    }

    func testMountResultSandboxDeniedPostsNotification() async {
        let uuid = Self.uuid
        let hex = "4142434445464748494A4B"
        let mock = CommandMock()
        addLockedInfo(mock, uuid: uuid)
        addMountFailure(to: mock, uuid: uuid)
        mock.add(.init(match: { executable, _ in executable == "/usr/bin/security" }) { _ in
            Self.result(0, output: hex + "\n")
        })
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

        let failure = await Command.withExecutor(mock) { await Disk.mountResult(uuid) }
        XCTAssertEqual(failure, .sandboxDenied)
        XCTAssertEqual(failure?.failureCode, .sandboxDenied)
        await fulfillment(of: [expectation], timeout: 2)
    }

    func testMountResultUnlockSuccessWithoutMountPointIsMountFailed() async {
        let uuid = Self.uuid
        let hex = "4142434445464748494A4B"
        let mock = CommandMock()
        addLockedInfo(mock, uuid: uuid)
        addMountFailure(to: mock, uuid: uuid)
        mock.add(.init(match: { executable, _ in executable == "/usr/bin/security" }) { _ in
            Self.result(0, output: hex + "\n")
        })
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", uuid, "-stdinpassphrase"] }) { _ in
            Self.result(0, output: "Unlocked APFS Volume")
        })
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["info", "-plist", uuid] }) { _ in
            Self.result(0, output: Self.infoPlist(locked: true, mountPoint: "", uuid: uuid))
        })

        let failure = await Command.withExecutor(mock) { await Disk.mountResult(uuid) }
        XCTAssertEqual(failure, .mountFailed)
    }

    func testMountResultUnlockSuccessReturnsNil() async {
        let uuid = Self.uuid
        let hex = "4142434445464748494A4B"
        let mock = CommandMock()
        addLockedInfo(mock, uuid: uuid)
        addMountFailure(to: mock, uuid: uuid)
        mock.add(.init(match: { executable, _ in executable == "/usr/bin/security" }) { _ in
            Self.result(0, output: hex + "\n")
        })
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["apfs", "unlockVolume", uuid, "-stdinpassphrase"] }) { _ in
            Self.result(0, output: "Unlocked APFS Volume")
        })
        mock.add(.init(match: { $0 == "/usr/sbin/diskutil" && $1 == ["info", "-plist", uuid] }) { _ in
            Self.result(0, output: Self.infoPlist(locked: false, mountPoint: "/Volumes/DATA", uuid: uuid))
        })

        let failure = await Command.withExecutor(mock) { await Disk.mountResult(uuid) }
        XCTAssertNil(failure)
    }

    // MARK: - KeychainLookup

    func testLookupFoundDecodesHex() async {
        let uuid = Self.uuid
        let mock = CommandMock()
        mock.add(.init(match: { $0 == "/usr/bin/security" && $1 == ["find-generic-password", "-s", uuid, "-a", uuid, "-w"] }) { _ in
            Self.result(0, output: "41420043\n")
        })

        let lookup = await Command.withExecutor(mock) { await EncryptedVolumeKeychain.lookup(for: uuid, volumeName: nil) }
        XCTAssertEqual(lookup, .found(Data([0x41, 0x42, 0x00, 0x43])))
    }

    func testLookupMissingFromExit44() async {
        let uuid = Self.uuid
        let mock = CommandMock()
        let recorder = LogRecorder()
        mock.add(.init(match: { executable, _ in executable == "/usr/bin/security" }) { _ in
            Self.result(44, errorOutput: "The specified item could not be found in the keychain")
        })

        let lookup = await Command.withExecutor(mock) {
            await AppLogger.withSink({ recorder.record($0) }) {
                await EncryptedVolumeKeychain.lookup(for: uuid, volumeName: Self.volumeName)
            }
        }
        XCTAssertEqual(lookup, .missing)
        // 主查询 + 卷名 fallback 两次
        XCTAssertEqual(mock.invocations.count, 2)
        XCTAssertTrue(recorder.messages.joined(separator: "\n").contains("44"))
    }

    func testLookupUnreadableOnNon44Failure() async {
        let uuid = Self.uuid
        let mock = CommandMock()
        mock.add(.init(match: { executable, _ in executable == "/usr/bin/security" }) { _ in
            Self.result(1, errorOutput: "security: SecKeychainSearchCopyNext: The user name or passphrase you entered is not correct.")
        })

        let lookup = await Command.withExecutor(mock) { await EncryptedVolumeKeychain.lookup(for: uuid, volumeName: nil) }
        XCTAssertEqual(lookup, .unreadable)
    }

    func testLookupFallbackToVolumeNameLabel() async {
        let uuid = Self.uuid
        let mock = CommandMock()
        mock.add(.init(match: { $0 == "/usr/bin/security" && $1 == ["find-generic-password", "-s", uuid, "-a", uuid, "-w"] }) { _ in
            Self.result(44, errorOutput: "not found")
        })
        mock.add(.init(match: { $0 == "/usr/bin/security" && $1 == ["find-generic-password", "-l", Self.volumeName, "-D", "Encrypted Volume Password", "-w"] }) { _ in
            Self.result(0, output: "01000200\n")
        })

        let lookup = await Command.withExecutor(mock) {
            await EncryptedVolumeKeychain.lookup(for: uuid, volumeName: Self.volumeName)
        }
        XCTAssertEqual(lookup, .found(Data([0x01, 0x00, 0x02, 0x00])))
    }

    func testHexEncodeRoundTripWithNul() {
        let data = Data([0x01, 0x00, 0xAB, 0xFF, 0x00])
        let hex = EncryptedVolumeKeychain.hexEncode(data)
        XCTAssertEqual(hex, "0100abff00")
        XCTAssertEqual(EncryptedVolumeKeychain.decodePassphrase(hex), data)
        let roundTrip = EncryptedVolumeKeychain.hexEncode(data)
        XCTAssertEqual(EncryptedVolumeKeychain.decodePassphrase(roundTrip), data)
    }

    // MARK: - SecurityCLIKeychainWriter

    func testWriterSendsScriptOnlyViaStdin() async {
        let uuid = Self.uuid
        let bytes = Data([0x01, 0x00, 0x02, 0x00, 0x33, 0x00])
        let hex = EncryptedVolumeKeychain.hexEncode(bytes)
        let volumeName = "My \"DATA\" \\ Disk"
        let mock = CommandMock()
        let captured = DataBox()
        let recorder = LogRecorder()

        mock.add(.init(match: { $0 == "/usr/bin/security" && $1 == ["-i"] }) { stdin in
            captured.set(stdin)
            return Self.result(0, output: "")
        })
        mock.add(.init(match: { $0 == "/usr/bin/security" && $1.first == "find-generic-password" }) { _ in
            Self.result(0, output: hex + "\n")
        })

        let saved = await Command.withExecutor(mock) {
            await AppLogger.withSink({ recorder.record($0) }) {
                await SecurityCLIKeychainWriter().save(hex: hex, volumeUUID: uuid, volumeName: volumeName)
            }
        }

        XCTAssertTrue(saved)
        let expectedScript = SecurityCLIKeychainWriter.script(hex: hex, volumeUUID: uuid, volumeName: volumeName)
        XCTAssertEqual(String(decoding: captured.value ?? Data(), as: UTF8.self), expectedScript)
        XCTAssertTrue(expectedScript.hasPrefix("add-generic-password -U -s \(uuid) -a \(uuid) -l "))
        XCTAssertTrue(expectedScript.contains("-l \"My \\\"DATA\\\" \\\\ Disk\""))
        XCTAssertTrue(expectedScript.contains("-D \"Encrypted Volume Password\" -w \(hex)\n"))

        let addInvocations = mock.invocations.filter { $0.executable == "/usr/bin/security" && $0.arguments == ["-i"] }
        XCTAssertEqual(addInvocations.count, 1)
        XCTAssertEqual(addInvocations.first?.arguments, ["-i"])
        XCTAssertEqual(addInvocations.first?.stdin, Data(expectedScript.utf8))
        // hex 绝不出现在任何命令参数中
        for invocation in mock.invocations {
            XCTAssertFalse(invocation.arguments.contains(hex))
            XCTAssertFalse(invocation.arguments.joined(separator: " ").contains(hex))
        }
        let logs = recorder.messages.joined(separator: "\n")
        XCTAssertFalse(logs.contains(hex))
        XCTAssertTrue(logs.contains("Keychain save succeeded"))
    }

    func testWriterScriptOmitsLabelWhenNoVolumeName() {
        let uuid = Self.uuid
        let script = SecurityCLIKeychainWriter.script(hex: "aabb", volumeUUID: uuid, volumeName: nil)
        XCTAssertFalse(script.contains(" -l "))
        XCTAssertTrue(script.contains("add-generic-password -U -s \(uuid) -a \(uuid) -D \"Encrypted Volume Password\" -w aabb\n"))

        let emptyNameScript = SecurityCLIKeychainWriter.script(hex: "aabb", volumeUUID: uuid, volumeName: "")
        XCTAssertFalse(emptyNameScript.contains(" -l "))
    }

    func testWriterFailsWhenReadbackDiffers() async {
        let uuid = Self.uuid
        let hex = "0100ff"
        let mock = CommandMock()
        let recorder = LogRecorder()
        mock.add(.init(match: { $0 == "/usr/bin/security" && $1 == ["-i"] }) { _ in
            Self.result(0, output: "")
        })
        mock.add(.init(match: { $0 == "/usr/bin/security" && $1.first == "find-generic-password" }) { _ in
            Self.result(0, output: "0100fe\n")
        })

        let saved = await Command.withExecutor(mock) {
            await AppLogger.withSink({ recorder.record($0) }) {
                await SecurityCLIKeychainWriter().save(hex: hex, volumeUUID: uuid, volumeName: nil)
            }
        }
        XCTAssertFalse(saved)
        let logs = recorder.messages.joined(separator: "\n")
        XCTAssertTrue(logs.contains("verification failed"))
        XCTAssertFalse(logs.contains(hex))
    }

    func testWriterFailsOnNonZeroSecurityExit() async {
        let uuid = Self.uuid
        let hex = "0100ff"
        let mock = CommandMock()
        let recorder = LogRecorder()
        mock.add(.init(match: { $0 == "/usr/bin/security" && $1 == ["-i"] }) { _ in
            Self.result(1, errorOutput: "security: SecKeychainAddGenericPassword: error")
        })

        let saved = await Command.withExecutor(mock) {
            await AppLogger.withSink({ recorder.record($0) }) {
                await SecurityCLIKeychainWriter().save(hex: hex, volumeUUID: uuid, volumeName: nil)
            }
        }
        XCTAssertFalse(saved)
        XCTAssertFalse(mock.invocations.contains { $0.arguments.first == "find-generic-password" })
        XCTAssertTrue(recorder.messages.joined(separator: "\n").contains("security -i returned 1"))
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
