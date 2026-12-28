//
//  EnterTimeMachine.swift
//  TimeMachineEjector Encrypted
//
//  「进入时间机器 / Enter Time Machine」入口的判定与执行编排。
//  纯逻辑 + 依赖注入，便于单测：不直接触碰 NSWorkspace、磁盘或钥匙串。
//

import Foundation

enum EnterTimeMachine {
    /// 系统 Time Machine 浏览界面（时间轴 + 恢复文件）所在位置。
    static let appPath = "/System/Applications/Time Machine.app"

    /// 入口判定所需的当前状态快照。
    struct Context: Equatable {
        /// 主备份目的地（`OtherDestinationMenuModel.primaryDestination` 的结果）。
        let destination: TimeMachine.Destination?
        /// 备份卷的 diskutil info；未连接时为 nil。
        let volume: Disk.Info?
        /// 当前磁盘状态（由 destination / status / volume / didFailToEject 推导）。
        let diskStatus: BackupDiskStatus
        /// `Settings.volumeUUIDs[destination.id]`；尚未记录时为 nil。
        let volumeUUID: String?

        init(
            destination: TimeMachine.Destination? = nil,
            volume: Disk.Info? = nil,
            diskStatus: BackupDiskStatus = .noDestination,
            volumeUUID: String? = nil
        ) {
            self.destination = destination
            self.volume = volume
            self.diskStatus = diskStatus
            self.volumeUUID = volumeUUID
        }
    }

    /// 点击入口后的执行计划。菜单项是否可用直接由「计划不是 `.unavailable`」决定。
    enum Plan: Equatable {
        /// 菜单项禁用：没有备份目的地、备份盘未连接、或缺少可挂载的卷 UUID。
        case unavailable
        /// 备份卷已挂载（含 `.connected` / `.ejectFailed` / 备份中）：直接打开浏览界面。
        case open
        /// 备份卷已卸载但可识别：先解锁/挂载，成功后再打开浏览界面。
        case mountThenOpen(uuid: String, destinationID: String)
    }

    /// 执行结果，便于调用方记录日志与单测断言。
    enum Outcome: Equatable {
        /// 入口不可用，什么都没做。
        case unavailable
        /// 已打开 Time Machine 浏览界面。
        case opened
        /// 解锁/挂载失败，未打开界面（失败原因由解锁流程记录）。
        case notOpened
    }

    // MARK: - 判定

    /// 计算点击入口后的执行计划。
    ///
    /// 实测发现：备份卷未挂载时启动 Time Machine.app 不会出现界面（无窗口、进程即退出），
    /// 因此未挂载时必须先解锁/挂载成功再打开，且在没有可挂载依据（缺记录过的卷 UUID）时直接禁用入口。
    static func plan(_ context: Context) -> Plan {
        // 无备份目的地（`.noDestination`）时没有任何可进入的时间线。
        guard let destination = context.destination else {
            return .unavailable
        }
        // 备份卷已挂载：直接进入（含 `.connected` / `.ejectFailed` / 备份进行中等已挂载状态）。
        if context.volume?.isMounted == true {
            return .open
        }
        // 未挂载但可识别（`.ejected`）且记录过卷 UUID 才能解锁并挂载；
        // 缺 UUID 时与「立即备份」的语义一致——无法定位卷，入口禁用。
        guard context.diskStatus == .ejected,
              let uuid = context.volumeUUID,
              !uuid.isEmpty
        else {
            return .unavailable
        }
        return .mountThenOpen(uuid: uuid, destinationID: destination.id)
    }

    /// 菜单项是否可用（`validateMenuItem` 使用）。
    static func isEnabled(_ context: Context) -> Bool {
        plan(context) != .unavailable
    }

    // MARK: - 执行

    /// 按计划执行点击动作。
    ///
    /// - Parameters:
    ///   - plan: `plan(_:)` 的结果。
    ///   - open: 打开 Time Machine 浏览界面（默认由调用方接到 `NSWorkspace`，单测可替换为替身）。
    ///   - unlock: 复用解锁/挂载流程；返回 true 表示卷已挂载，可以打开界面。
    /// - Returns: 执行结果；`.opened` 表示 `open` 恰好被调用一次。
    @MainActor
    @discardableResult
    static func perform(
        plan: Plan,
        open: @MainActor () -> Void,
        unlock: @MainActor (_ uuid: String, _ destinationID: String) async -> Bool
    ) async -> Outcome {
        switch plan {
        case .unavailable:
            return .unavailable
        case .open:
            open()
            return .opened
        case .mountThenOpen(let uuid, let destinationID):
            guard await unlock(uuid, destinationID) else {
                // 解锁/挂载失败：失败原因已由解锁流程记录，这里不打开界面。
                return .notOpened
            }
            open()
            return .opened
        }
    }

    /// 执行口令补录成功后的后续动作（仅解锁 / 立即备份 / 进入 Time Machine）。
    @MainActor
    static func performFollowUp(
        _ followUp: PendingUnlock.FollowUp,
        open: @MainActor () -> Void,
        startBackup: @MainActor () async -> Void
    ) async {
        switch followUp {
        case .none:
            break
        case .startBackup:
            await startBackup()
        case .openTimeMachine:
            open()
        }
    }
}
