//
//  MountObserverCoordinator.swift
//  TimeMachineEjector Encrypted
//
//  v1.4.0：外部卷挂载通知 observer 的轻量协调器。
//  通知中心与队列可注入，便于单测验证幂等注册、stop 移除与回调触发 refresh。
//

import AppKit

final class MountObserverCoordinator {
    private let center: NotificationCenter
    private let queue: OperationQueue?
    private let onMount: () -> Void
    private var observer: NSObjectProtocol?

    /// 当前是否已注册 observer。
    var isObserving: Bool { observer != nil }

    /// 已注册次数（仅用于测试断言幂等注册）。
    private(set) var registrationCount = 0

    /// - Parameters:
    ///   - center: 通知中心，默认 `NSWorkspace.shared.notificationCenter`；单测可注入独立实例。
    ///   - queue: 回调队列，默认主队列；单测传 nil 可同步触发。
    ///   - onMount: 收到挂载通知时的回调（AppDelegate 在这里触发 refresh）。
    init(
        center: NotificationCenter = NSWorkspace.shared.notificationCenter,
        queue: OperationQueue? = .main,
        onMount: @escaping () -> Void
    ) {
        self.center = center
        self.queue = queue
        self.onMount = onMount
    }

    deinit {
        stop()
    }

    /// 幂等注册 `NSWorkspace.didMountNotification`：重复调用只注册一次。
    func start() {
        guard observer == nil else { return }
        registrationCount += 1
        observer = center.addObserver(
            forName: NSWorkspace.didMountNotification,
            object: nil,
            queue: queue
        ) { [weak self] _ in
            self?.onMount()
        }
    }

    /// 移除 observer；未注册时为空操作。
    func stop() {
        guard let observer else { return }
        center.removeObserver(observer)
        self.observer = nil
    }
}
