//
//  NotificationService.swift
//  TimeMachineEjector Encrypted
//
//  系统通知的策略与封装。真正的 UNUserNotificationCenter 只在非测试环境由 AppDelegate 延迟创建。
//

import Foundation
import os
import UserNotifications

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
        UNUserNotificationCenter.current().delegate = self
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
