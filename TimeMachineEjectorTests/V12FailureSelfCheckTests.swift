//
//  V12FailureSelfCheckTests.swift
//  TimeMachineEjectorTests
//
//  v1.2：BackupFailure 模型与双语文案、Settings 新偏好、SelfCheck 全分支。
//

import Foundation
import XCTest
@testable import TimeMachineEjector

final class V12FailureSelfCheckTests: XCTestCase {
    private static let uuid = "321747EB-A237-41A1-9454-741905ECC5D6"
    private static let destination = TimeMachine.Destination(
        id: "F057B560-E118-4195-9ABE-1C6C42BFE213",
        name: "DATA",
        mountPoint: "/Volumes/DATA",
        lastDestination: 1
    )
    private static let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: - BackupFailure 模型

    func testBackupFailureCodableRoundTrip() throws {
        let withDetail = BackupFailure(code: .ejectFailed, date: Self.fixedDate, detail: ["Other", "Extra"])
        let data = try JSONEncoder().encode(withDetail)
        let decoded = try JSONDecoder().decode(BackupFailure.self, from: data)
        XCTAssertEqual(decoded, withDetail)
        XCTAssertEqual(decoded.code, .ejectFailed)
        XCTAssertEqual(decoded.detail, ["Other", "Extra"])

        let withoutDetail = BackupFailure(code: .keychainEntryMissing, date: Self.fixedDate)
        let decodedNil = try JSONDecoder().decode(BackupFailure.self, from: try JSONEncoder().encode(withoutDetail))
        XCTAssertEqual(decodedNil, withoutDetail)
        XCTAssertNil(decodedNil.detail)

        // 空数组归一化为 nil
        XCTAssertNil(BackupFailure(code: .mountFailed, date: Self.fixedDate, detail: []).detail)
        XCTAssertEqual(BackupFailure.Code.allCases.count, 11)
    }

    func testSettingsLastFailurePersistence() {
        let suiteName = "com.blueanima.TMELastFailureTests.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            return XCTFail("无法创建隔离 UserDefaults")
        }
        defer { suite.removePersistentDomain(forName: suiteName) }

        XCTAssertNil(Settings.lastFailure(in: suite))
        let failure = BackupFailure(code: .keychainEntryUnreadable, date: Self.fixedDate, detail: ["DATA"])
        Settings.setLastFailure(failure, in: suite)
        let loaded = Settings.lastFailure(in: suite)
        XCTAssertEqual(loaded?.code, .keychainEntryUnreadable)
        XCTAssertEqual(loaded?.detail, ["DATA"])
        XCTAssertEqual(loaded?.date.timeIntervalSince1970 ?? 0, Self.fixedDate.timeIntervalSince1970, accuracy: 0.001)

        Settings.setLastFailure(nil, in: suite)
        XCTAssertNil(Settings.lastFailure(in: suite))
    }

    // MARK: - Settings 默认值与持久化

    func testSettingsV12DefaultsAndPersistence() {
        let suiteName = "com.blueanima.TMESettingsV12Tests.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            return XCTFail("无法创建隔离 UserDefaults")
        }
        defer { suite.removePersistentDomain(forName: suiteName) }

        // 未设置时的默认值
        XCTAssertTrue(Settings.notificationsEnabled(in: suite))
        XCTAssertFalse(Settings.keepMountedAfterBackup(in: suite))
        XCTAssertFalse(Settings.checkForUpdatesOnLaunch(in: suite))
        XCTAssertNil(Settings.lastStaleNotificationDate(in: suite))

        Settings.setNotificationsEnabled(false, in: suite)
        XCTAssertFalse(Settings.notificationsEnabled(in: suite))
        Settings.setNotificationsEnabled(true, in: suite)
        XCTAssertTrue(Settings.notificationsEnabled(in: suite))

        Settings.setKeepMountedAfterBackup(true, in: suite)
        XCTAssertTrue(Settings.keepMountedAfterBackup(in: suite))
        Settings.setKeepMountedAfterBackup(false, in: suite)
        XCTAssertFalse(Settings.keepMountedAfterBackup(in: suite))

        Settings.setCheckForUpdatesOnLaunch(true, in: suite)
        XCTAssertTrue(Settings.checkForUpdatesOnLaunch(in: suite))
        Settings.setCheckForUpdatesOnLaunch(false, in: suite)
        XCTAssertFalse(Settings.checkForUpdatesOnLaunch(in: suite))

        let date = Date(timeIntervalSince1970: 1_700_100_000)
        Settings.setLastStaleNotificationDate(date, in: suite)
        XCTAssertEqual(Settings.lastStaleNotificationDate(in: suite)?.timeIntervalSince1970 ?? 0, date.timeIntervalSince1970, accuracy: 0.001)
        Settings.setLastStaleNotificationDate(nil, in: suite)
        XCTAssertNil(Settings.lastStaleNotificationDate(in: suite))
    }

    // MARK: - 失败文案（中/英）

    func testFailureMenuTitlesForAllCodesInBothLanguages() {
        let zh = L10n(language: .zhHans)
        let en = L10n(language: .english)
        for code in BackupFailure.Code.allCases {
            let zhTitle = zh.failureMenuTitle(code: code, detail: nil)
            let enTitle = en.failureMenuTitle(code: code, detail: nil)
            XCTAssertFalse(zhTitle.isEmpty, "\(code)")
            XCTAssertFalse(enTitle.isEmpty, "\(code)")
            XCTAssertTrue(zhTitle.hasPrefix("⚠︎ 上次失败："), "\(code): \(zhTitle)")
            XCTAssertTrue(enTitle.hasPrefix("⚠︎ Last failure: "), "\(code): \(enTitle)")
            XCTAssertNotEqual(zhTitle, enTitle, "\(code)")
        }
        // ejectFailed 带 detail 时列出同盘其它卷名
        let zhDetail = zh.failureMenuTitle(code: .ejectFailed, detail: ["Other", "Extra"])
        XCTAssertTrue(zhDetail.contains("Other"))
        XCTAssertTrue(zhDetail.contains("Extra"))
        XCTAssertNotEqual(zhDetail, zh.failureMenuTitle(code: .ejectFailed, detail: nil))
        let enDetail = en.failureMenuTitle(code: .ejectFailed, detail: ["Other", "Extra"])
        XCTAssertTrue(enDetail.contains("Other, Extra"))
        XCTAssertNotEqual(enDetail, en.failureMenuTitle(code: .ejectFailed, detail: nil))
    }

    func testFailureGuidesForAllCodesInBothLanguages() {
        let zh = L10n(language: .zhHans)
        let en = L10n(language: .english)
        let expectedActions: [BackupFailure.Code: FailurePrimaryAction] = [
            .volumeUUIDUnknown: .runSelfCheck,
            .keychainEntryMissing: .enterPassphrase,
            .keychainEntryUnreadable: .enterPassphrase,
            .keychainEntryInvalid: .enterPassphrase,
            .sandboxDenied: .openFDA,
            .mountFailed: .runSelfCheck,
            .unlockFailed: .enterPassphrase,
            .ejectFailed: .none,
            .backupStartFailed: .runSelfCheck,
            .backupNotStarted: .runSelfCheck,
            .keychainSaveFailed: .runSelfCheck,
        ]
        for code in BackupFailure.Code.allCases {
            let failure = BackupFailure(code: code, date: Self.fixedDate, detail: nil)
            for (tag, l10n) in [("zh", zh), ("en", en)] {
                let guide = l10n.failureGuide(failure)
                XCTAssertFalse(guide.title.isEmpty, "\(code) \(tag)")
                XCTAssertFalse(guide.headline.isEmpty, "\(code) \(tag)")
                XCTAssertFalse(guide.explanation.isEmpty, "\(code) \(tag)")
                XCTAssertFalse(guide.stepsTitle.isEmpty, "\(code) \(tag)")
                XCTAssertFalse(guide.details.isEmpty, "\(code) \(tag)")
                XCTAssertTrue((2...4).contains(guide.steps.count), "\(code) \(tag): \(guide.steps.count)")
                XCTAssertTrue(guide.steps.allSatisfy { !$0.isEmpty }, "\(code) \(tag)")
                XCTAssertEqual(guide.primaryAction, expectedActions[code], "\(code)")
                if guide.primaryAction == .none {
                    XCTAssertNil(guide.primaryButtonTitle, "\(code)")
                } else {
                    XCTAssertNotNil(guide.primaryButtonTitle, "\(code)")
                    XCTAssertFalse(guide.primaryButtonTitle?.isEmpty ?? true)
                }
            }
            let zhGuide = zh.failureGuide(failure)
            let enGuide = en.failureGuide(failure)
            XCTAssertNotEqual(zhGuide.title, enGuide.title, "\(code)")
            XCTAssertNotEqual(zhGuide.headline, enGuide.headline, "\(code)")
            XCTAssertNotEqual(zhGuide.explanation, enGuide.explanation, "\(code)")
            XCTAssertNotEqual(zhGuide.steps, enGuide.steps, "\(code)")
        }

        // ejectFailed 带 detail 时说明与步骤包含卷名
        let withDetail = BackupFailure(code: .ejectFailed, date: Self.fixedDate, detail: ["Other", "Extra"])
        let zhDetailGuide = zh.failureGuide(withDetail)
        XCTAssertTrue(zhDetailGuide.explanation.contains("Other"))
        XCTAssertTrue(zhDetailGuide.explanation.contains("Extra"))
        XCTAssertTrue(zhDetailGuide.steps.contains { $0.contains("Other") })
        XCTAssertEqual(zhDetailGuide.primaryAction, .none)
        let enDetailGuide = en.failureGuide(withDetail)
        XCTAssertTrue(enDetailGuide.explanation.contains("Other, Extra"))
        XCTAssertNotEqual(zhDetailGuide.explanation, enDetailGuide.explanation)
    }

    func testFailureNotificationsCoverAllCodes() {
        let zh = L10n(language: .zhHans)
        let en = L10n(language: .english)
        for code in BackupFailure.Code.allCases {
            let failure = BackupFailure(code: code, date: Self.fixedDate, detail: code == .ejectFailed ? ["Other"] : nil)
            let zhText = zh.failureNotification(failure)
            let enText = en.failureNotification(failure)
            XCTAssertFalse(zhText.title.isEmpty, "\(code)")
            XCTAssertFalse(zhText.body.isEmpty, "\(code)")
            XCTAssertFalse(enText.title.isEmpty, "\(code)")
            XCTAssertFalse(enText.body.isEmpty, "\(code)")
            XCTAssertNotEqual(zhText.title, enText.title, "\(code)")
            XCTAssertNotEqual(zhText.body, enText.body, "\(code)")
        }
        // 通知正文不含 UUID/密码等敏感信息
        let text = zh.failureNotification(BackupFailure(code: .sandboxDenied, date: Self.fixedDate))
        XCTAssertFalse(text.body.contains(Self.uuid))
    }

    func testBackupFinishedAndStaleNotificationTexts() {
        let zh = L10n(language: .zhHans)
        let en = L10n(language: .english)

        let normalZh = zh.backupFinishedNotification(destinationName: "DATA", keptMounted: false)
        let keptZh = zh.backupFinishedNotification(destinationName: "DATA", keptMounted: true)
        XCTAssertEqual(normalZh.title, "备份完成")
        XCTAssertTrue(normalZh.body.contains("DATA"))
        XCTAssertEqual(keptZh.title, "备份完成（保持挂载）")
        XCTAssertNotEqual(normalZh.body, keptZh.body)

        let normalEn = en.backupFinishedNotification(destinationName: "DATA", keptMounted: false)
        let keptEn = en.backupFinishedNotification(destinationName: "DATA", keptMounted: true)
        XCTAssertEqual(normalEn.title, "Backup Complete")
        XCTAssertTrue(normalEn.body.contains("DATA"))
        XCTAssertEqual(keptEn.title, "Backup Complete (Kept Mounted)")
        XCTAssertNotEqual(normalEn.body, keptEn.body)
        XCTAssertNotEqual(normalZh.title, normalEn.title)

        XCTAssertEqual(zh.staleBackupMenuTitle(days: 3), "⚠︎ 已 3 天未备份")
        XCTAssertEqual(zh.staleBackupMenuTitle(days: 1), "⚠︎ 已 1 天未备份")
        XCTAssertEqual(en.staleBackupMenuTitle(days: 1), "⚠︎ No backup for 1 day")
        XCTAssertEqual(en.staleBackupMenuTitle(days: 3), "⚠︎ No backup for 3 days")

        let staleZh = zh.staleBackupNotification(days: 4, destinationName: "DATA")
        XCTAssertEqual(staleZh.title, "备份已超期")
        XCTAssertTrue(staleZh.body.contains("4"))
        XCTAssertTrue(staleZh.body.contains("DATA"))
        let staleEn = en.staleBackupNotification(days: 1, destinationName: "DATA")
        XCTAssertEqual(staleEn.title, "Backup Overdue")
        XCTAssertTrue(staleEn.body.contains("1 day"))
        XCTAssertTrue(staleEn.body.contains("DATA"))
        XCTAssertNotEqual(staleZh.body, staleEn.body)
        XCTAssertEqual(en.staleBackupNotification(days: 2, destinationName: "DATA").body.contains("2 days"), true)
    }

    func testNewMenuAndWindowLocalizedStrings() {
        let zh = L10n(language: .zhHans)
        let en = L10n(language: .english)
        let pairs: [(String, String, String)] = [
            (zh.ejectNow, en.ejectNow, "立即卸载"),
            (zh.keepMountedAfterBackup, en.keepMountedAfterBackup, "备份后保持挂载"),
            (zh.enterPassphraseMenu, en.enterPassphraseMenu, "输入卷密码…"),
            (zh.runSelfCheck, en.runSelfCheck, "运行自检…"),
            (zh.copyDiagnostics, en.copyDiagnostics, "复制诊断信息"),
            (zh.notificationsMenu, en.notificationsMenu, "系统通知"),
            (zh.otherDestinationsMenu, en.otherDestinationsMenu, "其他备份卷"),
            (zh.unlockAndMountShort, en.unlockAndMountShort, "解锁并挂载"),
            (zh.cancel, en.cancel, "取消"),
            (zh.okButton, en.okButton, "好"),
            (zh.openReleasePage, en.openReleasePage, "打开发布页面"),
            (zh.checkForUpdates, en.checkForUpdates, "检查更新…"),
            (zh.checkForUpdatesOnLaunch, en.checkForUpdatesOnLaunch, "启动时检查更新"),
            (zh.passphraseWindowTitle, en.passphraseWindowTitle, "输入备份卷密码"),
            (zh.passphraseHeadline, en.passphraseHeadline, "需要输入备份卷密码"),
            (zh.passphraseFieldPlaceholder, en.passphraseFieldPlaceholder, "卷密码"),
            (zh.passphraseSubmitButton, en.passphraseSubmitButton, "解锁并保存"),
            (zh.passphraseVerifying, en.passphraseVerifying, "正在验证…"),
            (zh.selfCheckWindowTitle, en.selfCheckWindowTitle, "运行自检"),
            (zh.selfCheckInProgress, en.selfCheckInProgress, "正在检查…"),
            (zh.selfCheckRerunButton, en.selfCheckRerunButton, "重新检查"),
            (zh.selfCheckDestinationMissing, en.selfCheckDestinationMissing, "未配置：请先在系统设置中添加时间机器备份磁盘"),
            (zh.selfCheckKeychainFound, en.selfCheckKeychainFound, "已找到保存的密码"),
            (zh.selfCheckKeychainMissing, en.selfCheckKeychainMissing, "钥匙串中没有该卷的密码：请点「输入卷密码…」保存一次"),
            (zh.selfCheckKeychainUnreadable, en.selfCheckKeychainUnreadable, "钥匙串条目无法读取：请重新输入密码"),
            (zh.selfCheckUnlockPassed, en.selfCheckUnlockPassed, "解锁并挂载成功"),
            (zh.upToDateAlertTitle, en.upToDateAlertTitle, "当前已是最新版本"),
            (zh.updateFailedAlertTitle, en.updateFailedAlertTitle, "检查更新失败"),
            (zh.updateAvailableNotificationTitle, en.updateAvailableNotificationTitle, "发现新版本"),
            (zh.intentNotReady, en.intentNotReady, "应用尚未就绪，请稍后重试。"),
            (zh.intentNoDestination, en.intentNoDestination, "尚未配置备份磁盘。"),
            (zh.intentBackupStarted, en.intentBackupStarted, "已请求立即开始备份。"),
            (zh.intentUnlocked, en.intentUnlocked, "备份卷已解锁并挂载。"),
            (zh.intentEjectSucceeded, en.intentEjectSucceeded, "备份盘已卸载，可安全拔出。"),
            (zh.intentNothingToEject, en.intentNothingToEject, "备份卷当前未挂载。"),
        ]
        for (zhText, enText, expectedZh) in pairs {
            XCTAssertEqual(zhText, expectedZh)
            XCTAssertFalse(enText.isEmpty)
            XCTAssertNotEqual(zhText, enText)
        }
        XCTAssertEqual(en.updateAvailableMenu(version: "1.3.0"), "Update Available: 1.3.0…")
        XCTAssertEqual(zh.updateAvailableMenu(version: "1.3.0"), "有新版本 1.3.0…")
        XCTAssertEqual(en.updateAlertTitle(version: "1.3.0"), "Update Available: 1.3.0")
        XCTAssertTrue(en.updateAlertMessage(notes: nil).contains("release page"))
        XCTAssertTrue(zh.updateAlertMessage(notes: "修复若干问题").contains("更新说明"))
        XCTAssertTrue(zh.passphraseExplanation(volumeName: "DATA", action: .backup).contains("DATA"))
        XCTAssertTrue(en.passphraseExplanation(volumeName: "DATA", action: .backup).contains("backup starts"))
        XCTAssertTrue(zh.passphraseExplanation(volumeName: nil, action: .unlockOnly).contains("备份卷"))
        XCTAssertTrue(zh.updateFailedMessage(reason: "HTTP 500").contains("HTTP 500"))
        XCTAssertTrue(en.updateUpToDateMessage(version: "1.2.0").contains("1.2.0"))
        XCTAssertTrue(zh.updateAvailableNotificationBody(version: "1.3.0").contains("1.3.0"))
    }

    // MARK: - SelfCheck

    private func volume(encrypted: Bool, locked: Bool, mounted: Bool, uuid: String = V12FailureSelfCheckTests.uuid) -> Disk.Info {
        Disk.Info(
            parentWholeDisk: "disk5",
            volumeUUID: uuid,
            mountPoint: mounted ? "/Volumes/DATA" : "",
            physicalStores: nil,
            volumeName: "DATA",
            fileVault: encrypted ? true : false,
            encryption: encrypted ? true : false,
            locked: locked
        )
    }

    private func fullPassDependencies(
        unlockCalls: @escaping (String) -> Void = { _ in },
        unmountCalls: @escaping (String) -> Void = { _ in }
    ) -> SelfCheckDependencies {
        let uuid = Self.uuid
        return SelfCheckDependencies(
            fullDiskAccess: { .granted },
            currentDestination: { Self.destination },
            volumeUUID: { _ in uuid },
            diskInfo: { _ in self.volume(encrypted: true, locked: true, mounted: false) },
            keychainLookup: { _, _ in .found(Data([0x01, 0x02, 0x03])) },
            unlockTest: { u in
                unlockCalls(u)
                return nil
            },
            unmountTest: { u in
                unmountCalls(u)
                return true
            },
            isBackupInProgress: { false },
            schedule: { _ in TimeMachine.Schedule(isAutomatic: true, interval: 3600, lastBackupDate: .now) },
            launchAtLoginEnabled: { true }
        )
    }

    func testSelfCheckAllPassedCallsUnlockThenRestoresUnmount() async {
        var unlockArguments: [String] = []
        var unmountArguments: [String] = []
        let dependencies = fullPassDependencies(
            unlockCalls: { unlockArguments.append($0) },
            unmountCalls: { unmountArguments.append($0) }
        )

        let report = await SelfCheck.run(dependencies: dependencies, language: .zhHans, now: Self.fixedDate)

        XCTAssertEqual(report.items.map(\.id), [.fda, .destination, .volumeUUID, .keychain, .unlock, .launchAtLogin, .autoBackup])
        XCTAssertTrue(report.items.allSatisfy { $0.severity == .passed }, "\(report.items)")
        XCTAssertEqual(report.passedCount, 7)
        XCTAssertEqual(report.failedCount, 0)
        XCTAssertEqual(report.warningCount, 0)
        XCTAssertEqual(report.skippedCount, 0)
        XCTAssertEqual(unlockArguments, [Self.uuid])
        XCTAssertEqual(unmountArguments, [Self.uuid])
        XCTAssertEqual(report.summary, "7 项通过 · 0 项需处理 · 0 项警告")
        XCTAssertEqual(report.language, .zhHans)
        XCTAssertEqual(report.generatedAt, Self.fixedDate)

        let unlockItem = try! XCTUnwrap(report.items.first { $0.id == .unlock })
        XCTAssertEqual(unlockItem.title, "解锁并挂载测试")
        XCTAssertEqual(unlockItem.detail, "解锁并挂载成功")

        // 英文报告标题/概览
        let englishReport = await SelfCheck.run(dependencies: dependencies, language: .english, now: Self.fixedDate)
        XCTAssertEqual(englishReport.items.first { $0.id == .fda }?.title, "Full Disk Access")
        XCTAssertEqual(englishReport.summary, "7 passed · 0 need attention · 0 warnings")
        XCTAssertEqual(englishReport.items.first { $0.id == .fda }?.detail, "Granted")
    }

    func testSelfCheckFullDiskAccessDeniedSkipsUnlock() async {
        var unlockCalls = 0
        var unmountCalls = 0
        var dependencies = fullPassDependencies(
            unlockCalls: { _ in unlockCalls += 1 },
            unmountCalls: { _ in unmountCalls += 1 }
        )
        dependencies.fullDiskAccess = { .denied }

        let report = await SelfCheck.run(dependencies: dependencies, language: .zhHans, now: Self.fixedDate)
        let fda = report.items.first { $0.id == .fda }
        XCTAssertEqual(fda?.severity, .failed)
        let unlock = report.items.first { $0.id == .unlock }
        XCTAssertEqual(unlock?.severity, .skipped)
        XCTAssertEqual(unlock?.detail, L10n(language: .zhHans).selfCheckSkipFullDiskAccess)
        XCTAssertEqual(unlockCalls, 0)
        XCTAssertEqual(unmountCalls, 0)
        XCTAssertEqual(report.failedCount, 1)
    }

    func testSelfCheckNoDestinationFailsAndSkipsRest() async {
        var unlockCalls = 0
        var dependencies = fullPassDependencies(unlockCalls: { _ in unlockCalls += 1 })
        dependencies.currentDestination = { nil }

        let report = await SelfCheck.run(dependencies: dependencies, language: .zhHans, now: Self.fixedDate)
        XCTAssertEqual(report.items.first { $0.id == .destination }?.severity, .failed)
        for id in [SelfCheckItem.ID.volumeUUID, .keychain, .unlock, .launchAtLogin, .autoBackup] {
            XCTAssertEqual(report.items.first { $0.id == id }?.severity, .skipped, "\(id)")
            XCTAssertEqual(report.items.first { $0.id == id }?.detail, L10n(language: .zhHans).selfCheckSkipNoDestination)
        }
        XCTAssertEqual(unlockCalls, 0)
        XCTAssertEqual(report.skippedCount, 5)
        XCTAssertEqual(report.failedCount, 1)
        XCTAssertEqual(report.items.count, 7)
    }

    func testSelfCheckMissingVolumeUUID() async {
        var unlockCalls = 0
        var dependencies = fullPassDependencies(unlockCalls: { _ in unlockCalls += 1 })
        dependencies.volumeUUID = { _ in nil }
        dependencies.launchAtLoginEnabled = { false }
        dependencies.schedule = { _ in
            TimeMachine.Schedule(isAutomatic: false, interval: 3600, lastBackupDate: nil)
        }

        let report = await SelfCheck.run(dependencies: dependencies, language: .zhHans, now: Self.fixedDate)
        XCTAssertEqual(report.items.first { $0.id == .volumeUUID }?.severity, .failed)
        XCTAssertEqual(report.items.first { $0.id == .keychain }?.severity, .skipped)
        XCTAssertEqual(report.items.first { $0.id == .unlock }?.severity, .skipped)
        XCTAssertEqual(report.items.first { $0.id == .keychain }?.detail, L10n(language: .zhHans).selfCheckSkipNoUUID)
        XCTAssertEqual(report.items.first { $0.id == .launchAtLogin }?.severity, .warning)
        XCTAssertEqual(report.items.first { $0.id == .autoBackup }?.severity, .warning)
        XCTAssertEqual(unlockCalls, 0)
    }

    func testSelfCheckDiskNotConnectedSkipsKeychainAndUnlock() async {
        var unlockCalls = 0
        var dependencies = fullPassDependencies(unlockCalls: { _ in unlockCalls += 1 })
        dependencies.diskInfo = { _ in nil }

        let report = await SelfCheck.run(dependencies: dependencies, language: .zhHans, now: Self.fixedDate)
        let uuidItem = report.items.first { $0.id == .volumeUUID }
        XCTAssertEqual(uuidItem?.severity, .passed)
        XCTAssertEqual(uuidItem?.detail, L10n(language: .zhHans).selfCheckUUIDRecordedNotConnected)
        XCTAssertEqual(report.items.first { $0.id == .keychain }?.severity, .skipped)
        XCTAssertEqual(report.items.first { $0.id == .unlock }?.severity, .skipped)
        XCTAssertEqual(report.items.first { $0.id == .unlock }?.detail, L10n(language: .zhHans).selfCheckSkipNotConnected)
        XCTAssertEqual(unlockCalls, 0)
    }

    func testSelfCheckUnencryptedVolumeNeedsNoPassphrase() async {
        var unlockCalls = 0
        var dependencies = fullPassDependencies(unlockCalls: { _ in unlockCalls += 1 })
        dependencies.diskInfo = { _ in self.volume(encrypted: false, locked: false, mounted: false) }

        let report = await SelfCheck.run(dependencies: dependencies, language: .english, now: Self.fixedDate)
        let keychain = report.items.first { $0.id == .keychain }
        XCTAssertEqual(keychain?.severity, .passed)
        XCTAssertEqual(keychain?.detail, L10n(language: .english).selfCheckKeychainUnencrypted)
        let unlock = report.items.first { $0.id == .unlock }
        XCTAssertEqual(unlock?.severity, .skipped)
        XCTAssertEqual(unlock?.detail, L10n(language: .english).selfCheckSkipNotEncrypted)
        XCTAssertEqual(unlockCalls, 0)
    }

    func testSelfCheckEncryptedKeychainMissingSkipsUnlockTest() async {
        var unlockCalls = 0
        var dependencies = fullPassDependencies(unlockCalls: { _ in unlockCalls += 1 })
        dependencies.keychainLookup = { _, _ in .missing }

        let report = await SelfCheck.run(dependencies: dependencies, language: .zhHans, now: Self.fixedDate)
        XCTAssertEqual(report.items.first { $0.id == .keychain }?.severity, .failed)
        XCTAssertEqual(report.items.first { $0.id == .keychain }?.detail, L10n(language: .zhHans).selfCheckKeychainMissing)
        XCTAssertEqual(report.items.first { $0.id == .unlock }?.severity, .skipped)
        XCTAssertEqual(report.items.first { $0.id == .unlock }?.detail, L10n(language: .zhHans).selfCheckSkipNoPassphrase)
        XCTAssertEqual(unlockCalls, 0)
        XCTAssertTrue(report.hasKeychainFailure)

        dependencies.keychainLookup = { _, _ in .unreadable }
        let unreadableReport = await SelfCheck.run(dependencies: dependencies, language: .zhHans, now: Self.fixedDate)
        XCTAssertEqual(unreadableReport.items.first { $0.id == .keychain }?.detail, L10n(language: .zhHans).selfCheckKeychainUnreadable)
        XCTAssertTrue(unreadableReport.hasKeychainFailure)
    }

    func testSelfCheckBackupInProgressSkipsUnlockTest() async {
        var unlockCalls = 0
        var dependencies = fullPassDependencies(unlockCalls: { _ in unlockCalls += 1 })
        dependencies.isBackupInProgress = { true }

        let report = await SelfCheck.run(dependencies: dependencies, language: .zhHans, now: Self.fixedDate)
        let unlock = report.items.first { $0.id == .unlock }
        XCTAssertEqual(unlock?.severity, .skipped)
        XCTAssertEqual(unlock?.detail, L10n(language: .zhHans).selfCheckSkipBackupInProgress)
        XCTAssertEqual(unlockCalls, 0)
    }

    func testSelfCheckUnlockTestFailureIsReported() async {
        var unmountCalls = 0
        var dependencies = fullPassDependencies(unmountCalls: { _ in unmountCalls += 1 })
        dependencies.unlockTest = { _ in .unlockFailed }

        let report = await SelfCheck.run(dependencies: dependencies, language: .zhHans, now: Self.fixedDate)
        let unlock = report.items.first { $0.id == .unlock }
        XCTAssertEqual(unlock?.severity, .failed)
        XCTAssertTrue(unlock?.detail.contains(L10n(language: .zhHans).unlockFailureReason(.unlockFailed)) == true)
        XCTAssertEqual(unmountCalls, 0)

        // 沙箱拒绝的解锁测试失败也映射为可读原因
        dependencies.unlockTest = { _ in .sandboxDenied }
        let sandboxReport = await SelfCheck.run(dependencies: dependencies, language: .english, now: Self.fixedDate)
        let sandboxUnlock = sandboxReport.items.first { $0.id == .unlock }
        XCTAssertEqual(sandboxUnlock?.severity, .failed)
        XCTAssertTrue(sandboxUnlock?.detail.contains(L10n(language: .english).unlockFailureReason(.sandboxDenied)) == true)
    }

    func testSelfCheckMountedEncryptedVolumePassesUnlockWithoutTest() async {
        var unlockCalls = 0
        var unmountCalls = 0
        var dependencies = fullPassDependencies(
            unlockCalls: { _ in unlockCalls += 1 },
            unmountCalls: { _ in unmountCalls += 1 }
        )
        dependencies.diskInfo = { _ in self.volume(encrypted: true, locked: false, mounted: true) }

        let report = await SelfCheck.run(dependencies: dependencies, language: .zhHans, now: Self.fixedDate)
        let unlock = report.items.first { $0.id == .unlock }
        XCTAssertEqual(unlock?.severity, .passed)
        XCTAssertEqual(unlock?.detail, L10n(language: .zhHans).selfCheckUnlockPassedMounted)
        XCTAssertEqual(unlockCalls, 0)
        XCTAssertEqual(unmountCalls, 0)
    }

    func testSelfCheckWarningsForLaunchAtLoginAndAutoBackup() async {
        var dependencies = fullPassDependencies()
        dependencies.launchAtLoginEnabled = { false }
        dependencies.schedule = { _ in
            TimeMachine.Schedule(isAutomatic: false, interval: 3600, lastBackupDate: nil)
        }

        let report = await SelfCheck.run(dependencies: dependencies, language: .zhHans, now: Self.fixedDate)
        XCTAssertEqual(report.items.first { $0.id == .launchAtLogin }?.severity, .warning)
        XCTAssertEqual(report.items.first { $0.id == .launchAtLogin }?.detail, L10n(language: .zhHans).selfCheckLaunchDisabled)
        XCTAssertEqual(report.items.first { $0.id == .autoBackup }?.severity, .warning)
        XCTAssertEqual(report.items.first { $0.id == .autoBackup }?.detail, L10n(language: .zhHans).selfCheckAutoBackupDisabled)
        XCTAssertEqual(report.warningCount, 2)
        XCTAssertEqual(report.failedCount, 0)
        XCTAssertEqual(report.passedCount, 5)
        XCTAssertEqual(report.summary, "5 项通过 · 0 项需处理 · 2 项警告")
    }

    func testSelfCheckFDAUnknownIsWarning() async {
        var dependencies = fullPassDependencies()
        dependencies.fullDiskAccess = { .unknown }

        let report = await SelfCheck.run(dependencies: dependencies, language: .zhHans, now: Self.fixedDate)
        let fda = report.items.first { $0.id == .fda }
        XCTAssertEqual(fda?.severity, .warning)
        XCTAssertEqual(fda?.detail, L10n(language: .zhHans).selfCheckFDADetail(.unknown))
    }

    func testSelfCheckSummaryIncludesSkippedCount() {
        let zh = L10n(language: .zhHans)
        let en = L10n(language: .english)
        XCTAssertEqual(zh.selfCheckSummary(passed: 2, failed: 1, warning: 1, skipped: 2), "2 项通过 · 1 项需处理 · 1 项警告 · 2 项跳过")
        XCTAssertEqual(en.selfCheckSummary(passed: 2, failed: 1, warning: 1, skipped: 0), "2 passed · 1 need attention · 1 warning")
        XCTAssertEqual(en.selfCheckSummary(passed: 2, failed: 0, warning: 2, skipped: 1), "2 passed · 0 need attention · 2 warnings · 1 skipped")
    }
}
