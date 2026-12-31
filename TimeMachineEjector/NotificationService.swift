//
//  NotificationService.swift
//  TimeMachineEjector Encrypted
//
//  系统通知的策略与封装。真正的 UNUserNotificationCenter 只在非测试环境由 AppDelegate 延迟创建。
//  v1.4.0：新增通知授权状态枚举、授权状态异步查询与系统设置深链，供「关于」窗口状态行与引导使用。
//

import Foundation
import os
import UserNotifications

/// 系统通知授权状态（与 `UNAuthorizationStatus` 对应的纯枚举，可单测映射）。
enum NotificationAuthorizationState: String, Equatable, CaseIterable {
    /// 尚未查询成功或无法判断（测试环境/查询失败）。
    case unknown
    /// 尚未请求过授权。
    case notDetermined
    /// 用户已明确拒绝系统通知。
    case denied
    /// 已授权。
    case authorized
    /// 临时授权（静默送达通知中心）。
    case provisional
    /// App Clip 等临时授权。
    case ephemeral

    /// 从系统 `UNAuthorizationStatus` 映射。
    init(status: UNAuthorizationStatus) {
        self.init(rawStatus: status.rawValue)
    }

    /// 从 `UNAuthorizationStatus` 的原始整数值映射；未知值归为 `unknown`。
    init(rawStatus: Int) {
        switch rawStatus {
        case 0: self = .notDetermined
        case 1: self = .denied
        case 2: self = .authorized
        case 3: self = .provisional
        case 4: self = .ephemeral
        default: self = .unknown
        }
    }

    /// 仅用于日志与诊断信息，不含任何敏感信息。
    var logName: String { rawValue }

    /// 是否被系统明确拒绝（关于窗口需要给出引导与打开设置入口）。
    var isDenied: Bool { self == .denied }

    /// 是否可以发送系统通知。
    var allowsNotifications: Bool {
        switch self {
        case .authorized, .provisional, .ephemeral:
            true
        case .unknown, .notDetermined, .denied:
            false
        }
    }
}

/// 「系统设置 → 通知」的深链，新系统优先，旧系统回退。
enum NotificationSettingsLink {
    static let urls: [String] = [
        "x-apple.systempreferences:com.apple.Notifications-Settings.extension",
        "x-apple.systempreferences:com.apple.preference.notifications",
    ]
}

/// 纯策略：同一 key 在去重窗口内只通知一次。
enum NotificationPolicy {
    static let defaultDedupeWindow: TimeInterval = 30 * 60

    static func shouldNotify(
        key: String,
        now: Date,
        lastSent: inout [String: Date],
        dedupeWindow: TimeInterval = defaultDedupeWindow
    ) -> Bool {
        if let last = lastSent[key], now.timeIntervalSince(last) < dedupeWindow {
            return false
        }
        lastSent[key] = now
        return true
    }
}

/// `UNUserNotificationCenter` 的薄封装。仅在前台也显示 banner 与声音；点击通知时回调 `userInfo["open"]`。
final class UserNotificationService: NSObject, UNUserNotificationCenterDelegate {
    /// 点击通知时回调 `userInfo["open"]`（"failure" / "selfcheck" / "update"）。
    var onOpen: (@MainActor (String) -> Void)?

    private let requestedLock = OSAllocatedUnfairLock(initialState: false)

    override init() {
        super.init()
        if !Self.isRunningTests {
            UNUserNotificationCenter.current().delegate = self
        }
    }

    /// 是否处于单元测试环境（不触碰真实通知中心）。
    /// 独立 `xcrun xctest` 运行时环境变量可能缺失，因此同时检查 XCTest 框架是否已加载。
    private static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    /// 查询当前系统通知授权状态。仅非测试环境访问真实 `UNUserNotificationCenter`；
    /// 测试环境直接返回 `.unknown`，避免异步挂起或副作用。
    func fetchAuthorizationState() async -> NotificationAuthorizationState {
        guard !Self.isRunningTests else { return .unknown }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return NotificationAuthorizationState(status: settings.authorizationStatus)
    }

    /// 可注入设置提供者的异步查询入口，供单测覆盖映射与异步路径。
    static func fetchAuthorizationState(
        settingsProvider: () async -> UNAuthorizationStatus
    ) async -> NotificationAuthorizationState {
        NotificationAuthorizationState(status: await settingsProvider())
    }

    /// 首次需要发通知时才请求授权，避免启动时弹系统授权框。
    func requestAuthorizationIfNeeded() {
        let alreadyRequested = requestedLock.withLock { requested -> Bool in
            defer { requested = true }
            return requested
        }
        guard !alreadyRequested else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error {
                AppLogger.error("Notification authorization failed: \(error.localizedDescription)")
            } else {
                AppLogger.notice("Notification authorization granted: \(granted)")
            }
        }
    }

    func post(id: String, title: String, body: String, userInfo: [String: String] = [:]) {
        requestAuthorizationIfNeeded()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if !userInfo.isEmpty {
            content.userInfo = userInfo
        }
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                AppLogger.error("Couldn't post notification: \(error.localizedDescription)")
            }
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let open = response.notification.request.content.userInfo["open"] as? String ?? ""
        let callback = onOpen
        await MainActor.run {
            callback?(open)
        }
    }
}
