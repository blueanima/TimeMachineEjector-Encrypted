//
//  AboutMenuTests.swift
//  TimeMachineEjectorTests
//
//  v1.3.3 菜单栏精简与「关于」窗口的纯逻辑单元测试：
//  不实例化 AppDelegate、不打开真实 NSWindow、不弹窗、不调用 NSWorkspace。
//

import Foundation
import XCTest
@testable import TimeMachineEjector

final class AboutMenuTests: XCTestCase {
    private let appName = "TimeMachineEjector Encrypted"
    private let version = "1.4.0"
    private let build = "17"

    private func panel(
        language: ResolvedLanguage,
        status: FullDiskAccessStatus = .granted,
        notificationState: NotificationAuthorizationState = .unknown
    ) -> AboutPanelModel.Panel {
        AboutPanelModel.make(
            language: language,
            appName: appName,
            version: version,
            build: build,
            permissionStatus: status,
            notificationState: notificationState
        )
    }

    func testMenuExcludesPermissionsSelfCheckAndDiagnostics() {
        let kinds = MainMenuModel.itemKinds
        XCTAssertFalse(kinds.contains(.permissions))
        XCTAssertFalse(kinds.contains(.selfCheck))
        XCTAssertFalse(kinds.contains(.copyDiagnostics))
        // 精简后不新增任何菜单项，仍保留核心操作与状态项
        XCTAssertTrue(kinds.contains(.about))
        XCTAssertTrue(kinds.contains(.quit))
        XCTAssertTrue(kinds.contains(.staleBackup))
        XCTAssertTrue(kinds.contains(.failure))
        XCTAssertTrue(kinds.contains(.language))
        XCTAssertEqual(MainMenuModel.entries.filter { $0 == .separator }.count, 5)
    }

    func testAboutMenuEntryOpensAboutWindowInModel() {
        XCTAssertTrue(MainMenuModel.entries.contains(.item(.about)))
        XCTAssertEqual(MainMenuModel.aboutAction, .showAboutWindow)
        XCTAssertFalse(MainMenuModel.entries.contains(.item(.permissions)))
        XCTAssertFalse(MainMenuModel.entries.contains(.item(.selfCheck)))
        XCTAssertFalse(MainMenuModel.entries.contains(.item(.copyDiagnostics)))
    }

    func testAboutPanelChineseTitlesAndFourActions() {
        let panel = panel(language: .zhHans)
        XCTAssertEqual(panel.windowTitle, "关于 \(appName) \(version)")
        XCTAssertEqual(panel.appName, appName)
        XCTAssertEqual(panel.version, "版本 \(version) (build \(build))")
        XCTAssertFalse(panel.description.isEmpty)
        XCTAssertEqual(panel.permissionStatus, "当前状态：已授权")
        XCTAssertEqual(panel.diagnosticsCopied, "已复制到剪贴板")
        XCTAssertEqual(panel.buttons.map(\.action), [
            .permissions, .selfCheck, .copyDiagnostics, .openGitHub
        ])
        XCTAssertEqual(panel.buttons.map(\.title), [
            "权限检查", "运行自检…", "复制诊断信息", "项目主页"
        ])
    }

    func testAboutPanelEnglishTitlesAndFourActions() {
        let panel = panel(language: .english)
        XCTAssertEqual(panel.windowTitle, "About \(appName) \(version)")
        XCTAssertEqual(panel.appName, appName)
        XCTAssertEqual(panel.version, "Version \(version) (build \(build))")
        XCTAssertFalse(panel.description.isEmpty)
        XCTAssertEqual(panel.permissionStatus, "Status: Granted")
        XCTAssertEqual(panel.diagnosticsCopied, "Copied to Clipboard")
        XCTAssertEqual(panel.buttons.map(\.action), [
            .permissions, .selfCheck, .copyDiagnostics, .openGitHub
        ])
        XCTAssertEqual(panel.buttons.map(\.title), [
            "Permissions", "Run Self-Check…", "Copy Diagnostics", "Project Home"
        ])
    }

    func testAboutPanelPermissionStatusDeniedAndUnknown() {
        XCTAssertEqual(panel(language: .zhHans, status: .denied).permissionStatus, "当前状态：未授权")
        XCTAssertEqual(panel(language: .english, status: .denied).permissionStatus, "Status: Not Granted")
        XCTAssertEqual(panel(language: .zhHans, status: .unknown).permissionStatus, "当前状态：未知（无法检测）")
        XCTAssertEqual(panel(language: .english, status: .unknown).permissionStatus, "Status: Unknown (Could Not Detect)")
    }

    func testInjectedAboutHandlersTriggerEachActionExactlyOnce() {
        var fired: [AboutPanelModel.Action] = []
        var handlers = AboutPanelModel.ActionHandlers()
        handlers.onPermissions = { fired.append(.permissions) }
        handlers.onSelfCheck = { fired.append(.selfCheck) }
        handlers.onCopyDiagnostics = { fired.append(.copyDiagnostics) }
        handlers.onOpenGitHub = { fired.append(.openGitHub) }
        handlers.onOpenNotificationSettings = { fired.append(.openNotificationSettings) }

        for action in AboutPanelModel.Action.allCases {
            handlers.perform(action)
        }
        XCTAssertEqual(
            fired,
            [.permissions, .selfCheck, .copyDiagnostics, .openGitHub, .openNotificationSettings]
        )

        // 未注入闭包时不应崩溃
        AboutPanelModel.ActionHandlers().perform(.selfCheck)
        AboutPanelModel.ActionHandlers().perform(.openNotificationSettings)
    }

    func testMenuAboutTitleMatchesAboutWindowTitleInBothLanguages() {
        for language in [ResolvedLanguage.zhHans, .english] {
            let l10n = L10n(language: language)
            XCTAssertEqual(l10n.about(appName: appName, version: version), panel(language: language).windowTitle)
            let titles = Dictionary(uniqueKeysWithValues: panel(language: language).buttons.map { ($0.action, $0.title) })
            XCTAssertEqual(titles[.selfCheck], l10n.runSelfCheck)
            XCTAssertEqual(titles[.copyDiagnostics], l10n.copyDiagnostics)
            XCTAssertEqual(titles[.permissions], l10n.aboutPermissionsButton)
        }
    }

    func testAboutPanelDeniedNotificationsAddsOpenSettingsButton() {
        for language in [ResolvedLanguage.zhHans, .english] {
            let denied = panel(language: language, notificationState: .denied)
            XCTAssertEqual(denied.buttons.map(\.action), [
                .permissions, .selfCheck, .copyDiagnostics, .openGitHub, .openNotificationSettings
            ])
            XCTAssertEqual(denied.buttons.last?.title, L10n(language: language).openNotificationSettings)
            XCTAssertEqual(denied.notificationHint, L10n(language: language).notificationDeniedHint)
            // 非 denied 状态不提供该按钮，窗口保持四个按钮
            for state in NotificationAuthorizationState.allCases where state != .denied {
                let normal = panel(language: language, notificationState: state)
                XCTAssertEqual(normal.buttons.map(\.action), [
                    .permissions, .selfCheck, .copyDiagnostics, .openGitHub
                ], "state: \(state)")
                XCTAssertNil(normal.notificationHint, "state: \(state)")
            }
        }
    }

    func testLegacyPermissionMenuItemLocalizationRemainsAvailable() {
        XCTAssertEqual(L10n(language: .zhHans).permissionsMenuItem, "权限检查…")
        XCTAssertEqual(L10n(language: .zhHans).permissionsMenuItemDenied, "权限检查…（未授权）")
        XCTAssertEqual(L10n(language: .english).permissionsMenuItem, "Permissions…")
        XCTAssertEqual(L10n(language: .english).permissionsMenuItemDenied, "Permissions… (Not Granted)")
    }
}
