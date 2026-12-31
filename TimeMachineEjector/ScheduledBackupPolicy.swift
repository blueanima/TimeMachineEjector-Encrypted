//
//  ScheduledBackupPolicy.swift
//  TimeMachineEjector Encrypted
//
//  v1.3.6：挂载即查到点并强制备份的纯决策逻辑。
//  v1.4.0：每次外部挂载都备份（10 分钟防抖 + 挂载会话跟踪），保留原有 24h 到点定时检查作为兜底。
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

    /// 定时检查触发来源；`mount` 为 v1.3.6 新增、v1.4.0 起「每次外部挂载都备份」的外部挂载边沿。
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

    /// v1.4.0：外部挂载强制备份的最短防抖：距 max(上次备份, 上次尝试) 至少 10 分钟。
    static let mountBackupDebounce: TimeInterval = 10 * 60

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

    /// v1.4.0：外部挂载边沿是否进入挂载备份检查。
    /// 条件：外部挂载边沿（非本应用自挂载/手动解锁/进入时间机器/补录口令触发）、
    /// 当前状态允许检查、本次挂载会话尚未触发/处理过备份。
    static func shouldCheckOnMount(
        previousDiskStatus: BackupDiskStatus?,
        currentDiskStatus: BackupDiskStatus,
        isStartingBackupByApp: Bool,
        session: MountBackupSessionTracker
    ) -> Bool {
        guard session.isPending else { return false }
        guard canCheckSchedule(currentDiskStatus) else { return false }
        return isExternalMountEdge(
            previousDiskStatus: previousDiskStatus,
            currentDiskStatus: currentDiskStatus,
            isStartingBackupByApp: isStartingBackupByApp
        )
    }

    /// v1.4.0：外部挂载边沿强制备份的时间判定。
    /// - 尊重系统「自动备份」开关：`AutoBackup == true` 才主动备份；
    /// - 最短防抖：距 max(lastBackupDate, lastAttempt) 已满 10 分钟；
    /// - 新盘/无快照历史（`lastBackupDate == nil`）视为需要备份（不再要求必须已知上次备份时间）。
    static func isMountBackupDue(
        schedule: TimeMachine.Schedule,
        at date: Date,
        lastAttempt: Date?
    ) -> Bool {
        guard schedule.isAutomatic else { return false }
        let last = max(schedule.lastBackupDate ?? .distantPast, lastAttempt ?? .distantPast)
        return last.addingTimeInterval(mountBackupDebounce) <= date
    }

    /// v1.4.0：完整的挂载边沿强制备份判定（边沿 + 会话 + 状态 + 自动备份开关 + 10 分钟防抖）。
    static func shouldBackUpOnMount(
        previousDiskStatus: BackupDiskStatus?,
        currentDiskStatus: BackupDiskStatus,
        isStartingBackupByApp: Bool,
        schedule: TimeMachine.Schedule,
        lastAttempt: Date?,
        now: Date,
        session: MountBackupSessionTracker
    ) -> Bool {
        guard shouldCheckOnMount(
            previousDiskStatus: previousDiskStatus,
            currentDiskStatus: currentDiskStatus,
            isStartingBackupByApp: isStartingBackupByApp,
            session: session
        ) else {
            return false
        }
        return isMountBackupDue(schedule: schedule, at: now, lastAttempt: lastAttempt)
    }

    /// 统一的 24h 到点判定（launch/timer/wake 定时检查的兜底节奏）：
    /// `isAutomatic` 为真、存在上次备份时间，且距离 `max(lastBackupDate, lastAttempt)`
    /// 已超过一个自动备份间隔。
    /// `lastAttempt` 即 AppDelegate 的 `scheduledBackupAttemptDate`，
    /// 保证同一间隔内多次 refresh/插拔不会重复发起备份。
    static func isDue(
        schedule: TimeMachine.Schedule,
        at date: Date,
        lastAttempt: Date?
    ) -> Bool {
        schedule.isDue(at: date, lastAttempt: lastAttempt)
    }

    /// 所有定时/挂载路径统一采用强制启动（不带 `--auto`）。
    /// 到点/防抖判定已保证系统自动备份开启，因此不会绕过用户的关闭开关。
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
