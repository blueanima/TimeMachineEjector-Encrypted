//
//  Settings.swift
//  TimeMachineEjector Encrypted
//
//  Created by Wataru Nagasawa on 2021/10/12.
//

import Foundation
import os
import ServiceManagement

enum Settings {
    /// 上游 dev.wata.TimeMachineEjector 的偏好域，用于一次性迁移已缓存的卷 UUID。
    static let legacyDomain = "dev.wata.TimeMachineEjector"

    static var isDisabled: Bool {
        get {
            UserDefaults.standard.bool(forKey: .isDisabled)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: .isDisabled)
        }
    }

    /// 卸载中或重启后仍需按宛先 ID 找到卷 UUID，因此把挂载时取得的 UUID 缓存下来。
    /// bundle id 改为 com.blueanima.TimeMachineEjectorEncrypted 后，首次运行时从上游域一次性迁移。
    static var volumeUUIDs: [String: String] {
        get {
            volumeUUIDs(from: .standard)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: .volumeUUIDs)
        }
    }

    /// `defaults` 与 `legacyVolumeUUIDs` 可接受注入，便于单元测试在不触碰真实偏好域的前提下覆盖迁移分支。
    static func volumeUUIDs(
        from defaults: UserDefaults = .standard,
        legacyDomain: String = Settings.legacyDomain,
        legacyVolumeUUIDs: (() -> [String: String]?)? = nil
    ) -> [String: String] {
        let current = defaults.dictionary(forKey: .volumeUUIDs) as? [String: String] ?? [:]
        if !current.isEmpty {
            return current
        }
        guard !defaults.bool(forKey: .didMigrateLegacyVolumeUUIDs) else {
            return [:]
        }
        defaults.set(true, forKey: .didMigrateLegacyVolumeUUIDs)
        let legacy = legacyVolumeUUIDs?() ?? (defaults.persistentDomain(forName: legacyDomain)?[String.volumeUUIDs] as? [String: String])
        guard let legacy, !legacy.isEmpty else {
            return [:]
        }
        defaults.set(legacy, forKey: .volumeUUIDs)
        // 只记录迁移条目数，不记录卷 UUID 或任何钥匙串/密码信息。
        AppLogger.notice("Migrated \(legacy.count) volume UUID mapping(s) from previous bundle id")
        return legacy
    }

    static var isLaunchAtLoginEnabled: Bool {
        get {
            SMAppService.mainApp.status == .enabled
        }
        set {
            do {
                if newValue {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                Logger.app.error("Failed to update login item: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// 应用内语言设置，默认跟随系统。
    static var appLanguage: AppLanguage {
        get {
            AppLanguage.stored(in: .standard)
        }
        set {
            AppLanguage.store(newValue, in: .standard)
        }
    }

    /// 权限引导窗口的「不再自动提示」。
    static var suppressFullDiskAccessPrompt: Bool {
        get {
            suppressFullDiskAccessPrompt(in: .standard)
        }
        set {
            setSuppressFullDiskAccessPrompt(newValue, in: .standard)
        }
    }

    /// `defaults` 可注入，便于单元测试使用独立 suite，不污染真实偏好域。
    static func suppressFullDiskAccessPrompt(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: .suppressFullDiskAccessPrompt)
    }

    static func setSuppressFullDiskAccessPrompt(_ value: Bool, in defaults: UserDefaults) {
        defaults.set(value, forKey: .suppressFullDiskAccessPrompt)
    }

    // MARK: - v1.2 新增偏好

    /// 上次失败记录（JSON Data），仅含失败类别、时间与不敏感补充信息。
    static var lastFailure: BackupFailure? {
        get {
            lastFailure(in: .standard)
        }
        set {
            setLastFailure(newValue, in: .standard)
        }
    }

    static func lastFailure(in defaults: UserDefaults) -> BackupFailure? {
        guard let data = defaults.data(forKey: .lastFailure) else {
            return nil
        }
        return try? JSONDecoder().decode(BackupFailure.self, from: data)
    }

    static func setLastFailure(_ failure: BackupFailure?, in defaults: UserDefaults) {
        guard let failure else {
            defaults.removeObject(forKey: .lastFailure)
            return
        }
        if let data = try? JSONEncoder().encode(failure) {
            defaults.set(data, forKey: .lastFailure)
        }
    }

    /// 系统通知开关，默认开启（未设置时为 true）。
    static var notificationsEnabled: Bool {
        get {
            notificationsEnabled(in: .standard)
        }
        set {
            setNotificationsEnabled(newValue, in: .standard)
        }
    }

    static func notificationsEnabled(in defaults: UserDefaults) -> Bool {
        guard defaults.object(forKey: .notificationsEnabled) != nil else {
            return true
        }
        return defaults.bool(forKey: .notificationsEnabled)
    }

    static func setNotificationsEnabled(_ value: Bool, in defaults: UserDefaults) {
        defaults.set(value, forKey: .notificationsEnabled)
    }

    /// 备份完成后保持挂载（不自动卸载），默认关闭。
    static var keepMountedAfterBackup: Bool {
        get {
            keepMountedAfterBackup(in: .standard)
        }
        set {
            setKeepMountedAfterBackup(newValue, in: .standard)
        }
    }

    static func keepMountedAfterBackup(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: .keepMountedAfterBackup)
    }

    static func setKeepMountedAfterBackup(_ value: Bool, in defaults: UserDefaults) {
        defaults.set(value, forKey: .keepMountedAfterBackup)
    }

    /// 启动时检查更新（opt-in），默认关闭。
    static var checkForUpdatesOnLaunch: Bool {
        get {
            checkForUpdatesOnLaunch(in: .standard)
        }
        set {
            setCheckForUpdatesOnLaunch(newValue, in: .standard)
        }
    }

    static func checkForUpdatesOnLaunch(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: .checkForUpdatesOnLaunch)
    }

    static func setCheckForUpdatesOnLaunch(_ value: Bool, in defaults: UserDefaults) {
        defaults.set(value, forKey: .checkForUpdatesOnLaunch)
    }

    /// 上次发送备份超期通知的时刻（每天最多一次）。
    static var lastStaleNotificationDate: Date? {
        get {
            lastStaleNotificationDate(in: .standard)
        }
        set {
            setLastStaleNotificationDate(newValue, in: .standard)
        }
    }

    static func lastStaleNotificationDate(in defaults: UserDefaults) -> Date? {
        guard defaults.object(forKey: .lastStaleNotificationDate) != nil else {
            return nil
        }
        let timestamp = defaults.double(forKey: .lastStaleNotificationDate)
        return timestamp > 0 ? Date(timeIntervalSince1970: timestamp) : nil
    }

    static func setLastStaleNotificationDate(_ date: Date?, in defaults: UserDefaults) {
        guard let date else {
            defaults.removeObject(forKey: .lastStaleNotificationDate)
            return
        }
        defaults.set(date.timeIntervalSince1970, forKey: .lastStaleNotificationDate)
    }
}

fileprivate extension String {
    static let isDisabled = "isDisabled"
    static let volumeUUIDs = "volumeUUIDs"
    static let didMigrateLegacyVolumeUUIDs = "didMigrateLegacyVolumeUUIDs"
    static let suppressFullDiskAccessPrompt = "suppressFullDiskAccessPrompt"
    static let lastFailure = "lastFailure"
    static let notificationsEnabled = "notificationsEnabled"
    static let keepMountedAfterBackup = "keepMountedAfterBackup"
    static let checkForUpdatesOnLaunch = "checkForUpdatesOnLaunch"
    static let lastStaleNotificationDate = "lastStaleNotificationDate"
}
