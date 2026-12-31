//
//  V140NotificationTests.swift
//  TimeMachineEjectorTests
//
//  v1.4.0 巡检改进 1：通知授权状态映射、中英文案、「关于」窗口通知状态行与 denied 引导入口。
//  不实例化 AppDelegate、不打开真实窗口、不访问真实 UNUserNotificationCenter（测试环境返回 unknown）。
//

import Foundation
import UserNotifications
import XCTest
@testable import TimeMachineEjector

final class V140NotificationTests: XCTestCase {
    private let appName = "TimeMachineEjector Encrypted"

    // MARK: - 授权状态映射

    func testNotificationAuthorizationStateMapsRawStatuses() {
        XCTAssertEqual(NotificationAuthorizationState(rawStatus: 0), .notDetermined)
        XCTAssertEqual(NotificationAuthorizationState(rawStatus: 1), .denied)
        XCTAssertEqual(NotificationAuthorizationState(rawStatus: 2), .authorized)
        XCTAssertEqual(NotificationAuthorizationState(rawStatus: 3), .provisional)
        XCTAssertEqual(NotificationAuthorizationState(rawStatus: 4), .ephemeral)
        // 未来系统新增的未知状态归为 unknown，不误报为已授权/被拒
        XCTAssertEqual(NotificationAuthorizationState(rawStatus: 99), .unknown)
    }

    func testNotificationAuthorizationStateMapsSystemStatus() {
        XCTAssertEqual(NotificationAuthorizationState(status: .notDetermined), .notDetermined)
        XCTAssertEqual(NotificationAuthorizationState(status: .denied), .denied)
        XCTAssertEqual(NotificationAuthorizationState(status: .authorized), .authorized)
        XCTAssertEqual(NotificationAuthorizationState(status: .provisional), .provisional)
        // UNAuthorizationStatus.ephemeral 在 macOS 上不可用，其原始值映射已在上方测试覆盖
    }

    func testNotificationAuthorizationStateFlagsAndLogNames() {
        XCTAssertTrue(NotificationAuthorizationState.denied.isDenied)
        XCTAssertFalse(NotificationAuthorizationState.authorized.isDenied)
        XCTAssertTrue(NotificationAuthorizationState.authorized.allowsNotifications)
        XCTAssertTrue(NotificationAuthorizationState.provisional.allowsNotifications)
        XCTAssertTrue(NotificationAuthorizationState.ephemeral.allowsNotifications)
        XCTAssertFalse(NotificationAuthorizationState.denied.allowsNotifications)
        XCTAssertFalse(NotificationAuthorizationState.notDetermined.allowsNotifications)
        XCTAssertFalse(NotificationAuthorizationState.unknown.allowsNotifications)
        XCTAssertEqual(NotificationAuthorizationState.unknown.logName, "unknown")
        XCTAssertEqual(NotificationAuthorizationState.denied.logName, "denied")
        XCTAssertEqual(
            Set(NotificationAuthorizationState.allCases.map(\.logName)).count,
            NotificationAuthorizationState.allCases.count
        )
    }

    func testFetchAuthorizationStateUsesInjectedSettingsProvider() async {
        let denied = await UserNotificationService.fetchAuthorizationState { .denied }
        XCTAssertEqual(denied, .denied)
        let authorized = await UserNotificationService.fetchAuthorizationState { .authorized }
        XCTAssertEqual(authorized, .authorized)
        let provisional = await UserNotificationService.fetchAuthorizationState { .provisional }
        XCTAssertEqual(provisional, .provisional)
    }

    func testFetchAuthorizationStateInTestEnvironmentReturnsUnknownWithoutBlocking() async {
        // 测试环境不访问真实通知中心，直接返回 unknown，避免异步挂起或系统授权框
        let service = UserNotificationService()
        let state = await service.fetchAuthorizationState()
        XCTAssertEqual(state, .unknown)
    }

    // MARK: - 双语文案

    func testNotificationStatusTextInBothLanguages() {
        let zh = L10n(language: .zhHans)
        let en = L10n(language: .english)
        let expected: [(NotificationAuthorizationState, String, String)] = [
            (.authorized, "系统通知：已授权", "Notifications: Authorized"),
            (.denied, "系统通知：未授权", "Notifications: Not Authorized"),
            (.notDetermined, "系统通知：尚未请求", "Notifications: Not Requested Yet"),
            (.provisional, "系统通知：临时允许", "Notifications: Provisional"),
            (.ephemeral, "系统通知：临时授权", "Notifications: Ephemeral"),
            (.unknown, "系统通知：未知（无法检测）", "Notifications: Unknown (Could Not Detect)"),
        ]
        for (state, zhText, enText) in expected {
            XCTAssertEqual(zh.notificationStatusText(state), zhText)
            XCTAssertEqual(en.notificationStatusText(state), enText)
            XCTAssertNotEqual(zhText, enText)
        }
    }

    func testNotificationDeniedStringsInBothLanguages() {
        let zh = L10n(language: .zhHans)
        let en = L10n(language: .english)
        XCTAssertFalse(zh.notificationDeniedHint.isEmpty)
        XCTAssertFalse(en.notificationDeniedHint.isEmpty)
        XCTAssertNotEqual(zh.notificationDeniedHint, en.notificationDeniedHint)
        XCTAssertEqual(zh.openNotificationSettings, "打开通知设置")
        XCTAssertEqual(en.openNotificationSettings, "Open Notification Settings")
        XCTAssertEqual(zh.notificationDeniedAlertTitle, "系统通知未授权")
        XCTAssertEqual(en.notificationDeniedAlertTitle, "Notifications Are Not Allowed")
        XCTAssertTrue(zh.notificationDeniedAlertMessage(appName: appName).contains(appName))
        XCTAssertTrue(en.notificationDeniedAlertMessage(appName: appName).contains(appName))
        XCTAssertNotEqual(
            zh.notificationDeniedAlertMessage(appName: appName),
            en.notificationDeniedAlertMessage(appName: appName)
        )
    }

    func testNotificationSettingsLinkPointsToNotifications() {
        let urls = NotificationSettingsLink.urls
        XCTAssertEqual(urls.count, 2)
        XCTAssertTrue(urls.allSatisfy { $0.hasPrefix("x-apple.systempreferences:") })
        XCTAssertTrue(urls[0].contains("Notifications-Settings.extension"))
        XCTAssertTrue(urls[1].contains("preference.notifications"))
    }

    // MARK: - 关于窗口

    private func panel(
        language: ResolvedLanguage,
        notificationState: NotificationAuthorizationState
    ) -> AboutPanelModel.Panel {
        AboutPanelModel.make(
            language: language,
            appName: appName,
            version: "1.4.0",
            build: "17",
            permissionStatus: .granted,
            notificationState: notificationState
        )
    }

    func testAboutPanelShowsNotificationStatusLineForEveryState() {
        for language in [ResolvedLanguage.zhHans, .english] {
            let l10n = L10n(language: language)
            for state in NotificationAuthorizationState.allCases {
                let panel = panel(language: language, notificationState: state)
                XCTAssertEqual(panel.notificationStatus, l10n.notificationStatusText(state))
                if state == .denied {
                    XCTAssertEqual(panel.notificationHint, l10n.notificationDeniedHint)
                    XCTAssertEqual(
                        panel.buttons.map(\.action),
                        [.permissions, .selfCheck, .copyDiagnostics, .openGitHub, .openNotificationSettings]
                    )
                    XCTAssertEqual(panel.buttons.last?.title, l10n.openNotificationSettings)
                } else {
                    XCTAssertNil(panel.notificationHint, "state: \(state)")
                    XCTAssertEqual(
                        panel.buttons.map(\.action),
                        [.permissions, .selfCheck, .copyDiagnostics, .openGitHub],
                        "state: \(state)"
                    )
                }
            }
        }
    }

    func testAboutPanelHandlersInvokeOpenNotificationSettings() {
        var fired = 0
        var handlers = AboutPanelModel.ActionHandlers()
        handlers.onOpenNotificationSettings = { fired += 1 }
        handlers.perform(.openNotificationSettings)
        XCTAssertEqual(fired, 1)
        // 未注入闭包时不崩溃
        AboutPanelModel.ActionHandlers().perform(.openNotificationSettings)
    }

    func testDiagnosticsIncludesNotificationAuthorizationState() {
        var input = DiagnosticsReport.Input()
        input.notificationAuthorization = .denied
        let report = DiagnosticsReport.make(input)
        XCTAssertTrue(report.contains("Notification Authorization: denied"))
        // 应用内通知开关与系统授权状态分别展示，便于排查「开关开着但系统已拒绝」
        XCTAssertTrue(report.contains("Notifications: true"))

        var unknownInput = DiagnosticsReport.Input()
        unknownInput.notificationAuthorization = .unknown
        XCTAssertTrue(DiagnosticsReport.make(unknownInput).contains("Notification Authorization: unknown"))
    }
}
