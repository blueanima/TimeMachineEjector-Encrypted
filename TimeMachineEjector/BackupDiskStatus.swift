//
//  BackupDiskStatus.swift
//  TimeMachineEjector Encrypted
//

import Foundation

enum BackupDiskStatus: Equatable {
    case noDestination
    case startingBackup
    case backingUp(progress: Int)
    case connected
    case ejected
    case ejectFailed
    case notConnected

    /// `volume` は宛先のボリュームの diskutil info。ディスクが見つからなければ nil。
    /// `isStartingBackup` は立即备份或定时备份开始后、backupd 进入 Running 之前的等待阶段。
    /// `lastProgress` 是上一次显示的进度；准备中和清理阶段 backupd 不报进度，保持上一次的值。
    init(destination: TimeMachine.Destination?, status: TimeMachine.Status?, volume: Disk.Info?, didFailToEject: Bool, isStartingBackup: Bool = false, lastProgress: Int? = nil) {
        guard destination != nil else {
            self = .noDestination
            return
        }
        if let status, status.isRunning {
            self = .backingUp(progress: status.progress ?? lastProgress ?? 0)
            return
        }
        guard !isStartingBackup else {
            self = .startingBackup
            return
        }
        guard let volume else {
            self = .notConnected
            return
        }
        guard volume.isMounted else {
            self = .ejected
            return
        }
        self = didFailToEject ? .ejectFailed : .connected
    }

    var canStartBackup: Bool {
        switch self {
        case .connected, .ejected, .ejectFailed:
            true
        case .noDestination, .startingBackup, .backingUp, .notConnected:
            false
        }
    }

    /// 不可拔出磁盘的阶段。菜单栏图标加 Time Machine 徽章，且备份期间持续刷新。
    var isBackupInProgress: Bool {
        switch self {
        case .startingBackup, .backingUp:
            true
        case .noDestination, .connected, .ejected, .ejectFailed, .notConnected:
            false
        }
    }

    /// 菜单栏图标（SF Symbols）。平时与备份中保持同一形状，仅以 Time Machine 徽章区分。
    var symbolName: String {
        isBackupInProgress ? "externaldrive.fill.badge.timemachine" : "externaldrive.fill"
    }

    var progress: Int? {
        guard case .backingUp(let progress) = self else {
            return nil
        }
        return progress
    }

    /// 菜单中显示的「名称：状态」。`language` 可显式传入，默认跟随应用内语言设置。
    func title(destinationName: String?, language: ResolvedLanguage = L10n.currentLanguage) -> String {
        let l10n = L10n(language: language)
        guard let destinationName, self != .noDestination else {
            return l10n.noBackupDisk
        }
        return l10n.statusLine(name: destinationName, status: description(l10n))
    }

    /// v1.3.4 菜单状态行：把「卷名：状态」与「最近备份」合并成一行，
    /// 例如 `DATA：未连接 · 最近备份：昨天 18:52`（英文用半角冒号，其余同）。
    /// `latestBackup` 为 nil 或空串时只返回状态文案；没有备份目的地时仍返回「无备份磁盘」。
    func statusSummaryTitle(
        destinationName: String?,
        latestBackup: String?,
        language: ResolvedLanguage = L10n.currentLanguage
    ) -> String {
        let l10n = L10n(language: language)
        guard let destinationName, self != .noDestination else {
            return l10n.noBackupDisk
        }
        return l10n.statusSummary(
            status: l10n.statusLine(name: destinationName, status: description(l10n)),
            latestBackup: latestBackup
        )
    }

    /// 当前语言下的状态文案（不含卷名），用于状态栏图标的无障碍描述。
    func statusText(language: ResolvedLanguage = L10n.currentLanguage) -> String {
        description(L10n(language: language))
    }

    /// 最近备份时间（今日/昨日使用相对表述），日期 locale 跟随语言。
    static func latestBackupTitle(
        _ date: Date,
        language: ResolvedLanguage = L10n.currentLanguage,
        timeZone: TimeZone = .current
    ) -> String {
        L10n(language: language).latestBackup(date: date, timeZone: timeZone)
    }

    /// 加密卷的菜单状态文案；非加密卷返回 nil（菜单项隐藏）。
    static func encryptionStatusTitle(
        for volume: Disk.Info?,
        language: ResolvedLanguage = L10n.currentLanguage
    ) -> String? {
        let l10n = L10n(language: language)
        guard
            let volume,
            volume.fileVault == true || volume.encryption == true
        else {
            return nil
        }
        let name = volume.volumeName ?? volume.volumeUUID ?? l10n.backupVolumeFallbackName
        return l10n.encryptionStatus(name: name, locked: volume.isEncryptedLocked)
    }

    /// 诊断信息中使用的英文规范名（不随界面语言变化）。
    var diagnosticName: String {
        switch self {
        case .noDestination: "noDestination"
        case .startingBackup: "startingBackup"
        case .backingUp: "backingUp"
        case .connected: "connected"
        case .ejected: "ejected"
        case .ejectFailed: "ejectFailed"
        case .notConnected: "notConnected"
        }
    }

    private func description(_ l10n: L10n) -> String {
        switch self {
        case .noDestination:
            l10n.noBackupDisk
        case .startingBackup:
            l10n.startingBackup
        case .backingUp(let progress):
            l10n.backingUp(progress: progress)
        case .connected:
            l10n.mounted
        case .ejected:
            l10n.ejected
        case .ejectFailed:
            l10n.ejectFailed
        case .notConnected:
            l10n.notConnected
        }
    }
}
