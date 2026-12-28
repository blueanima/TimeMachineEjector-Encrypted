//
//  V13EnterTimeMachineTests.swift
//  TimeMachineEjectorTests
//
//  v1.3：「进入时间机器 / Enter Time Machine」入口——菜单文案、可用性判定，
//  以及点击后的执行编排（已挂载直接打开；已卸载先解锁/挂载再打开；补录密码后自动打开）。
//  全部走注入的替身：不启动 Time Machine.app、不弹窗、不读写真实钥匙串与磁盘。
//

import Foundation
import XCTest
@testable import TimeMachineEjector

final class V13EnterTimeMachineTests: XCTestCase {
    private static let uuid = "321747EB-A237-41A1-9454-741905ECC5D6"

    private let destination = TimeMachine.Destination(
        id: "11111111-2222-3333-4444-555555555555",
        name: "DATA",
        mountPoint: "/Volumes/DATA",
        lastDestination: 1
    )

    private func volume(encrypted: Bool = true, locked: Bool = true, mounted: Bool) -> Disk.Info {
        Disk.Info(
            parentWholeDisk: "disk5",
            volumeUUID: Self.uuid,
            mountPoint: mounted ? "/Volumes/DATA" : "",
            physicalStores: nil,
            volumeName: "DATA",
            fileVault: encrypted ? true : false,
            encryption: encrypted ? true : false,
            locked: locked
        )
    }

    /// 已挂载（.connected）状态的上下文。
    private func mountedContext(didFailToEject: Bool = false, isStartingBackup: Bool = false) -> EnterTimeMachine.Context {
        let volume = self.volume(locked: false, mounted: true)
        let status = BackupDiskStatus(
            destination: destination,
            status: TimeMachine.Status(isRunning: false, percent: -1),
            volume: volume,
            didFailToEject: didFailToEject,
            isStartingBackup: isStartingBackup
        )
        return EnterTimeMachine.Context(
            destination: destination,
            volume: volume,
            diskStatus: status,
            volumeUUID: Self.uuid
        )
    }

    /// 已卸载（.ejected）状态的上下文；`volumeUUID` 传 nil 表示尚未记录卷 UUID。
    private func ejectedContext(volumeUUID: String? = V13EnterTimeMachineTests.uuid) -> EnterTimeMachine.Context {
        let volume = self.volume(mounted: false)
        let status = BackupDiskStatus(
            destination: destination,
            status: TimeMachine.Status(isRunning: false, percent: -1),
            volume: volume,
            didFailToEject: false
        )
        return EnterTimeMachine.Context(
            destination: destination,
            volume: volume,
            diskStatus: status,
            volumeUUID: volumeUUID
        )
    }

    // MARK: - 文案

    func testEnterTimeMachineTitleInChineseAndEnglish() {
        XCTAssertEqual(L10n(language: .zhHans).enterTimeMachine, "进入时间机器")
        XCTAssertEqual(L10n(language: .english).enterTimeMachine, "Enter Time Machine")
    }

    /// 补录窗口的说明文案要覆盖新增的「进入时间机器」上下文，中英文都要有。
    func testPassphraseExplanationCoversEnterTimeMachineAction() {
        let zh = L10n(language: .zhHans).passphraseExplanation(volumeName: "DATA", action: .enterTimeMachine)
        XCTAssertTrue(zh.contains("DATA"))
        XCTAssertTrue(zh.contains("时间机器"))
        // 与「仅解锁」相比要额外说明保存后的动作
        XCTAssertNotEqual(zh, L10n(language: .zhHans).passphraseExplanation(volumeName: "DATA", action: .unlockOnly))

        let en = L10n(language: .english).passphraseExplanation(volumeName: "DATA", action: .enterTimeMachine)
        XCTAssertTrue(en.contains("DATA"))
        XCTAssertTrue(en.contains("Time Machine"))
        XCTAssertNotEqual(en, L10n(language: .english).passphraseExplanation(volumeName: "DATA", action: .unlockOnly))

        // 已有两种上下文的文案保持不变
        let zhBackup = L10n(language: .zhHans).passphraseExplanation(volumeName: "DATA", action: .backup)
        XCTAssertTrue(zhBackup.contains("备份"))
        let enBackup = L10n(language: .english).passphraseExplanation(volumeName: "DATA", action: .backup)
        XCTAssertTrue(enBackup.contains("backup starts"))
    }

    // MARK: - 可用性判定（validateMenuItem 与点击行为共用同一套语义）

    func testPlanIsUnavailableWithoutDestination() {
        // 没有备份目的地（.noDestination）
        XCTAssertEqual(EnterTimeMachine.plan(EnterTimeMachine.Context()), .unavailable)
        XCTAssertFalse(EnterTimeMachine.isEnabled(EnterTimeMachine.Context()))
        // 即使残留了卷信息，没有目的地也不能进入
        let orphan = EnterTimeMachine.Context(
            destination: nil,
            volume: volume(locked: false, mounted: true),
            diskStatus: .noDestination,
            volumeUUID: Self.uuid
        )
        XCTAssertEqual(EnterTimeMachine.plan(orphan), .unavailable)
        XCTAssertFalse(EnterTimeMachine.isEnabled(orphan))
    }

    func testPlanIsUnavailableWhenDiskNotConnected() {
        let status = BackupDiskStatus(
            destination: destination,
            status: TimeMachine.Status(isRunning: false, percent: -1),
            volume: nil,
            didFailToEject: false
        )
        XCTAssertEqual(status, .notConnected)
        let context = EnterTimeMachine.Context(
            destination: destination,
            volume: nil,
            diskStatus: status,
            volumeUUID: Self.uuid
        )
        XCTAssertEqual(EnterTimeMachine.plan(context), .unavailable)
        XCTAssertFalse(EnterTimeMachine.isEnabled(context))
    }

    func testPlanMountsThenOpensWhenEjectedAndUUIDRecorded() {
        let context = ejectedContext()
        XCTAssertEqual(context.diskStatus, .ejected)
        let expected = EnterTimeMachine.Plan.mountThenOpen(uuid: Self.uuid, destinationID: destination.id)
        XCTAssertEqual(EnterTimeMachine.plan(context), expected)
        XCTAssertTrue(EnterTimeMachine.isEnabled(context))
    }

    func testPlanOpensDirectlyWhenMounted() {
        // .connected
        let context = mountedContext()
        XCTAssertEqual(context.diskStatus, .connected)
        XCTAssertEqual(EnterTimeMachine.plan(context), .open)
        XCTAssertTrue(EnterTimeMachine.isEnabled(context))

        // .ejectFailed 仍是已挂载：直接进入
        let ejectFailed = mountedContext(didFailToEject: true)
        XCTAssertEqual(ejectFailed.diskStatus, .ejectFailed)
        XCTAssertEqual(EnterTimeMachine.plan(ejectFailed), .open)

        // .startingBackup 时卷已挂载：直接进入
        let starting = mountedContext(isStartingBackup: true)
        XCTAssertEqual(starting.diskStatus, .startingBackup)
        XCTAssertEqual(EnterTimeMachine.plan(starting), .open)

        // .backingUp 时卷已挂载：直接进入
        let backingUpVolume = volume(locked: false, mounted: true)
        let backingUpStatus = BackupDiskStatus(
            destination: destination,
            status: TimeMachine.Status(isRunning: true, percent: 0.42),
            volume: backingUpVolume,
            didFailToEject: false
        )
        XCTAssertEqual(backingUpStatus, .backingUp(progress: 42))
        let backingUp = EnterTimeMachine.Context(
            destination: destination,
            volume: backingUpVolume,
            diskStatus: backingUpStatus,
            volumeUUID: Self.uuid
        )
        XCTAssertEqual(EnterTimeMachine.plan(backingUp), .open)
        XCTAssertTrue(EnterTimeMachine.isEnabled(backingUp))
    }

    func testPlanIsUnavailableWhenEjectedWithoutRecordedUUID() {
        // 未记录卷 UUID：无法定位卷，入口禁用
        let missing = ejectedContext(volumeUUID: nil)
        XCTAssertEqual(EnterTimeMachine.plan(missing), .unavailable)
        XCTAssertFalse(EnterTimeMachine.isEnabled(missing))

        // 空字符串同样视为缺失
        let empty = ejectedContext(volumeUUID: "")
        XCTAssertEqual(EnterTimeMachine.plan(empty), .unavailable)
        XCTAssertFalse(EnterTimeMachine.isEnabled(empty))
    }

    // MARK: - 执行编排

    @MainActor
    func testClickOnMountedVolumeOpensBrowserOnceWithoutUnlocking() async {
        var openCount = 0
        var unlockCalls: [(uuid: String, destinationID: String)] = []

        let outcome = await EnterTimeMachine.perform(
            plan: EnterTimeMachine.plan(mountedContext()),
            open: { openCount += 1 },
            unlock: { uuid, destinationID in
                unlockCalls.append((uuid, destinationID))
                return true
            }
        )

        XCTAssertEqual(outcome, .opened)
        XCTAssertEqual(openCount, 1)
        XCTAssertTrue(unlockCalls.isEmpty)
    }

    @MainActor
    func testClickOnEjectedVolumeMountsThenOpensBrowser() async {
        var openCount = 0
        var unlockCalls: [(uuid: String, destinationID: String)] = []

        let outcome = await EnterTimeMachine.perform(
            plan: EnterTimeMachine.plan(ejectedContext()),
            open: { openCount += 1 },
            unlock: { uuid, destinationID in
                unlockCalls.append((uuid, destinationID))
                return true
            }
        )

        XCTAssertEqual(outcome, .opened)
        XCTAssertEqual(unlockCalls.count, 1)
        XCTAssertEqual(unlockCalls.first?.uuid, Self.uuid)
        XCTAssertEqual(unlockCalls.first?.destinationID, destination.id)
        // 挂载成功后才打开，且只打开一次
        XCTAssertEqual(openCount, 1)
    }

    @MainActor
    func testClickOnEjectedVolumeRecordsFailureAndDoesNotOpenWhenMountFails() async {
        var openCount = 0
        var unlockCount = 0
        // 生产实现里 unlock 闭包是 AppDelegate.performUnlock：失败时记录失败原因，
        // 钥匙串缺密码/不可读时弹出密码补录窗口。这里用替身复刻该契约。
        var recordedFailures: [BackupFailure.Code] = []
        var presentedPassphrases: [PendingUnlock] = []

        let outcome = await EnterTimeMachine.perform(
            plan: EnterTimeMachine.plan(ejectedContext()),
            open: { openCount += 1 },
            unlock: { uuid, destinationID in
                unlockCount += 1
                let failure = DiskMountFailure.keychainEntryMissing
                recordedFailures.append(failure.failureCode)
                presentedPassphrases.append(PendingUnlock(
                    destinationID: destinationID,
                    volumeUUID: uuid,
                    volumeName: "DATA",
                    action: .enterTimeMachine
                ))
                return false
            }
        )

        XCTAssertEqual(outcome, .notOpened)
        XCTAssertEqual(unlockCount, 1)
        XCTAssertEqual(openCount, 0)
        XCTAssertEqual(recordedFailures, [.keychainEntryMissing])
        // 补录上下文要带「进入时间机器」，补录成功后才会自动打开
        XCTAssertEqual(presentedPassphrases.count, 1)
        XCTAssertEqual(presentedPassphrases.first?.action, .enterTimeMachine)
        XCTAssertEqual(presentedPassphrases.first?.followUp, .openTimeMachine)
    }

    @MainActor
    func testUnavailablePlanDoesNothing() async {
        var openCount = 0
        var unlockCount = 0

        let outcome = await EnterTimeMachine.perform(
            plan: EnterTimeMachine.plan(EnterTimeMachine.Context()),
            open: { openCount += 1 },
            unlock: { _, _ in
                unlockCount += 1
                return true
            }
        )

        XCTAssertEqual(outcome, .unavailable)
        XCTAssertEqual(openCount, 0)
        XCTAssertEqual(unlockCount, 0)
    }

    // MARK: - 补录密码成功后的后续动作

    func testPendingUnlockFollowUpMapping() {
        func pending(_ action: PendingUnlock.Action) -> PendingUnlock {
            PendingUnlock(destinationID: destination.id, volumeUUID: Self.uuid, volumeName: "DATA", action: action)
        }
        XCTAssertEqual(pending(.unlockOnly).followUp, PendingUnlock.FollowUp.none)
        XCTAssertEqual(pending(.backup).followUp, .startBackup)
        XCTAssertEqual(pending(.enterTimeMachine).followUp, .openTimeMachine)
    }

    @MainActor
    func testPassphraseFollowUpOpensTimeMachineForNewAction() async {
        var openCount = 0
        var backupCount = 0

        await EnterTimeMachine.performFollowUp(
            PendingUnlock.FollowUp.openTimeMachine,
            open: { openCount += 1 },
            startBackup: { backupCount += 1 }
        )

        // 补录成功且上下文为「进入时间机器」时只打开界面，不触发备份
        XCTAssertEqual(openCount, 1)
        XCTAssertEqual(backupCount, 0)
    }

    @MainActor
    func testPassphraseFollowUpKeepsExistingBehaviorForBackupAndUnlockOnly() async {
        var openCount = 0
        var backupCount = 0

        await EnterTimeMachine.performFollowUp(
            PendingUnlock.FollowUp.startBackup,
            open: { openCount += 1 },
            startBackup: { backupCount += 1 }
        )
        // 备份上下文保持既有行为：只发起备份，不进入 Time Machine
        XCTAssertEqual(backupCount, 1)
        XCTAssertEqual(openCount, 0)

        await EnterTimeMachine.performFollowUp(
            PendingUnlock.FollowUp.none,
            open: { openCount += 1 },
            startBackup: { backupCount += 1 }
        )
        // 仅解锁：两者都不触发
        XCTAssertEqual(backupCount, 1)
        XCTAssertEqual(openCount, 0)
    }

    // MARK: - 入口常量

    func testTimeMachineAppPathPointsToSystemApp() {
        XCTAssertEqual(EnterTimeMachine.appPath, "/System/Applications/Time Machine.app")
        // 作为文件路径传给 NSWorkspace 时必须保持原样的空格与层级
        XCTAssertEqual(URL(fileURLWithPath: EnterTimeMachine.appPath).path, EnterTimeMachine.appPath)
    }
}
