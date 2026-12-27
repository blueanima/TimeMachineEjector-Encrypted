//
//  SelfCheck.swift
//  TimeMachineEjector Encrypted
//
//  首次配置自检的纯逻辑：依赖全部可注入，不直接触碰真实磁盘/钥匙串/偏好。
//

import Foundation

struct SelfCheckDependencies {
    var fullDiskAccess: () async -> FullDiskAccessStatus = { .unknown }
    var currentDestination: () async -> TimeMachine.Destination? = { nil }
    var volumeUUID: (String) -> String? = { _ in nil }
    var diskInfo: (String) async -> Disk.Info? = { _ in nil }
    var keychainLookup: (String, String?) async -> KeychainLookup = { _, _ in .missing }
    var unlockTest: (String) async -> DiskMountFailure? = { _ in .mountFailed }
    var unmountTest: (String) async -> Bool = { _ in false }
    var isBackupInProgress: () async -> Bool = { false }
    var schedule: (String) -> TimeMachine.Schedule = { _ in
        TimeMachine.Schedule(isAutomatic: false, interval: TimeMachine.Schedule.defaultInterval, lastBackupDate: nil)
    }
    var launchAtLoginEnabled: () -> Bool = { false }

    /// 真实环境依赖：AppDelegate 注入当前备份状态，其余直接读系统。
    static func live(isBackupInProgress: @escaping () async -> Bool) -> SelfCheckDependencies {
        SelfCheckDependencies(
            fullDiskAccess: { FullDiskAccess.status() },
            currentDestination: { await TimeMachine.currentDestination() },
            volumeUUID: { id in Settings.volumeUUIDs[id] },
            diskInfo: { target in await Disk.info(for: target) },
            keychainLookup: { uuid, name in await EncryptedVolumeKeychain.lookup(for: uuid, volumeName: name) },
            unlockTest: { uuid in await Disk.mountResult(uuid) },
            unmountTest: { uuid in
                // 自检解锁成功后恢复原状：按物理整盘卸载
                guard let info = await Disk.info(for: uuid) else { return false }
                let wholeDisk = await Disk.physicalWholeDisk(of: info)
                return await Disk.unmountDisk(wholeDisk)
            },
            isBackupInProgress: isBackupInProgress,
            schedule: { id in TimeMachine.schedule(for: id) },
            launchAtLoginEnabled: { Settings.isLaunchAtLoginEnabled }
        )
    }
}

struct SelfCheckItem: Equatable {
    enum ID: String, Equatable, CaseIterable {
        case fda
        case destination
        case volumeUUID
        case keychain
        case unlock
        case launchAtLogin
        case autoBackup
    }

    enum Severity: String, Equatable {
        case passed
        case failed
        case warning
        case skipped
    }

    let id: ID
    let severity: Severity
    let title: String
    let detail: String
}

struct SelfCheckReport: Equatable {
    let language: ResolvedLanguage
    let generatedAt: Date
    let items: [SelfCheckItem]

    var passedCount: Int { items.filter { $0.severity == .passed }.count }
    var failedCount: Int { items.filter { $0.severity == .failed }.count }
    var warningCount: Int { items.filter { $0.severity == .warning }.count }
    var skippedCount: Int { items.filter { $0.severity == .skipped }.count }

    var summary: String {
        L10n(language: language).selfCheckSummary(
            passed: passedCount,
            failed: failedCount,
            warning: warningCount,
            skipped: skippedCount
        )
    }

    /// 是否存在钥匙串相关的失败项（决定是否显示「输入卷密码…」按钮）。
    var hasKeychainFailure: Bool {
        items.contains { $0.id == .keychain && $0.severity == .failed }
    }
}

enum SelfCheck {
    static func run(
        dependencies: SelfCheckDependencies,
        language: ResolvedLanguage = L10n.currentLanguage,
        now: Date = .now
    ) async -> SelfCheckReport {
        let l10n = L10n(language: language)
        var items: [SelfCheckItem] = []

        func add(_ id: SelfCheckItem.ID, _ severity: SelfCheckItem.Severity, _ detail: String) {
            items.append(SelfCheckItem(
                id: id,
                severity: severity,
                title: l10n.selfCheckItemTitle(id),
                detail: detail
            ))
        }

        func addLaunchAndAuto(for destination: TimeMachine.Destination) {
            if dependencies.launchAtLoginEnabled() {
                add(.launchAtLogin, .passed, l10n.selfCheckLaunchEnabled)
            } else {
                add(.launchAtLogin, .warning, l10n.selfCheckLaunchDisabled)
            }
            let schedule = dependencies.schedule(destination.id)
            if schedule.isAutomatic {
                add(.autoBackup, .passed, l10n.selfCheckAutoBackupEnabled)
            } else {
                add(.autoBackup, .warning, l10n.selfCheckAutoBackupDisabled)
            }
        }

        // 1. 完全磁盘访问权限
        let fda = await dependencies.fullDiskAccess()
        switch fda {
        case .granted:
            add(.fda, .passed, l10n.selfCheckFDADetail(.granted))
        case .denied:
            add(.fda, .failed, l10n.selfCheckFDADetail(.denied))
        case .unknown:
            add(.fda, .warning, l10n.selfCheckFDADetail(.unknown))
        }

        // 2. 备份目的地
        let destination = await dependencies.currentDestination()
        guard let destination else {
            add(.destination, .failed, l10n.selfCheckDestinationMissing)
            add(.volumeUUID, .skipped, l10n.selfCheckSkipNoDestination)
            add(.keychain, .skipped, l10n.selfCheckSkipNoDestination)
            add(.unlock, .skipped, l10n.selfCheckSkipNoDestination)
            add(.launchAtLogin, .skipped, l10n.selfCheckSkipNoDestination)
            add(.autoBackup, .skipped, l10n.selfCheckSkipNoDestination)
            return SelfCheckReport(language: language, generatedAt: now, items: items)
        }
        add(.destination, .passed, l10n.selfCheckDestinationConfigured(name: destination.name))

        let backupBusy = await dependencies.isBackupInProgress()

        // 3. 卷 UUID 已记录
        guard let uuid = dependencies.volumeUUID(destination.id), !uuid.isEmpty else {
            add(.volumeUUID, .failed, l10n.selfCheckUUIDNotRecorded)
            add(.keychain, .skipped, l10n.selfCheckSkipNoUUID)
            add(.unlock, .skipped, l10n.selfCheckSkipNoUUID)
            addLaunchAndAuto(for: destination)
            return SelfCheckReport(language: language, generatedAt: now, items: items)
        }

        guard let volume = await dependencies.diskInfo(uuid) else {
            add(.volumeUUID, .passed, l10n.selfCheckUUIDRecordedNotConnected)
            add(.keychain, .skipped, l10n.selfCheckSkipNotConnected)
            add(.unlock, .skipped, l10n.selfCheckSkipNotConnected)
            addLaunchAndAuto(for: destination)
            return SelfCheckReport(language: language, generatedAt: now, items: items)
        }
        add(.volumeUUID, .passed, l10n.selfCheckUUIDRecorded)

        let isEncrypted = volume.fileVault == true || volume.encryption == true

        // 4. 钥匙串密码
        var keychainFound = false
        if !isEncrypted {
            add(.keychain, .passed, l10n.selfCheckKeychainUnencrypted)
        } else {
            switch await dependencies.keychainLookup(uuid, volume.volumeName) {
            case .found(let data):
                keychainFound = !data.isEmpty
                add(.keychain, .passed, l10n.selfCheckKeychainFound)
            case .missing:
                add(.keychain, .failed, l10n.selfCheckKeychainMissing)
            case .unreadable:
                add(.keychain, .failed, l10n.selfCheckKeychainUnreadable)
            }
        }

        // 5. 解锁并挂载测试（仅在真正需要解锁时执行）
        if !isEncrypted {
            add(.unlock, .skipped, l10n.selfCheckSkipNotEncrypted)
        } else if backupBusy {
            add(.unlock, .skipped, l10n.selfCheckSkipBackupInProgress)
        } else if fda == .denied {
            add(.unlock, .skipped, l10n.selfCheckSkipFullDiskAccess)
        } else if volume.isMounted {
            add(.unlock, .passed, l10n.selfCheckUnlockPassedMounted)
        } else if !keychainFound {
            add(.unlock, .skipped, l10n.selfCheckSkipNoPassphrase)
        } else if !volume.isEncryptedLocked {
            add(.unlock, .skipped, l10n.selfCheckSkipNotLocked)
        } else {
            let failure = await dependencies.unlockTest(uuid)
            if let failure {
                add(.unlock, .failed, l10n.selfCheckUnlockFailed(detail: l10n.unlockFailureReason(failure)))
            } else {
                add(.unlock, .passed, l10n.selfCheckUnlockPassed)
                // 测试前卷未挂载，成功后立即恢复卸载，避免改变现场
                let restored = await dependencies.unmountTest(uuid)
                AppLogger.notice("Self-check unlock test finished; restore unmount \(restored ? "succeeded" : "failed")")
            }
        }

        // 6 & 7. 登录时启动 / 自动备份
        addLaunchAndAuto(for: destination)

        return SelfCheckReport(language: language, generatedAt: now, items: items)
    }
}
