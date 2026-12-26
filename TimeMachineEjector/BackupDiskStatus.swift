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

    func title(destinationName: String?) -> String {
        guard let destinationName, self != .noDestination else {
            return "无备份磁盘"
        }
        return "\(destinationName)：\(description)"
    }

    /// 最近备份时间（今日/昨日使用相对表述）。
    static func latestBackupTitle(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return "最近备份：\(formatter.string(from: date))"
    }

    /// 加密卷的菜单状态文案；非加密卷返回 nil（菜单项隐藏）。
    static func encryptionStatusTitle(for volume: Disk.Info?) -> String? {
        guard
            let volume,
            volume.fileVault == true || volume.encryption == true
        else {
            return nil
        }
        let name = volume.volumeName ?? volume.volumeUUID ?? "备份卷"
        let state = volume.isEncryptedLocked ? "已锁定" : "已解锁"
        return "\(name)：已加密 · \(state)"
    }

    private var description: String {
        switch self {
        case .noDestination:
            "无备份磁盘"
        case .startingBackup:
            "正在启动备份…"
        case .backingUp(let progress):
            "正在备份… \(progress)%"
        case .connected:
            "已挂载"
        case .ejected:
            "已卸载（可安全拔出）"
        case .ejectFailed:
            "卸载失败"
        case .notConnected:
            "未连接"
        }
    }
}
