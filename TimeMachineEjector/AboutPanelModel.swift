//
//  AboutPanelModel.swift
//  TimeMachineEjector Encrypted
//
//  「关于」主窗口的纯逻辑模型：集中定义中英文案、权限状态展示与四个动作的分发，
//  使界面渲染与动作绑定都可在不打开真实窗口的前提下单元测试。
//

import Foundation

enum AboutPanelModel {
    /// 关于窗口提供的四个功能入口。
    enum Action: Equatable, CaseIterable {
        case permissions
        case selfCheck
        case copyDiagnostics
        case openGitHub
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
        let buttons: [ActionButton]
        let diagnosticsCopied: String
    }

    /// 四个按钮的闭包依赖；`AboutWindowController` 直接持有该结构并按下标动作分发。
    struct ActionHandlers {
        var onPermissions: (() -> Void)?
        var onSelfCheck: (() -> Void)?
        var onCopyDiagnostics: (() -> Void)?
        var onOpenGitHub: (() -> Void)?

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
            }
        }
    }

    /// 按语言、版本与 FDA 权限状态生成窗口的全部展示内容。
    static func make(
        language: ResolvedLanguage,
        appName: String,
        version: String,
        build: String,
        permissionStatus: FullDiskAccessStatus
    ) -> Panel {
        let l10n = L10n(language: language)
        return Panel(
            windowTitle: l10n.about(appName: appName, version: version),
            appName: appName,
            version: l10n.aboutVersion(version: version, build: build),
            description: l10n.aboutDescription,
            permissionStatus: l10n.permissionStatusText(permissionStatus),
            buttons: [
                ActionButton(action: .permissions, title: l10n.aboutPermissionsButton),
                ActionButton(action: .selfCheck, title: l10n.runSelfCheck),
                ActionButton(action: .copyDiagnostics, title: l10n.copyDiagnostics),
                ActionButton(action: .openGitHub, title: l10n.aboutGitHubButton),
            ],
            diagnosticsCopied: l10n.aboutDiagnosticsCopied
        )
    }
}
