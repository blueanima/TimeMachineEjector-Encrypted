//
//  PermissionWindowController.swift
//  TimeMachineEjector Encrypted
//
//  完全磁盘访问权限的指引式引导窗口。应用是 LSUIElement 菜单栏程序，需自建 NSWindow。
//

import AppKit

@MainActor
final class PermissionWindowController: NSWindowController {
    /// 用户点击「打开系统设置」。
    var onOpenSettings: (() -> Void)?
    /// 用户点击「重新检测」。
    var onRecheck: (() -> Void)?
    /// 引导窗口关闭（标题栏关闭按钮或「稍后/关闭」按钮）。
    var onClose: (() -> Void)?

    private var status: FullDiskAccessStatus = .unknown
    /// 自动弹出时第三个按钮为「稍后」，从菜单打开时为「关闭」。
    private var showsLaterButton = false

    private let headlineLabel = NSTextField(wrappingLabelWithString: "")
    private let explanationLabel = NSTextField(wrappingLabelWithString: "")
    private let stepsTitleLabel = NSTextField(labelWithString: "")
    private let stepLabels = (0..<3).map { _ in NSTextField(wrappingLabelWithString: "") }
    private let statusLabel = NSTextField(labelWithString: "")
    private let openSettingsButton = NSButton(title: "", target: nil, action: nil)
    private let recheckButton = NSButton(title: "", target: nil, action: nil)
    private let closeButton = NSButton(title: "", target: nil, action: nil)
    private let suppressCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)

    /// 内容区宽度；窗口高度按文案自动计算（约 520×420）。
    private static let contentWidth: CGFloat = 520
    private static let horizontalInset: CGFloat = 20
    private static let textWidth: CGFloat = contentWidth - horizontalInset * 2

    private var contentStack: NSStackView?

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.contentWidth, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = false
        super.init(window: window)
        // 关闭（含标题栏红色按钮）时通知外部停止权限返回监听与轮询
        window.delegate = self
        buildLayout()
        applyStrings()
        resizeToFit()
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("PermissionWindowController 仅支持代码创建")
    }

    /// 更新权限状态与语言；`showsLater` 为 true 表示启动时自动弹出。
    func update(status: FullDiskAccessStatus, showsLater: Bool) {
        self.status = status
        self.showsLaterButton = showsLater
        applyStrings()
    }

    /// 仅按当前语言重新应用文案（语言切换时调用）。
    func updateLocalization() {
        applyStrings()
    }

    // MARK: - 布局

    private func buildLayout() {
        headlineLabel.font = .boldSystemFont(ofSize: 15)
        explanationLabel.font = .systemFont(ofSize: 12)
        explanationLabel.textColor = .secondaryLabelColor
        stepsTitleLabel.font = .boldSystemFont(ofSize: 13)
        statusLabel.font = .boldSystemFont(ofSize: 13)
        for label in stepLabels {
            label.font = .systemFont(ofSize: 12)
        }

        openSettingsButton.bezelStyle = .rounded
        openSettingsButton.target = self
        openSettingsButton.action = #selector(openSystemSettings(_:))
        openSettingsButton.keyEquivalent = "\r"
        recheckButton.bezelStyle = .rounded
        recheckButton.target = self
        recheckButton.action = #selector(recheckStatus(_:))
        closeButton.bezelStyle = .rounded
        closeButton.target = self
        closeButton.action = #selector(closeWindow(_:))
        suppressCheckbox.target = self
        suppressCheckbox.action = #selector(toggleSuppressPrompt(_:))

        let buttonRow = NSStackView(views: [openSettingsButton, recheckButton, closeButton])
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.spacing = 10

        let stack = NSStackView(views: [headlineLabel, explanationLabel, stepsTitleLabel] + stepLabels + [statusLabel, buttonRow, suppressCheckbox])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false

        guard let contentView = window?.contentView else {
            return
        }
        contentStack = stack
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Self.horizontalInset),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.horizontalInset),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Self.horizontalInset),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -Self.horizontalInset),
        ])

        // 换行标签需要显式宽度才能正确计算高度
        for label in [headlineLabel, explanationLabel] + stepLabels {
            label.maximumNumberOfLines = 0
            label.lineBreakMode = .byWordWrapping
            label.preferredMaxLayoutWidth = Self.textWidth
            label.widthAnchor.constraint(equalToConstant: Self.textWidth).isActive = true
        }
    }

    /// 按当前文案重新计算窗口高度。
    private func resizeToFit() {
        guard let window else { return }
        window.contentView?.layoutSubtreeIfNeeded()
        let contentHeight = contentStack.map { $0.fittingSize.height } ?? 0
        let height = max(320, contentHeight + Self.horizontalInset * 2)
        window.setContentSize(NSSize(width: Self.contentWidth, height: height))
    }

    // MARK: - 文案

    private func applyStrings() {
        let l10n = L10n.current
        window?.title = l10n.permissionWindowTitle
        headlineLabel.stringValue = l10n.permissionHeadline
        explanationLabel.stringValue = l10n.permissionExplanation
        stepsTitleLabel.stringValue = l10n.permissionStepsTitle
        let steps = l10n.permissionSteps
        for (index, label) in stepLabels.enumerated() where index < steps.count {
            label.stringValue = steps[index]
        }
        statusLabel.stringValue = l10n.permissionStatusText(status)
        statusLabel.textColor = statusColor
        openSettingsButton.title = l10n.openSystemSettings
        recheckButton.title = l10n.recheckPermission
        closeButton.title = showsLaterButton && status != .granted ? l10n.laterButton : l10n.closeButton
        suppressCheckbox.title = l10n.suppressPermissionPrompt
        suppressCheckbox.state = Settings.suppressFullDiskAccessPrompt ? .on : .off
        resizeToFit()
    }

    private var statusColor: NSColor {
        switch status {
        case .granted:
            .systemGreen
        case .denied:
            .systemOrange
        case .unknown:
            .secondaryLabelColor
        }
    }

    // MARK: - 动作

    @objc private func openSystemSettings(_ sender: Any?) {
        onOpenSettings?()
    }

    @objc private func recheckStatus(_ sender: Any?) {
        onRecheck?()
    }

    @objc private func closeWindow(_ sender: Any?) {
        window?.close()
    }

    @objc private func toggleSuppressPrompt(_ sender: NSButton) {
        Settings.suppressFullDiskAccessPrompt = sender.state == .on
    }
}

extension PermissionWindowController: NSWindowDelegate {
    /// 无论点关闭按钮还是标题栏红色按钮，都走同一回调（`closeWindow(_:)` 调用的 `window?.close()` 也会到这里）。
    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}

// MARK: - 权限引导「回到前台」协调

/// 用户从权限引导窗口跳转「系统设置 → 完全磁盘访问权限」后，
/// 把应用与引导窗口自动带回前台并刷新权限状态。
///
/// 应用是 LSUIElement 菜单栏程序：系统设置关闭后焦点不会回到本应用，
/// `NSApplication.didBecomeActiveNotification` 不触发，所以需要独立监听：
/// 1. 通知：系统设置进程退出（`NSWorkspace.didTerminateApplicationNotification`）——
///    用户授权后通常直接退出系统设置；
/// 2. 轮询兜底：用户可能只关闭系统设置窗口而不退出进程；轮询仅在权限引导窗口可见期间有效，
///    窗口关闭或应用退出时停止并注销，避免泄漏。
///
/// 两个外部来源都通过闭包注入，单测不依赖真实 NSWorkspace 通知与真实计时器。
@MainActor
final class PermissionReturnWatcher {
    /// 权限状态探测（默认 `FullDiskAccess.status()`，单测注入固定序列）。
    typealias StatusProvider = @MainActor () -> FullDiskAccessStatus
    /// 注册「系统设置进程退出」监听，返回注销闭包。
    typealias TerminationObserving = @MainActor (_ handler: @escaping @MainActor () -> Void) -> (@MainActor () -> Void)
    /// 启动固定间隔轮询，返回停止闭包。
    typealias Polling = @MainActor (_ interval: TimeInterval, _ handler: @escaping @MainActor () -> Void) -> (@MainActor () -> Void)

    /// 系统设置（macOS 13 及更高，含 macOS 26）的 bundle id。
    /// `nonisolated`：供 init 默认参数与 Sendable 通知闭包直接引用，避免主 actor 隔离警告。
    nonisolated static let systemSettingsBundleID = "com.apple.systempreferences"
    /// 轮询间隔：1 秒，足以在用户授权后立刻刷新且开销可忽略。
    nonisolated static let defaultPollInterval: TimeInterval = 1.0

    private let pollInterval: TimeInterval
    private let statusProvider: StatusProvider
    private let observeTermination: TerminationObserving
    private let startPolling: Polling
    /// 需要重新探测并刷新权限状态（更新状态文案、清除 sandboxDenied 失败提示）。
    private let onRefresh: @MainActor () -> Void
    /// 把应用与权限引导窗口带回前台。
    private let onReturnToForeground: @MainActor () -> Void

    private var stopTerminationObserver: (@MainActor () -> Void)?
    private var stopPolling: (@MainActor () -> Void)?
    private var lastKnownStatus: FullDiskAccessStatus = .unknown

    init(
        pollInterval: TimeInterval = PermissionReturnWatcher.defaultPollInterval,
        statusProvider: @escaping StatusProvider = { FullDiskAccess.status() },
        observeTermination: TerminationObserving? = nil,
        startPolling: Polling? = nil,
        onRefresh: @escaping @MainActor () -> Void,
        onReturnToForeground: @escaping @MainActor () -> Void
    ) {
        self.pollInterval = pollInterval
        self.statusProvider = statusProvider
        self.observeTermination = observeTermination ?? Self.workspaceTerminationObserver
        self.startPolling = startPolling ?? Self.timerPoller
        self.onRefresh = onRefresh
        self.onReturnToForeground = onReturnToForeground
    }

    /// 是否已注册系统设置退出监听（单测断言重复点击不重复注册）。
    var isObservingTermination: Bool {
        stopTerminationObserver != nil
    }

    /// 是否正在轮询（单测断言窗口关闭/授权后停止轮询）。
    var isPolling: Bool {
        stopPolling != nil
    }

    /// 用户点击「打开系统设置」后调用；重复调用不会重复注册监听或轮询。
    func startWatching(initialStatus: FullDiskAccessStatus) {
        lastKnownStatus = initialStatus
        if stopTerminationObserver == nil {
            stopTerminationObserver = observeTermination { [weak self] in
                self?.handleSystemSettingsExited()
            }
        }
        if stopPolling == nil {
            stopPolling = startPolling(pollInterval) { [weak self] in
                self?.handlePollTick()
            }
        }
    }

    /// 同步外部刷新到的状态，避免下一次轮询把同一变化再上报一次。
    /// 外部已确认授权到位（`.granted`）时顺带停止轮询，避免权限窗口仍开着时后台空转；
    /// 这里只停轮询，不触发刷新/置前回调（刷新由调用方自己完成）。
    func record(status: FullDiskAccessStatus) {
        lastKnownStatus = status
        if status == .granted {
            stopPollingOnly()
        }
    }

    /// 停止全部监听与轮询（权限引导窗口关闭、应用退出时调用）。
    func stop() {
        stopPollingOnly()
        stopTerminationObserver?()
        stopTerminationObserver = nil
    }

    // MARK: - 事件处理

    /// 系统设置进程退出：用户授权后通常直接退出系统设置。
    /// 无论状态是否变化都要刷新文案并置前——这正是「关掉系统设置后应用自动回到前台」的场景。
    private func handleSystemSettingsExited() {
        // 已注销（窗口关闭/应用退出后）迟到的通知不再处理
        guard isObservingTermination else { return }
        let status = statusProvider()
        lastKnownStatus = status
        onRefresh()
        onReturnToForeground()
        if status == .granted {
            // 已授权，无需继续轮询兜底
            stopPollingOnly()
        }
    }

    /// 轮询兜底：用户可能只关闭系统设置窗口而不退出进程，此时 didTerminate 不会触发。
    private func handlePollTick() {
        // 已停止轮询后迟到的 tick 不再处理
        guard isPolling else { return }
        let status = statusProvider()
        guard status != lastKnownStatus else { return }
        lastKnownStatus = status
        onRefresh()
        if status == .granted {
            // 授权到位：把应用与窗口带回前台，并停止轮询
            onReturnToForeground()
            stopPollingOnly()
        }
    }

    private func stopPollingOnly() {
        stopPolling?()
        stopPolling = nil
    }

    // MARK: - 默认实现（真实 NSWorkspace 通知 / Timer）

    /// 监听系统设置进程退出。仅当退出进程的 bundle id 为 `com.apple.systempreferences` 时触发。
    private static let workspaceTerminationObserver: TerminationObserving = { handler in
        let center = NSWorkspace.shared.notificationCenter
        let token = center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { notification in
            let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard application?.bundleIdentifier == systemSettingsBundleID else { return }
            Task { @MainActor in
                handler()
            }
        }
        return { center.removeObserver(token) }
    }

    /// 1 秒重复定时器；加入 common modes，菜单/窗口跟踪期间也不会停摆。
    private static let timerPoller: Polling = { interval, handler in
        let timer = Timer(timeInterval: interval, repeats: true) { _ in
            Task { @MainActor in
                handler()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        return { timer.invalidate() }
    }
}
