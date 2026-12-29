//
//  V134MenuLayoutTests.swift
//  TimeMachineEjectorTests
//
//  v1.3.4：菜单栏状态行合并（「卷名：状态 · 最近备份」一行）与三项手动兜底项
//  （解锁并挂载 / 输入卷密码 / 立即卸载）按需显示的纯逻辑单元测试。
//  不实例化 AppDelegate、不打开 NSMenu、不调用 System Settings 或磁盘。
//

import Foundation
import XCTest
@testable import TimeMachineEjector

final class V134MenuLayoutTests: XCTestCase {
    private static let uuid = "321747EB-A237-41A1-9454-741905ECC5D6"
    /// 1970-01-12 13:46:40 UTC，固定时区后可得到确定的中英文日期文案。
    private static let fixedDate = Date(timeIntervalSince1970: 1_000_000)
    private static let utc = TimeZone(secondsFromGMT: 0)!

    private let destination = TimeMachine.Destination(
        id: "11111111-2222-3333-4444-555555555555",
        name: "DATA",
        mountPoint: "/Volumes/DATA",
        lastDestination: 1
    )

    private func volume(
        mounted: Bool = false,
        encrypted: Bool = true,
        locked: Bool = true,
        uuid: String? = V134MenuLayoutTests.uuid
    ) -> Disk.Info {
        Disk.Info(
            parentWholeDisk: "disk5",
            volumeUUID: uuid,
            mountPoint: mounted ? "/Volumes/DATA" : "",
            physicalStores: nil,
            volumeName: "DATA",
            fileVault: encrypted,
            encryption: encrypted,
            locked: locked
        )
    }

    private func availability(
        status: BackupDiskStatus = .ejected,
        destination: TimeMachine.Destination? = nil,
        volumeUUID: String? = V134MenuLayoutTests.uuid,
        volume: Disk.Info? = nil
    ) -> MainMenuModel.ManualActionAvailability {
        MainMenuModel.manualActionAvailability(
            diskStatus: status,
            destination: destination ?? self.destination,
            volumeUUID: volumeUUID,
            volume: volume ?? self.volume()
        )
    }

    // MARK: - 状态行合并

    func testStatusSummaryChineseWithLatestBackup() {
        let latest = BackupDiskStatus.latestBackupTitle(
            Self.fixedDate,
            language: .zhHans,
            timeZone: Self.utc
        )
        XCTAssertEqual(latest, "最近备份：1970年1月12日 13:46")
        XCTAssertEqual(
            BackupDiskStatus.notConnected.statusSummaryTitle(
                destinationName: "DATA",
                latestBackup: latest,
                language: .zhHans
            ),
            "DATA：未连接 · 最近备份：1970年1月12日 13:46"
        )
    }

    func testStatusSummaryChineseWithoutLatestBackup() {
        XCTAssertEqual(
            BackupDiskStatus.notConnected.statusSummaryTitle(
                destinationName: "DATA",
                latestBackup: nil,
                language: .zhHans
            ),
            "DATA：未连接"
        )
        XCTAssertEqual(
            BackupDiskStatus.ejected.statusSummaryTitle(
                destinationName: "DATA",
                latestBackup: "",
                language: .zhHans
            ),
            "DATA：已卸载（可安全拔出）"
        )
    }

    func testStatusSummaryEnglishWithLatestBackup() {
        let latest = BackupDiskStatus.latestBackupTitle(
            Self.fixedDate,
            language: .english,
            timeZone: Self.utc
        )
        let line = BackupDiskStatus.notConnected.statusSummaryTitle(
            destinationName: "DATA",
            latestBackup: latest,
            language: .english
        )
        XCTAssertEqual(line, "DATA: Not Connected · " + latest)
        XCTAssertTrue(line.hasPrefix("DATA: Not Connected · Latest backup: "), "实际：\(line)")
    }

    func testStatusSummaryEnglishWithoutLatestBackup() {
        XCTAssertEqual(
            BackupDiskStatus.connected.statusSummaryTitle(
                destinationName: "DATA",
                latestBackup: nil,
                language: .english
            ),
            "DATA: Mounted"
        )
    }

    func testStatusSummaryNoDestinationKeepsSingleNoBackupDiskLine() {
        // 无备份目的地：即使传入了最近备份文案，也只显示「无备份磁盘」
        for language in [ResolvedLanguage.zhHans, .english] {
            let latest = BackupDiskStatus.latestBackupTitle(Self.fixedDate, language: language, timeZone: Self.utc)
            let line = BackupDiskStatus.noDestination.statusSummaryTitle(
                destinationName: "DATA",
                latestBackup: latest,
                language: language
            )
            XCTAssertEqual(line, L10n(language: language).noBackupDisk)
        }
    }

    func testStatusSummaryProgressAndSeparatorFormat() {
        // 备份中：进度文案与最近备份同样合并为一行
        XCTAssertEqual(L10n.statusSummarySeparator, " · ")
        let line = BackupDiskStatus.backingUp(progress: 42).statusSummaryTitle(
            destinationName: "DATA",
            latestBackup: "最近备份：今天 09:30",
            language: .zhHans
        )
        XCTAssertEqual(line, "DATA：正在备份… 42% · 最近备份：今天 09:30")
    }

    // MARK: - unlock：5 个条件逐一反证

    func testUnlockAvailableWhenAllConditionsHold() {
        let result = availability(status: .ejected, volume: volume(mounted: false, locked: true))
        XCTAssertTrue(result.canUnlock)
        XCTAssertTrue(result.isAvailable(.unlock))
    }

    func testUnlockHiddenWhenDiskNotEjected() {
        // 条件 1：状态不是 .ejected
        for status in [BackupDiskStatus.connected, .notConnected, .ejectFailed, .startingBackup] {
            let result = availability(status: status, volume: volume(mounted: false, locked: true))
            XCTAssertFalse(result.canUnlock, "\(status.diagnosticName) 不应显示解锁项")
            XCTAssertFalse(result.isAvailable(.unlock))
        }
    }

    func testUnlockHiddenWhenNoDestination() {
        // 条件 2：没有备份目的地
        let result = MainMenuModel.manualActionAvailability(
            diskStatus: .ejected,
            destination: nil,
            volumeUUID: Self.uuid,
            volume: volume(mounted: false, locked: true)
        )
        XCTAssertFalse(result.canUnlock)
        XCTAssertFalse(result.isAvailable(.unlock))
    }

    func testUnlockHiddenWhenRecordedUUIDMissing() {
        // 条件 3：未记录卷 UUID 或记录为空
        XCTAssertFalse(availability(volumeUUID: nil).canUnlock)
        XCTAssertFalse(availability(volumeUUID: "").canUnlock)
    }

    func testUnlockHiddenWhenVolumeUUIDMismatch() {
        // 条件 4：在位卷的 UUID 与记录不一致
        let other = volume(mounted: false, locked: true, uuid: "00000000-0000-0000-0000-000000000000")
        XCTAssertFalse(availability(volume: other).canUnlock)
        // 卷不在位（nil）同样不显示
        XCTAssertFalse(availability(volumeUUID: nil, volume: nil).canUnlock)
    }

    func testUnlockHiddenWhenVolumeNotEncryptedLocked() {
        // 条件 5：卷不是「加密且已锁定」
        XCTAssertFalse(availability(volume: volume(mounted: false, locked: false)).canUnlock)
        XCTAssertFalse(availability(volume: volume(mounted: false, encrypted: false, locked: true)).canUnlock)
    }

    // MARK: - enterPassphrase：4 个条件逐一反证

    func testEnterPassphraseAvailableWhenAllConditionsHold() {
        // 已挂载且仍为锁定态（解锁前）时补录密码项可用
        let result = availability(status: .connected, volume: volume(mounted: false, locked: true))
        XCTAssertTrue(result.canEnterPassphrase)
        XCTAssertTrue(result.isAvailable(.enterPassphrase))
    }

    func testEnterPassphraseHiddenWhenNoDestination() {
        let result = MainMenuModel.manualActionAvailability(
            diskStatus: .ejected,
            destination: nil,
            volumeUUID: Self.uuid,
            volume: volume(mounted: false, locked: true)
        )
        XCTAssertFalse(result.canEnterPassphrase)
    }

    func testEnterPassphraseHiddenWhenRecordedUUIDMissing() {
        XCTAssertFalse(availability(volumeUUID: nil).canEnterPassphrase)
        XCTAssertFalse(availability(volumeUUID: "").canEnterPassphrase)
    }

    func testEnterPassphraseHiddenWhenVolumeUUIDMismatch() {
        let other = volume(mounted: false, locked: true, uuid: "00000000-0000-0000-0000-000000000000")
        XCTAssertFalse(availability(volume: other).canEnterPassphrase)
    }

    func testEnterPassphraseHiddenWhenVolumeNotEncryptedLocked() {
        XCTAssertFalse(availability(volume: volume(mounted: false, locked: false)).canEnterPassphrase)
        XCTAssertFalse(availability(volume: volume(mounted: false, encrypted: false, locked: true)).canEnterPassphrase)
    }

    func testEnterPassphraseDoesNotDependOnEjectedState() {
        // 与 unlock 的差别：补录密码不要求卷处于已卸载状态
        for status in [BackupDiskStatus.ejected, .connected, .ejectFailed, .notConnected] {
            let result = availability(status: status, volume: volume(mounted: false, locked: true))
            XCTAssertTrue(result.canEnterPassphrase, "\(status.diagnosticName) 下补录密码项应可用")
        }
    }

    // MARK: - ejectNow：3 个条件逐一反证

    func testEjectNowAvailableWhenAllConditionsHold() {
        let result = availability(status: .connected, volume: volume(mounted: true, locked: false))
        XCTAssertTrue(result.canEjectNow)
        XCTAssertTrue(result.isAvailable(.ejectNow))
    }

    func testEjectNowHiddenWhenVolumeNotMounted() {
        // 条件 1：卷未挂载
        let result = availability(status: .ejected, volume: volume(mounted: false, locked: false))
        XCTAssertFalse(result.canEjectNow)
        XCTAssertFalse(availability(status: .connected, volume: nil).canEjectNow)
    }

    func testEjectNowHiddenWhileBackupInProgress() {
        // 条件 2：备份进行中
        XCTAssertFalse(availability(status: .backingUp(progress: 10), volume: volume(mounted: true, locked: false)).canEjectNow)
    }

    func testEjectNowHiddenWhileStartingBackup() {
        // 条件 3：备份启动中
        XCTAssertFalse(availability(status: .startingBackup, volume: volume(mounted: true, locked: false)).canEjectNow)
    }

    // MARK: - 三项之间互不影响 / 非手动项

    func testManualKindsAreIndependentAndNonManualKindsAreNotAvailable() {
        // 已挂载且可卸载：解锁项隐藏，卸载项可用
        let mounted = availability(status: .connected, volume: volume(mounted: true, locked: false))
        XCTAssertFalse(mounted.canUnlock)
        XCTAssertFalse(mounted.canEnterPassphrase)
        XCTAssertTrue(mounted.canEjectNow)

        // 已卸载的加密锁定卷：解锁与补录可用，卸载不可用
        let ejected = availability(status: .ejected, volume: volume(mounted: false, locked: true))
        XCTAssertTrue(ejected.canUnlock)
        XCTAssertTrue(ejected.canEnterPassphrase)
        XCTAssertFalse(ejected.canEjectNow)

        // 非手动项一律不参与按需显示（永远不会被隐藏）
        for kind in [MainMenuModel.ItemKind.diskStatus, .staleBackup, .encryptionStatus, .failure,
                     .backUpNow, .enterTimeMachine, .otherDestinations, .language, .about, .quit] {
            XCTAssertFalse(ejected.isAvailable(kind), "\(kind) 不应参与手动项按需显示")
        }
    }

    func testHiddenManualItemIsNeverAvailable() {
        // 隐藏（isHidden = !isAvailable）与 validateMenuItem（isAvailable）共用同一判定：
        // 任一条不满足时为 false —— 既隐藏也禁用
        let cases: [(MainMenuModel.ItemKind, MainMenuModel.ManualActionAvailability)] = [
            (.unlock, availability(status: .connected, volume: volume(mounted: false, locked: true))),
            (.enterPassphrase, availability(volumeUUID: nil)),
            (.ejectNow, availability(status: .ejected, volume: volume(mounted: false, locked: false))),
        ]
        for (kind, result) in cases {
            XCTAssertFalse(result.isAvailable(kind), "\(kind) 在不满足条件时应隐藏且不可用")
        }
    }

    // MARK: - MainMenuModel 新条目序列

    func testMenuEntriesHaveSingleStatusItemAndKeepManualItems() {
        XCTAssertEqual(MainMenuModel.itemKinds, [
            .disableAutoEject,
            .keepMounted,
            .backUpNow,
            .enterTimeMachine,
            .diskStatus,
            .staleBackup,
            .encryptionStatus,
            .failure,
            .unlock,
            .enterPassphrase,
            .ejectNow,
            .otherDestinations,
            .launchAtLogin,
            .notifications,
            .language,
            .checkForUpdates,
            .checkUpdatesOnLaunch,
            .about,
            .quit,
        ])
        // 状态只有一项：不再有独立的「最近备份」条目
        XCTAssertEqual(MainMenuModel.itemKinds.filter { $0 == .diskStatus }.count, 1)
        XCTAssertEqual(MainMenuModel.itemKinds.count, 19)
        XCTAssertEqual(MainMenuModel.entries.filter { $0 == .separator }.count, 5)
        // 三项手动兜底项仍保留条目（只是运行时按需显示）
        XCTAssertTrue(MainMenuModel.entries.contains(.item(.unlock)))
        XCTAssertTrue(MainMenuModel.entries.contains(.item(.enterPassphrase)))
        XCTAssertTrue(MainMenuModel.entries.contains(.item(.ejectNow)))
    }

    func testManualItemsStayBetweenFailureAndOtherDestinations() {
        let entries = MainMenuModel.entries
        guard let failure = entries.firstIndex(of: .item(.failure)),
              let unlock = entries.firstIndex(of: .item(.unlock)),
              let enterPassphrase = entries.firstIndex(of: .item(.enterPassphrase)),
              let ejectNow = entries.firstIndex(of: .item(.ejectNow)),
              let otherDestinations = entries.firstIndex(of: .item(.otherDestinations))
        else {
            return XCTFail("菜单条目缺失")
        }
        XCTAssertEqual(entries[failure...].firstIndex(of: .separator), failure + 1)
        XCTAssertEqual(unlock, failure + 2)
        XCTAssertEqual(enterPassphrase, unlock + 1)
        XCTAssertEqual(ejectNow, enterPassphrase + 1)
        XCTAssertEqual(otherDestinations, ejectNow + 1)
    }

    // MARK: - 分隔符静默处理

    func testAllSeparatorsVisibleWhenNothingHidden() {
        XCTAssertEqual(MainMenuModel.separatorVisibility(hidden: []), [true, true, true, true, true])
    }

    func testAllSeparatorsHiddenWhenEverythingHidden() {
        let visibility = MainMenuModel.separatorVisibility(hidden: Set(MainMenuModel.itemKinds))
        XCTAssertEqual(visibility, [false, false, false, false, false])
        XCTAssertEqual(visibility.count, MainMenuModel.entries.filter { $0 == .separator }.count)
    }

    func testLeadingGroupHiddenHidesOnlyFirstSeparator() {
        let visibility = MainMenuModel.separatorVisibility(hidden: [.disableAutoEject, .keepMounted])
        XCTAssertEqual(visibility, [false, true, true, true, true])
    }

    func testTrailingGroupHiddenHidesOnlyLastSeparator() {
        let visibility = MainMenuModel.separatorVisibility(
            hidden: [.checkForUpdates, .checkUpdatesOnLaunch, .about, .quit]
        )
        XCTAssertEqual(visibility, [true, true, true, true, false])
    }

    func testManualGroupHiddenCollapsesToSingleSeparator() {
        // 三项手动项与其他备份卷都不可用：该组整体隐藏，前后两条分隔线合并为一条
        // （规则保留靠前的那一条：失败项组之后的分隔符），菜单不会出现连续分隔线
        let visibility = MainMenuModel.separatorVisibility(
            hidden: [.unlock, .enterPassphrase, .ejectNow, .otherDestinations]
        )
        XCTAssertEqual(visibility, [true, true, false, true, true])
    }

    func testHiddenStatusAndTrailingStateItemsKeepSeparatorsStable() {
        // 常见态：staleBackup / encryptionStatus / failure 全隐藏 —— 分组内仍有可见条目，分隔符不变
        XCTAssertEqual(
            MainMenuModel.separatorVisibility(hidden: [.staleBackup, .encryptionStatus, .failure]),
            [true, true, true, true, true]
        )
        // 手动组隐藏 + 系统设置组（登录时启动/系统通知）隐藏：两组合并后只剩一条分隔符连接两端
        XCTAssertEqual(
            MainMenuModel.separatorVisibility(
                hidden: [.unlock, .enterPassphrase, .ejectNow, .otherDestinations, .launchAtLogin, .notifications]
            ),
            [true, true, false, false, true]
        )
    }
}
