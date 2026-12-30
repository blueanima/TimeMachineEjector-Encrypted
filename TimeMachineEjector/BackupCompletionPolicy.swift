//
//  BackupCompletionPolicy.swift
//  TimeMachineEjector Encrypted
//
//  v1.3.5：备份完成处理的纯决策逻辑。
//  BackupMonitor 通知路径与 AppDelegate.refresh() 的「运行→结束」边沿兜底路径共用本类型，
//  通过同一「本次备份已处理」标记保证同一次备份至多处理一次，避免双重卸载与重复完成通知。
//

import Foundation

enum BackupCompletionPolicy {
    /// 完成事件的来源。
    enum Source: Equatable {
        /// `com.apple.backupd.NewSystemBackupAvailableNotification` 且 `tmutil status` Running=0。
        case notification
        /// `refresh()` 观测到 `wasBackupRunning == true && !isRunning`。
        case runningEdge
    }

    /// 完成处理动作。两条路径共用同一类型，便于单测断言完成语义一致。
    enum Action: Equatable {
        case none
        case eject(path: String)
        case keepMounted(path: String)
    }

    /// 决策输入快照（全部为纯值，不触碰系统状态）。
    struct State: Equatable {
        var wasBackupRunning: Bool = false
        var isRunning: Bool = false
        var wasHandled: Bool = false
        var isDisabled: Bool = false
        var keepMountedAfterBackup: Bool = false
        var hasDestination: Bool = false
        var hasMountedVolume: Bool = false

        static let idle = State()
    }

    /// 由调用方构造完成决策输入快照。
    /// `wasBackupRunningBeforeUpdate` 必须传入在覆盖 `wasBackupRunning` 之前捕获的旧值：
    /// 若误传覆盖后的当前值（边沿路径中恒为 false），`isRunningEdge` 会永远为 false，
    /// 导致 `refresh()` 的运行→结束兜底卸载静默失效。
    static func makeState(
        wasBackupRunningBeforeUpdate: Bool,
        isRunning: Bool,
        wasHandled: Bool,
        isDisabled: Bool,
        keepMountedAfterBackup: Bool,
        hasDestination: Bool,
        hasMountedVolume: Bool
    ) -> State {
        State(
            wasBackupRunning: wasBackupRunningBeforeUpdate,
            isRunning: isRunning,
            wasHandled: wasHandled,
            isDisabled: isDisabled,
            keepMountedAfterBackup: keepMountedAfterBackup,
            hasDestination: hasDestination,
            hasMountedVolume: hasMountedVolume
        )
    }

    /// 是否为一次真正的「运行→结束」边沿。
    /// `false → false`（静态挂载、手动解锁查看备份文件）与 `true → true`（备份中）均不是边沿。
    static func isRunningEdge(wasBackupRunning: Bool, isRunning: Bool) -> Bool {
        wasBackupRunning && !isRunning
    }

    /// 统一的完成处理决策。
    ///
    /// - 通知路径：作为正常完成的第一时间卸载通道；遵循禁用开关、保持挂载与本次会话幂等标记。
    /// - 边沿兜底：仅在真正边沿、未处理、未禁用、未启用「备份后保持挂载」、有目的地且卷已挂载时
    ///   触发卸载；避免静态挂载或用户手动挂载时被误卸载。
    static func decide(source: Source, state: State, path: String) -> Action {
        guard !state.isDisabled, !state.wasHandled else { return .none }
        switch source {
        case .notification:
            if state.keepMountedAfterBackup {
                return .keepMounted(path: path)
            }
            return .eject(path: path)
        case .runningEdge:
            guard isRunningEdge(wasBackupRunning: state.wasBackupRunning, isRunning: state.isRunning),
                  !state.keepMountedAfterBackup,
                  state.hasDestination,
                  state.hasMountedVolume
            else { return .none }
            return .eject(path: path)
        }
    }
}
