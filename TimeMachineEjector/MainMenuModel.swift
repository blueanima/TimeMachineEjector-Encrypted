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
        case diskStatus
        case latestBackup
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
    static let entries: [Entry] = [
        .item(.disableAutoEject),
        .item(.keepMounted),
        .separator,
        .item(.backUpNow),
        .item(.enterTimeMachine),
        .item(.diskStatus),
        .item(.latestBackup),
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
}
