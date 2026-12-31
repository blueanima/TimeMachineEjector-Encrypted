//
//  AboutPanelModel.swift
//  TimeMachineEjector Encrypted
//
//  「关于」主窗口的纯逻辑模型：集中定义中英文案、权限状态展示与动作的分发，
//  使界面渲染与动作绑定都可在不打开真实窗口的前提下单元测试。
//  v1.4.0：新增系统通知授权状态行与 denied 时的「打开通知设置」入口。
//

import Foundation

enum AboutPanelModel {
    /// 关于窗口的功能入口（v1.4.0 起新增「打开通知设置」，仅系统通知 denied 时提供）。
    enum Action: Equatable, CaseIterable {
        case permissions
        case selfCheck
        case copyDiagnostics
        case openGitHub
        case openNotificationSettings
    }

    struct ActionButton: Equatable {
        let action: Action
        let title: String
    }

    struct Panel: Equatable {
        let windowTitle: String
        let appName: String
        let version: String
        let description: String
        let permissionStatus: String
        let notificationStatus: String
        /// 系统通知被拒时的引导提示；非 denied 为 nil。
        let notificationHint: String?
        let buttons: [ActionButton]
        let diagnosticsCopied: String
    }

    /// 各按钮的闭包依赖；`AboutWindowController` 直接持有该结构并按下标动作分发。
    struct ActionHandlers {
        var onPermissions: (() -> Void)?
        var onSelfCheck: (() -> Void)?
        var onCopyDiagnostics: (() -> Void)?
        var onOpenGitHub: (() -> Void)?
        var onOpenNotificationSettings: (() -> Void)?

        func perform(_ action: Action) {
            switch action {
            case .permissions:
                onPermissions?()
            case .selfCheck:
                onSelfCheck?()
            case .copyDiagnostics:
                onCopyDiagnostics?()
            case .openGitHub:
                onOpenGitHub?()
            case .openNotificationSettings:
                onOpenNotificationSettings?()
            }
        }
    }

    /// 按语言、版本、FDA 权限状态与系统通知授权状态生成窗口的全部展示内容。
    /// 非 denied 状态不提供「打开通知设置」按钮，保持窗口简洁。
    static func make(
        language: ResolvedLanguage,
        appName: String,
        version: String,
        build: String,
        permissionStatus: FullDiskAccessStatus,
        notificationState: NotificationAuthorizationState = .unknown
    ) -> Panel {
        let l10n = L10n(language: language)
        var buttons: [ActionButton] = [
            ActionButton(action: .permissions, title: l10n.aboutPermissionsButton),
            ActionButton(action: .selfCheck, title: l10n.runSelfCheck),
            ActionButton(action: .copyDiagnostics, title: l10n.copyDiagnostics),
            ActionButton(action: .openGitHub, title: l10n.aboutGitHubButton),
        ]
        let isNotificationDenied = notificationState == .denied
        if isNotificationDenied {
            buttons.append(ActionButton(
                action: .openNotificationSettings,
                title: l10n.openNotificationSettings
            ))
        }
        return Panel(
            windowTitle: l10n.about(appName: appName, version: version),
            appName: appName,
            version: l10n.aboutVersion(version: version, build: build),
            description: l10n.aboutDescription,
            permissionStatus: l10n.permissionStatusText(permissionStatus),
            notificationStatus: l10n.notificationStatusText(notificationState),
            notificationHint: isNotificationDenied ? l10n.notificationDeniedHint : nil,
            buttons: buttons,
            diagnosticsCopied: l10n.aboutDiagnosticsCopied
        )
    }
}
