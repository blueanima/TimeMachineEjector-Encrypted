//
//  ScheduledBackupPolicy.swift
//  TimeMachineEjector Encrypted
//
//  v1.3.6：挂载即查到点并强制备份的纯决策逻辑。
//  AppDelegate.refresh() 的挂载边沿检测与 startScheduledBackupIfDue(trigger:) 的
//  状态守卫、到点判定、启动模式共用本类型，避免条件分散在异步流程中。
//  全部接口只处理值类型，不触碰磁盘、tmutil 或 UserDefaults。
//

import Foundation

enum ScheduledBackupPolicy {
    /// 定时/挂载路径发起备份时使用的启动模式。
    enum BackupStartMode: Equatable {
        /// `tmutil startbackup --auto`：交给 backupd 按系统条件调度，可能因电源等条件静默不启动。
        case automatic
        /// `tmutil startbackup`：立即强制启动，不受 `--auto` 的条件判断影响。
        case forced
    }

    /// 定时检查触发来源；`mount` 为 v1.3.6 新增的外部挂载边沿。
    enum Trigger: Equatable, CaseIterable {
        case launch
        case timer
        case wake
        case mount

        var logName: String {
            switch self {
            case .launch: "launch"
            case .timer: "timer"
            case .wake: "wake"
            case .mount: "mount"
            }
        }
    }

    /// 卷当前是否已挂载。「卸载失败」时卷仍挂载，因此同样视为已挂载。
    static func isMounted(_ status: BackupDiskStatus) -> Bool {
        switch status {
        case .connected, .ejectFailed:
            true
        case .noDestination, .startingBackup, .backingUp, .ejected, .notConnected:
            false
        }
    }

    /// 定时检查允许进入调度判定的状态集合：与 `BackupDiskStatus.canStartBackup` 一致，
    /// 排除备份中、启动中、未连接与无目的地；已挂载与已卸载均允许。
    static func canCheckSchedule(_ status: BackupDiskStatus) -> Bool {
        status.canStartBackup
    }

    /// 是否为「外部挂载边沿」：此前观测过未挂载状态，本次观测到已挂载，
    /// 且本次挂载不是本应用 `startBackup` 流程造成的自挂载。
    /// 首次 refresh 时 `previousDiskStatus == nil`（尚无基线），不视为边沿。
    static func isExternalMountEdge(
        previousDiskStatus: BackupDiskStatus?,
        currentDiskStatus: BackupDiskStatus,
        isStartingBackupByApp: Bool
    ) -> Bool {
        guard !isStartingBackupByApp,
              let previousDiskStatus,
              !isMounted(previousDiskStatus),
              isMounted(currentDiskStatus)
        else {
            return false
        }
        return true
    }

    /// `refresh()` 是否需要立刻发起挂载边沿检查。
    /// 仅当「外部挂载边沿 ∧ 当前状态允许检查 ∧ 计划已到点」时为真。
    static func shouldCheckOnMount(
        previousDiskStatus: BackupDiskStatus?,
        currentDiskStatus: BackupDiskStatus,
        isStartingBackupByApp: Bool,
        isDue: Bool
    ) -> Bool {
        guard isDue, canCheckSchedule(currentDiskStatus) else { return false }
        return isExternalMountEdge(
            previousDiskStatus: previousDiskStatus,
            currentDiskStatus: currentDiskStatus,
            isStartingBackupByApp: isStartingBackupByApp
        )
    }

    /// 统一的到点判定：`isAutomatic` 为真、存在上次备份时间，且距离
    /// `max(lastBackupDate, lastAttempt)` 已超过一个自动备份间隔。
    /// `lastAttempt` 即 AppDelegate 的 `scheduledBackupAttemptDate`，
    /// 保证同一间隔内多次插拔/refresh 不会重复发起备份。
    static func isDue(
        schedule: TimeMachine.Schedule,
        at date: Date,
        lastAttempt: Date?
    ) -> Bool {
        schedule.isDue(at: date, lastAttempt: lastAttempt)
    }

    /// 所有定时/挂载路径统一采用强制启动（不带 `--auto`）。
    /// `schedule.isDue` 已保证系统自动备份开启且到点，因此不会绕过用户的关闭开关。
    static func startMode(for trigger: Trigger) -> BackupStartMode {
        switch trigger {
        case .launch, .timer, .wake, .mount:
            .forced
        }
    }

    /// 启动模式是否对应 `tmutil startbackup --auto`。
    /// AppDelegate 以本函数结果作为 `startBackup(isAutomatic:)` 的实参。
    static func usesAutomaticFlag(_ mode: BackupStartMode) -> Bool {
        mode == .automatic
    }
}
