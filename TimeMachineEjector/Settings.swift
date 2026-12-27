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
}

fileprivate extension String {
    static let isDisabled = "isDisabled"
    static let volumeUUIDs = "volumeUUIDs"
    static let didMigrateLegacyVolumeUUIDs = "didMigrateLegacyVolumeUUIDs"
    static let suppressFullDiskAccessPrompt = "suppressFullDiskAccessPrompt"
}
