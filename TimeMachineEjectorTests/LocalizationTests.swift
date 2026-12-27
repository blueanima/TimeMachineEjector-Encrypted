//
//  LocalizationTests.swift
//  TimeMachineEjectorTests
//
//  应用内中英文切换的文案、语言解析与偏好持久化，以及完全磁盘访问权限的三态判定。
//

import Foundation
import XCTest
@testable import TimeMachineEjector

final class LocalizationTests: XCTestCase {
    private let destination = TimeMachine.Destination(
        id: "11111111-2222-3333-4444-555555555555",
        name: "DATA",
        mountPoint: "/Volumes/DATA",
        lastDestination: 1
    )
    private let uuid = "321747EB-A237-41A1-9454-741905ECC5D6"
    private let idle = TimeMachine.Status(isRunning: false, percent: -1)
    private let running = TimeMachine.Status(isRunning: true, percent: 0.49)

    private var mounted: Disk.Info {
        Disk.Info(parentWholeDisk: "disk5", volumeUUID: uuid, mountPoint: "/Volumes/DATA", physicalStores: nil)
    }

    private var unmounted: Disk.Info {
        Disk.Info(parentWholeDisk: "disk5", volumeUUID: uuid, mountPoint: "", physicalStores: nil)
    }

    // MARK: - 状态文案

    /// 全部 7 种状态的中英文案（卷名统一为 DATA）。
    private func statusTitles() -> [(status: BackupDiskStatus, chinese: String, english: String)] {
        [
            (.noDestination, "无备份磁盘", "No Backup Disk"),
            (
                BackupDiskStatus(destination: destination, status: idle, volume: unmounted, didFailToEject: false, isStartingBackup: true),
                "DATA：正在启动备份…",
                "DATA: Starting Backup…"
            ),
            (
                BackupDiskStatus(destination: destination, status: running, volume: mounted, didFailToEject: false),
                "DATA：正在备份… 49%",
                "DATA: Backing Up… 49%"
            ),
            (
                BackupDiskStatus(destination: destination, status: idle, volume: mounted, didFailToEject: false),
                "DATA：已挂载",
                "DATA: Mounted"
            ),
            (
                BackupDiskStatus(destination: destination, status: idle, volume: unmounted, didFailToEject: false),
                "DATA：已卸载（可安全拔出）",
                "DATA: Ejected (Safe to Remove)"
            ),
            (
                BackupDiskStatus(destination: destination, status: idle, volume: mounted, didFailToEject: true),
                "DATA：卸载失败",
                "DATA: Eject Failed"
            ),
            (
                BackupDiskStatus(destination: destination, status: idle, volume: nil, didFailToEject: false),
                "DATA：未连接",
                "DATA: Not Connected"
            ),
        ]
    }

    func testStatusTitlesInChinese() {
        for entry in statusTitles() {
            let name = entry.status == .noDestination ? nil : "DATA"
            XCTAssertEqual(entry.status.title(destinationName: name, language: .zhHans), entry.chinese)
        }
    }

    func testStatusTitlesInEnglish() {
        for entry in statusTitles() {
            let name = entry.status == .noDestination ? nil : "DATA"
            XCTAssertEqual(entry.status.title(destinationName: name, language: .english), entry.english)
        }
    }

    /// 中文用全角冒号拼接，英文用半角冒号加空格。
    func testTitleColonFollowsLanguage() {
        let status = BackupDiskStatus(destination: destination, status: idle, volume: mounted, didFailToEject: false)
        XCTAssertEqual(status.title(destinationName: "DATA", language: .zhHans), "DATA：已挂载")
        XCTAssertEqual(status.title(destinationName: "DATA", language: .english), "DATA: Mounted")
        XCTAssertTrue(status.title(destinationName: "DATA", language: .zhHans).contains("："))
        XCTAssertFalse(status.title(destinationName: "DATA", language: .zhHans).contains(": "))
        XCTAssertTrue(status.title(destinationName: "DATA", language: .english).contains(": "))
    }

    /// 状态栏图标无障碍描述跟随语言，应用名不翻译。
    func testAccessibilityDescriptionFollowsLanguage() {
        let chinese = L10n(language: .zhHans)
        XCTAssertEqual(
            chinese.statusAccessibilityDescription(appName: "TimeMachineEjector Encrypted", status: chinese.mounted),
            "TimeMachineEjector Encrypted：已挂载"
        )
        let english = L10n(language: .english)
        XCTAssertEqual(
            english.statusAccessibilityDescription(appName: "TimeMachineEjector Encrypted", status: english.mounted),
            "TimeMachineEjector Encrypted: Mounted"
        )
    }

    // MARK: - 最近备份

    func testLatestBackupTitleUsesLanguageLocale() {
        let utc = TimeZone(identifier: "UTC")!
        let date = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(
            BackupDiskStatus.latestBackupTitle(date, language: .zhHans, timeZone: utc),
            "最近备份：1970年1月12日 13:46"
        )
        XCTAssertEqual(
            BackupDiskStatus.latestBackupTitle(date, language: .english, timeZone: utc),
            "Latest backup: Jan 12, 1970 at 1:46\u{202F}PM"
        )
        // 相对表述（今日）也跟随语言
        XCTAssertTrue(BackupDiskStatus.latestBackupTitle(.now, language: .zhHans).hasPrefix("最近备份：今天"))
        XCTAssertTrue(BackupDiskStatus.latestBackupTitle(.now, language: .english).hasPrefix("Latest backup: Today"))
    }

    // MARK: - 加密卷状态

    func testEncryptionStatusTitlesInBothLanguages() {
        let locked = Disk.Info(
            parentWholeDisk: "disk5",
            volumeUUID: uuid,
            mountPoint: "",
            physicalStores: nil,
            volumeName: "DATA",
            fileVault: true,
            encryption: true,
            locked: true
        )
        let unlocked = Disk.Info(
            parentWholeDisk: "disk5",
            volumeUUID: uuid,
            mountPoint: "/Volumes/DATA",
            physicalStores: nil,
            volumeName: "DATA",
            fileVault: true,
            encryption: true,
            locked: false
        )
        XCTAssertEqual(BackupDiskStatus.encryptionStatusTitle(for: locked, language: .zhHans), "DATA：已加密 · 已锁定")
        XCTAssertEqual(BackupDiskStatus.encryptionStatusTitle(for: locked, language: .english), "DATA: Encrypted · Locked")
        XCTAssertEqual(BackupDiskStatus.encryptionStatusTitle(for: unlocked, language: .zhHans), "DATA：已加密 · 已解锁")
        XCTAssertEqual(BackupDiskStatus.encryptionStatusTitle(for: unlocked, language: .english), "DATA: Encrypted · Unlocked")

        // 卷名缺失时回退到语言对应的占位名
        let anonymous = Disk.Info(
            parentWholeDisk: "disk5",
            volumeUUID: nil,
            mountPoint: "",
            physicalStores: nil,
            volumeName: nil,
            fileVault: true,
            encryption: nil,
            locked: true
        )
        XCTAssertEqual(BackupDiskStatus.encryptionStatusTitle(for: anonymous, language: .zhHans), "备份卷：已加密 · 已锁定")
        XCTAssertEqual(BackupDiskStatus.encryptionStatusTitle(for: anonymous, language: .english), "Backup Volume: Encrypted · Locked")
    }

    // MARK: - 菜单文案

    func testMenuStringsInBothLanguages() {
        let chinese = L10n(language: .zhHans)
        XCTAssertEqual(chinese.disableAutoEject, "禁用自动卸载")
        XCTAssertEqual(chinese.backUpNow, "立即备份")
        XCTAssertEqual(chinese.unlockAndMountVolume, "解锁并挂载备份卷")
        XCTAssertEqual(chinese.launchAtLogin, "登录时启动")
        XCTAssertEqual(chinese.languageMenu, "语言")
        XCTAssertEqual(chinese.about(appName: "TimeMachineEjector Encrypted", version: "1.1.0"), "关于 TimeMachineEjector Encrypted 1.1.0")
        XCTAssertEqual(chinese.quit(appName: "TimeMachineEjector Encrypted"), "退出 TimeMachineEjector Encrypted")
        XCTAssertEqual(chinese.languageOption(.system), "跟随系统")
        XCTAssertEqual(chinese.languageOption(.simplifiedChinese), "简体中文")
        XCTAssertEqual(chinese.languageOption(.english), "English")
        XCTAssertEqual(chinese.permissionsMenuItem, "权限检查…")
        XCTAssertEqual(chinese.permissionsMenuItemDenied, "权限检查…（未授权）")

        let english = L10n(language: .english)
        XCTAssertEqual(english.disableAutoEject, "Disable Auto Eject")
        XCTAssertEqual(english.backUpNow, "Back Up Now")
        XCTAssertEqual(english.unlockAndMountVolume, "Unlock and Mount Backup Volume")
        XCTAssertEqual(english.launchAtLogin, "Launch at Login")
        XCTAssertEqual(english.languageMenu, "Language")
        XCTAssertEqual(english.about(appName: "TimeMachineEjector Encrypted", version: "1.1.0"), "About TimeMachineEjector Encrypted 1.1.0")
        XCTAssertEqual(english.quit(appName: "TimeMachineEjector Encrypted"), "Quit TimeMachineEjector Encrypted")
        XCTAssertEqual(english.languageOption(.system), "Follow System")
        // 语言自称不随界面语言变化
        XCTAssertEqual(english.languageOption(.simplifiedChinese), "简体中文")
        XCTAssertEqual(english.languageOption(.english), "English")
        XCTAssertEqual(english.permissionsMenuItem, "Permissions…")
        XCTAssertEqual(english.permissionsMenuItemDenied, "Permissions… (Not Granted)")
    }

    func testPermissionWindowStringsInBothLanguages() {
        let chinese = L10n(language: .zhHans)
        XCTAssertEqual(chinese.permissionWindowTitle, "完全磁盘访问权限")
        XCTAssertEqual(chinese.permissionStatusText(.granted), "当前状态：已授权")
        XCTAssertEqual(chinese.permissionStatusText(.denied), "当前状态：未授权")
        XCTAssertEqual(chinese.permissionStatusText(.unknown), "当前状态：未知（无法检测）")
        XCTAssertEqual(chinese.openSystemSettings, "打开系统设置")
        XCTAssertEqual(chinese.recheckPermission, "重新检测")
        XCTAssertEqual(chinese.laterButton, "稍后")
        XCTAssertEqual(chinese.closeButton, "关闭")
        XCTAssertEqual(chinese.suppressPermissionPrompt, "不再自动提示")
        XCTAssertEqual(chinese.permissionSteps.count, 3)

        let english = L10n(language: .english)
        XCTAssertEqual(english.permissionWindowTitle, "Full Disk Access")
        XCTAssertEqual(english.permissionStatusText(.granted), "Status: Granted")
        XCTAssertEqual(english.permissionStatusText(.denied), "Status: Not Granted")
        XCTAssertEqual(english.permissionStatusText(.unknown), "Status: Unknown (Could Not Detect)")
        XCTAssertEqual(english.openSystemSettings, "Open System Settings")
        XCTAssertEqual(english.recheckPermission, "Check Again")
        XCTAssertEqual(english.laterButton, "Later")
        XCTAssertEqual(english.closeButton, "Close")
        XCTAssertEqual(english.suppressPermissionPrompt, "Don't Ask Again")
        XCTAssertEqual(english.permissionSteps.count, 3)

        // 说明文字两种语言都必须非空且不相同
        XCTAssertFalse(chinese.permissionExplanation.isEmpty)
        XCTAssertFalse(english.permissionExplanation.isEmpty)
        XCTAssertNotEqual(chinese.permissionExplanation, english.permissionExplanation)
        for (zhStep, enStep) in zip(chinese.permissionSteps, english.permissionSteps) {
            XCTAssertFalse(zhStep.isEmpty)
            XCTAssertFalse(enStep.isEmpty)
            XCTAssertNotEqual(zhStep, enStep)
        }
    }

    // MARK: - 语言解析

    func testSystemLanguageFollowsPreferredLanguages() {
        XCTAssertEqual(AppLanguage.resolve(.system, preferredLanguages: ["zh-Hans-CN"]), .zhHans)
        XCTAssertEqual(AppLanguage.resolve(.system, preferredLanguages: ["zh-Hans-001", "en-001"]), .zhHans)
        XCTAssertEqual(AppLanguage.resolve(.system, preferredLanguages: ["zh-Hant-TW"]), .zhHans)
        XCTAssertEqual(AppLanguage.resolve(.system, preferredLanguages: ["zh"]), .zhHans)
        XCTAssertEqual(AppLanguage.resolve(.system, preferredLanguages: ["en-US"]), .english)
        XCTAssertEqual(AppLanguage.resolve(.system, preferredLanguages: ["ja-JP"]), .english)
        // 首选语言列表为空时按英文处理
        XCTAssertEqual(AppLanguage.resolve(.system, preferredLanguages: []), .english)
    }

    func testExplicitLanguageOverridesSystem() {
        XCTAssertEqual(AppLanguage.resolve(.simplifiedChinese, preferredLanguages: ["en-US"]), .zhHans)
        XCTAssertEqual(AppLanguage.resolve(.english, preferredLanguages: ["zh-Hans-CN"]), .english)
    }

    func testUnknownStoredValueFallsBackToSystem() {
        XCTAssertEqual(AppLanguage.from(storedValue: nil), .system)
        XCTAssertEqual(AppLanguage.from(storedValue: ""), .system)
        XCTAssertEqual(AppLanguage.from(storedValue: "fr"), .system)
        XCTAssertEqual(AppLanguage.from(storedValue: "zh_CN"), .system)
        XCTAssertEqual(AppLanguage.from(storedValue: "zh-Hans"), .simplifiedChinese)
        XCTAssertEqual(AppLanguage.from(storedValue: "en"), .english)
        XCTAssertEqual(AppLanguage.from(storedValue: "system"), .system)
    }

    // MARK: - 偏好持久化（独立 suite，不触碰真实偏好）

    func testLanguagePersistenceInIsolatedDefaults() {
        let suiteName = "com.blueanima.TMELanguageTests.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            XCTFail("无法创建隔离 UserDefaults")
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }

        // 未设置时默认跟随系统
        XCTAssertEqual(AppLanguage.stored(in: suite), .system)

        AppLanguage.store(.english, in: suite)
        XCTAssertEqual(AppLanguage.stored(in: suite), .english)

        AppLanguage.store(.simplifiedChinese, in: suite)
        XCTAssertEqual(AppLanguage.stored(in: suite), .simplifiedChinese)

        // 存储值被外部写坏时回退到跟随系统
        suite.set("klingon", forKey: AppLanguage.defaultsKey)
        XCTAssertEqual(AppLanguage.stored(in: suite), .system)
    }

    func testSuppressPermissionPromptPersistence() {
        let suiteName = "com.blueanima.TMESuppressPromptTests.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            XCTFail("无法创建隔离 UserDefaults")
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }

        XCTAssertFalse(Settings.suppressFullDiskAccessPrompt(in: suite))
        Settings.setSuppressFullDiskAccessPrompt(true, in: suite)
        XCTAssertTrue(Settings.suppressFullDiskAccessPrompt(in: suite))
        Settings.setSuppressFullDiskAccessPrompt(false, in: suite)
        XCTAssertFalse(Settings.suppressFullDiskAccessPrompt(in: suite))
    }

    // MARK: - 完全磁盘访问权限三态判定

    func testFullDiskAccessStatusFromInjectedProbe() {
        // 受保护文件可读 → 已授权
        XCTAssertEqual(FullDiskAccess.status { _ in 0 }, .granted)
        // EPERM / EACCES → 未授权
        XCTAssertEqual(FullDiskAccess.status { _ in EPERM }, .denied)
        XCTAssertEqual(FullDiskAccess.status { _ in EACCES }, .denied)
        // 文件不存在等无法判断的情况 → 未知（保守，不弹窗）
        XCTAssertEqual(FullDiskAccess.status { _ in ENOENT }, .unknown)
        XCTAssertEqual(FullDiskAccess.status { _ in EIO }, .unknown)
    }

    func testFullDiskAccessProbeCoversProtectedPaths() {
        var probed: [String] = []
        let status = FullDiskAccess.status { path in
            probed.append(path)
            return EPERM
        }
        XCTAssertEqual(status, .denied)
        // 逐个探测，且每个都受 TCC 保护（绝对路径）
        XCTAssertEqual(probed, FullDiskAccess.protectedPaths)
        XCTAssertFalse(probed.isEmpty)
        XCTAssertTrue(probed.allSatisfy { $0.hasPrefix("/") })
        XCTAssertTrue(probed.contains { $0.hasSuffix("Library/Application Support/com.apple.TCC/TCC.db") })
        XCTAssertTrue(probed.contains { $0.hasPrefix(NSHomeDirectory()) })
    }

    func testFullDiskAccessGrantedWhenAnyProtectedPathIsReadable() {
        let readable = FullDiskAccess.protectedPaths[1]
        XCTAssertEqual(FullDiskAccess.status { path in path == readable ? 0 : EPERM }, .granted)
    }

    func testFullDiskAccessUnknownWhenAllPathsMissing() {
        // 所有路径都探测不到（系统版本差异）→ 未知，不弹窗
        XCTAssertEqual(FullDiskAccess.status { _ in ENOENT }, .unknown)
        // 只有明确被拒才算未授权
        XCTAssertEqual(FullDiskAccess.status { $0.hasSuffix("chat.db") ? EPERM : ENOENT }, .denied)
    }

    func testUnknownStatusHasDistinctLogNames() {
        let names = [FullDiskAccessStatus.granted, .denied, .unknown].map(\.logName)
        XCTAssertEqual(names, ["granted", "denied", "unknown"])
        XCTAssertEqual(Set(names).count, 3)
    }

    // MARK: - 沙箱拒绝错误识别与系统设置链接

    func testPermissionDeniedErrorDetection() {
        let sandboxError = "This operation is restricted by Sandbox (-69464)"
        XCTAssertTrue(FullDiskAccess.isPermissionDeniedError(sandboxError))
        XCTAssertTrue(FullDiskAccess.isPermissionDeniedError("error -69464"))
        XCTAssertTrue(FullDiskAccess.isPermissionDeniedError("Operation RESTRICTED BY SANDBOX"))
        // 密码错误或其它错误不应被误判为缺权限
        XCTAssertFalse(FullDiskAccess.isPermissionDeniedError("Passphrase incorrect or user does not exist"))
        XCTAssertFalse(FullDiskAccess.isPermissionDeniedError(""))
    }

    func testSystemSettingsLinkPointsToFullDiskAccess() {
        let urls = SystemSettingsLink.fullDiskAccessURLs
        XCTAssertFalse(urls.isEmpty)
        XCTAssertTrue(urls.allSatisfy { $0.contains("Privacy_AllFiles") })
        XCTAssertTrue(urls.first?.hasPrefix("x-apple.systempreferences:") == true)
        // 新系统（Ventura 及以上）优先，其次旧系统回退
        XCTAssertEqual(urls.count, 2)
    }
}
