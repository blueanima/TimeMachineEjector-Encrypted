//
//  MainMenuModel.swift
//  TimeMachineEjector Encrypted
//
//  菜单栏精简后的纯逻辑模型：唯一定义菜单条目顺序，供 AppDelegate 构建 NSMenu，
//  同时避免单元测试实例化 AppDelegate 或依赖真实 NSApp。
//

import Foundation

/// 菜单栏条目种类（含 v1.3.3 起从菜单栏移除的三项，便于测试断言它们不再出现）。
enum MainMenuModel {
    enum ItemKind: Equatable {
        case disableAutoEject
        case keepMounted
        case backUpNow
        case enterTimeMachine
        /// v1.3.4 起「备份盘状态」与「最近备份」合并为同一行，不再有独立的最近备份条目。
        case diskStatus
        case staleBackup
        case encryptionStatus
        case failure
        case unlock
        case enterPassphrase
        case ejectNow
        case otherDestinations
        case launchAtLogin
        case notifications
        /// v1.3.3 起从菜单栏移除，功能并入「关于」窗口
        case permissions
        case selfCheck
        case copyDiagnostics
        case language
        case checkForUpdates
        case checkUpdatesOnLaunch
        case about
        case quit
    }

    enum Entry: Equatable {
        case separator
        case item(ItemKind)
    }

    /// 点击「关于」入口后在模型中对应的动作。
    enum AboutAction: Equatable {
        case showAboutWindow
    }

    /// 菜单栏条目的唯一顺序定义；`AppDelegate.setupMenu()` 按此顺序添加 NSMenuItem。
    /// v1.3.4：状态与最近备份合并为单个 `.diskStatus` 条目（19 项 + 5 分隔）。
    static let entries: [Entry] = [
        .item(.disableAutoEject),
        .item(.keepMounted),
        .separator,
        .item(.backUpNow),
        .item(.enterTimeMachine),
        .item(.diskStatus),
        .item(.staleBackup),
        .item(.encryptionStatus),
        .item(.failure),
        .separator,
        .item(.unlock),
        .item(.enterPassphrase),
        .item(.ejectNow),
        .item(.otherDestinations),
        .separator,
        .item(.launchAtLogin),
        .item(.notifications),
        .separator,
        .item(.language),
        .separator,
        .item(.checkForUpdates),
        .item(.checkUpdatesOnLaunch),
        .item(.about),
        .item(.quit),
    ]

    /// 仅返回动作/状态条目（去掉分隔符）。
    static var itemKinds: [ItemKind] {
        entries.compactMap { entry in
            guard case .item(let kind) = entry else { return nil }
            return kind
        }
    }

    /// 「关于」入口对应的动作；三项诊断能力不再有独立菜单动作。
    static let aboutAction: AboutAction = .showAboutWindow

    // MARK: - 三项手动兜底项的显示 / 可用性（v1.3.4）

    /// 三项手动兜底项（解锁并挂载 / 输入卷密码 / 立即卸载）的显示与可用性。
    /// v1.3.4 起三者按需显示：条件满足即可见可用，条件不满足则隐藏并禁用。
    struct ManualActionAvailability: Equatable {
        let canUnlock: Bool
        let canEnterPassphrase: Bool
        let canEjectNow: Bool

        /// 对应条目是否显示 / 可用。显示与可用性共用同一判定，避免两处条件漂移。
        /// 非手动项返回 false（它们不参与按需隐藏）。
        func isAvailable(_ kind: ItemKind) -> Bool {
            switch kind {
            case .unlock:
                canUnlock
            case .enterPassphrase:
                canEnterPassphrase
            case .ejectNow:
                canEjectNow
            default:
                false
            }
        }
    }

    /// 计算三项手动兜底项的显示 / 可用性——单一事实来源：
    /// `AppDelegate.applyStatusTitles()` 用它设置 `isHidden`，`validateMenuItem(_:)` 用它判定可用性，
    /// 隐藏的条目因此必然不可用。
    ///
    /// - Parameters:
    ///   - diskStatus: 当前备份盘状态。
    ///   - destination: 主备份目的地；nil 表示没有备份目的地。
    ///   - volumeUUID: 已记录的备份卷 UUID（`Settings.volumeUUIDs[destination.id]`）。
    ///   - volume: 备份卷的 `diskutil info`；磁盘不在位时为 nil。
    static func manualActionAvailability(
        diskStatus: BackupDiskStatus,
        destination: TimeMachine.Destination?,
        volumeUUID: String?,
        volume: Disk.Info?
    ) -> ManualActionAvailability {
        let recordedUUID = volumeUUID ?? ""
        // 「卷在位且 UUID 与记录一致」是解锁与补录密码的共同前提
        let matchesRecordedVolume = !recordedUUID.isEmpty && volume?.volumeUUID == recordedUUID
        let isEncryptedLocked = volume?.isEncryptedLocked == true
        let canUnlock = diskStatus == .ejected
            && destination != nil
            && matchesRecordedVolume
            && isEncryptedLocked
        let canEnterPassphrase = destination != nil
            && matchesRecordedVolume
            && isEncryptedLocked
        let canEjectNow = volume?.isMounted == true
            && !diskStatus.isBackupInProgress
            && diskStatus != .startingBackup
        return ManualActionAvailability(
            canUnlock: canUnlock,
            canEnterPassphrase: canEnterPassphrase,
            canEjectNow: canEjectNow
        )
    }

    // MARK: - 分隔符静默处理（v1.3.4）

    /// 在给定隐藏条目集合下，`entries` 中每个分隔符是否应显示（按分隔符在 `entries` 中出现的顺序返回）。
    ///
    /// 规则：只与已出现过的可见条目相连、且其后还有可见条目的分隔符才显示；首尾分隔符隐藏，
    /// 连续分隔符只保留第一个。这样隐藏整组条目后菜单不会出现空组或连续分隔线。
    static func separatorVisibility(hidden: Set<ItemKind>) -> [Bool] {
        var visibility: [Bool] = []
        var pendingIndices: [Int] = []
        var hasVisibleItemBefore = false
        for entry in entries {
            switch entry {
            case .separator:
                visibility.append(false)
                pendingIndices.append(visibility.count - 1)
            case .item(let kind):
                guard !hidden.contains(kind) else { continue }
                // 两个可见条目之间若隔了一个或多个分隔符，只让第一个显示
                if hasVisibleItemBefore, let first = pendingIndices.first {
                    visibility[first] = true
                }
                pendingIndices.removeAll()
                hasVisibleItemBefore = true
            }
        }
        return visibility
    }
}
