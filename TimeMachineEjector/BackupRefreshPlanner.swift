//
//  BackupRefreshPlanner.swift
//  TimeMachineEjector Encrypted
//
//  v1.4.0：把 AppDelegate.refresh() 末尾的副作用计算抽成纯逻辑，便于单测覆盖接线。
//  同时包含挂载会话跟踪（MountBackupSessionTracker）、本应用流程深度计数（BackupFlowDepth）
//  与计划执行器（BackupRefreshPlanExecutor）。全部只处理值类型与注入闭包，不触碰磁盘或系统状态。
//

import Foundation

/// 一次挂载会话（从外部挂载到卸载）的备份处理状态。
/// 外部挂载边沿开启新会话并置未处理；触发/处理备份后置已处理；
/// 卸载后会话结束，重新挂载开启新会话。
struct MountBackupSessionTracker: Equatable {
    /// 当前是否存在挂载会话（外部挂载后的已挂载状态）。
    private(set) var isActive: Bool = false
    /// 当前挂载会话是否已经触发或处理过备份。
    private(set) var isHandled: Bool = false

    /// 当前会话尚未处理备份：允许在挂载边沿触发一次强制备份。
    var isPending: Bool { isActive && !isHandled }

    /// 外部挂载边沿：开启新的未处理会话。
    mutating func openSession() {
        isActive = true
        isHandled = false
    }

    /// 卷已卸载（或观测到未挂载状态）：结束当前会话，下一次挂载会开启新会话。
    mutating func closeSession() {
        isActive = false
        isHandled = false
    }

    /// 标记当前会话已触发/处理备份。无活动会话或已处理时返回 false。
    @discardableResult
    mutating func markHandled() -> Bool {
        guard isActive, !isHandled else { return false }
        isHandled = true
        return true
    }
}

/// 本应用发起的备份/挂载流程的嵌套深度计数（原 AppDelegate.appBackupFlowDepth）。
/// depth > 0 时，refresh() 观察到的挂载视为应用自挂载，不当作外部挂载边沿。
final class BackupFlowDepth {
    private(set) var depth: Int = 0

    /// 是否处于应用自挂载/自备份流程中。
    var isActive: Bool { depth > 0 }

    /// 进入一层应用流程。
    func enter() {
        depth += 1
    }

    /// 离开一层应用流程；不低于 0，避免重复 leave 造成负数。
    func leave() {
        depth = max(0, depth - 1)
    }
}

/// 一次 refresh() 的输入快照（全部值类型，单测可直接构造）。
struct BackupRefreshInput: Equatable {
    /// 在覆盖 `wasBackupRunning` 之前捕获的旧值。
    var wasBackupRunningBeforeUpdate: Bool = false
    var isRunning: Bool = false
    /// 本次 refresh 之前的磁盘状态观测基线（nil 表示首次 refresh）。
    var previousDiskStatus: BackupDiskStatus?
    /// 本次 refresh 计算出的磁盘状态。
    var currentDiskStatus: BackupDiskStatus = .noDestination
    /// 是否处于本应用发起的备份/解锁流程中（原 `appBackupFlowDepth > 0`）。
    var isStartingBackupByApp: Bool = false
    /// 当前主目的地的 Time Machine 计划（nil 表示尚无目的地）。
    var schedule: TimeMachine.Schedule?
    /// 上一次定时/挂载备份尝试时刻（原 `scheduledBackupAttemptDate`）。
    var lastAttempt: Date?
    var now: Date = Date(timeIntervalSince1970: 0)
    /// 上一次挂载会话状态。
    var mountSession: MountBackupSessionTracker = MountBackupSessionTracker()
}

/// refresh() 末尾要执行的副作用计划。
struct BackupRefreshPlan: Equatable {
    /// 是否执行「运行→结束」边沿兜底完成处理。
    var shouldHandleBackupFinish: Bool = false
    /// 是否检测到外部挂载边沿且进入挂载备份检查（未含 10 分钟防抖与自动备份开关）。
    var shouldCheckMountBackup: Bool = false
    /// 是否最终派发 `.mount` 备份检查（含会话状态、10 分钟防抖与系统自动备份开关）。
    var shouldDispatchMountCheck: Bool = false
    /// 更新后的挂载会话状态（调用方需写回 AppDelegate 的会话跟踪）。
    var mountSession: MountBackupSessionTracker = MountBackupSessionTracker()
}

/// refresh() 末尾副作用的纯决策逻辑。
enum BackupRefreshPlanner {
    /// 会话意义上的「卷仍在使用中」：除已挂载外，备份启动中/备份中也属于同一挂载会话的延续，
    /// 避免备份期间（`diskStatus` 不再是 `.connected`）会话被关闭而丢失「已处理」标记。
    static func isSessionActive(_ status: BackupDiskStatus) -> Bool {
        switch status {
        case .connected, .ejectFailed, .startingBackup, .backingUp:
            true
        case .noDestination, .ejected, .notConnected:
            false
        }
    }

    static func plan(_ input: BackupRefreshInput) -> BackupRefreshPlan {
        let shouldHandleBackupFinish = BackupCompletionPolicy.isRunningEdge(
            wasBackupRunning: input.wasBackupRunningBeforeUpdate,
            isRunning: input.isRunning
        )
        let externalEdge = ScheduledBackupPolicy.isExternalMountEdge(
            previousDiskStatus: input.previousDiskStatus,
            currentDiskStatus: input.currentDiskStatus,
            isStartingBackupByApp: input.isStartingBackupByApp
        )
        var session = input.mountSession
        let currentInSession = isSessionActive(input.currentDiskStatus)
        let previousInSession = input.previousDiskStatus.map(isSessionActive) ?? false
        if !currentInSession {
            session.closeSession()
        } else if externalEdge, !previousInSession {
            // 仅从「会话未激活」状态（卸载/未连接）回到已挂载才是新的挂载会话；
            // 备份中（backingUp/startingBackup）→ 已挂载不重置会话的已处理状态。
            session.openSession()
        }
        var shouldCheckMountBackup = false
        var shouldDispatchMountCheck = false
        if let schedule = input.schedule {
            shouldCheckMountBackup = ScheduledBackupPolicy.shouldCheckOnMount(
                previousDiskStatus: input.previousDiskStatus,
                currentDiskStatus: input.currentDiskStatus,
                isStartingBackupByApp: input.isStartingBackupByApp,
                session: session
            )
            shouldDispatchMountCheck = shouldCheckMountBackup && ScheduledBackupPolicy.isMountBackupDue(
                schedule: schedule,
                at: input.now,
                lastAttempt: input.lastAttempt
            )
        }
        return BackupRefreshPlan(
            shouldHandleBackupFinish: shouldHandleBackupFinish,
            shouldCheckMountBackup: shouldCheckMountBackup,
            shouldDispatchMountCheck: shouldDispatchMountCheck,
            mountSession: session
        )
    }
}

/// 按 BackupRefreshPlan 执行 refresh() 末尾的副作用。
/// 闭包由 AppDelegate 注入，单测可验证每个计划位都被真正消费（删除派发即会失败）。
final class BackupRefreshPlanExecutor {
    /// 「运行→结束」边沿兜底完成处理；参数为 refresh 覆盖 `wasBackupRunning` 之前捕获的旧值与当前 isRunning。
    var handleBackupFinish: (_ wasBackupRunningBeforeUpdate: Bool, _ isRunning: Bool) async -> Void = { _, _ in }
    /// 挂载边沿备份检查（派发 `.mount` 触发）。
    var dispatchMountCheck: () async -> Void = {}
    /// 派发前的状态守卫：完成处理触发的嵌套 refresh 可能已改变观测状态，此时放弃派发。
    var canDispatchMountCheck: () -> Bool = { true }

    func execute(
        _ plan: BackupRefreshPlan,
        wasBackupRunningBeforeUpdate: Bool,
        isRunning: Bool
    ) async {
        if plan.shouldHandleBackupFinish {
            await handleBackupFinish(wasBackupRunningBeforeUpdate, isRunning)
        }
        if plan.shouldDispatchMountCheck, canDispatchMountCheck() {
            await dispatchMountCheck()
        }
    }
}
