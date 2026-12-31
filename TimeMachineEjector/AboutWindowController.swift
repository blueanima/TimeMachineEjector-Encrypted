//
//  AboutWindowController.swift
//  TimeMachineEjector Encrypted
//
//  v1.3.3 菜单栏精简后的「关于」主窗口：应用图标、名称与版本、简短说明、
//  完全磁盘访问权限状态，以及权限检查 / 运行自检 / 复制诊断信息 / 项目主页四个入口。
//  v1.4.0：新增系统通知授权状态行；系统通知为 denied 时显示引导提示与「打开通知设置」按钮。
//  所有外部动作均通过闭包注入，便于单元测试不打开真实窗口、不弹窗、不调用 NSWorkspace。
//

import AppKit

@MainActor
final class AboutWindowController: NSWindowController {
    /// 四个按钮的闭包依赖（由 AppDelegate 注入）。
    private var handlers = AboutPanelModel.ActionHandlers()

    var onPermissions: (() -> Void)? {
        get { handlers.onPermissions }
        set { handlers.onPermissions = newValue }
    }

    var onSelfCheck: (() -> Void)? {
        get { handlers.onSelfCheck }
        set { handlers.onSelfCheck = newValue }
    }

    var onCopyDiagnostics: (() -> Void)? {
        get { handlers.onCopyDiagnostics }
        set { handlers.onCopyDiagnostics = newValue }
    }

    var onOpenGitHub: (() -> Void)? {
        get { handlers.onOpenGitHub }
        set { handlers.onOpenGitHub = newValue }
    }

    /// v1.4.0：系统通知 denied 时「打开通知设置」按钮的闭包。
    var onOpenNotificationSettings: (() -> Void)? {
        get { handlers.onOpenNotificationSettings }
        set { handlers.onOpenNotificationSettings = newValue }
    }

    /// 窗口关闭回调；AppDelegate 借此释放对控制器的强引用。
    var onClose: (() -> Void)?

    private let appName: String
    private let appVersion: String
    private let appBuild: String
    private var permissionStatus: FullDiskAccessStatus = .unknown
    private var notificationState: NotificationAuthorizationState = .unknown

    private let iconView = NSImageView()
    private let appNameLabel = NSTextField(labelWithString: "")
    private let versionLabel = NSTextField(labelWithString: "")
    private let descriptionLabel = NSTextField(wrappingLabelWithString: "")
    private let permissionStatusLabel = NSTextField(labelWithString: "")
    private let notificationStatusLabel = NSTextField(labelWithString: "")
    private let notificationHintLabel = NSTextField(wrappingLabelWithString: "")
    private let notificationSettingsButton = NSButton(title: "", target: nil, action: nil)
    private let permissionsButton = NSButton(title: "", target: nil, action: nil)
    private let selfCheckButton = NSButton(title: "", target: nil, action: nil)
    private let copyDiagnosticsButton = NSButton(title: "", target: nil, action: nil)
    private let openGitHubButton = NSButton(title: "", target: nil, action: nil)
    private let feedbackLabel = NSTextField(labelWithString: "")
    private var contentStack: NSStackView?

    private static let fallbackAppName = "TimeMachineEjector Encrypted"
    private static let contentWidth: CGFloat = 420
    private static let horizontalInset: CGFloat = 20
    private static let textWidth: CGFloat = contentWidth - horizontalInset * 2
    private static let buttonWidth: CGFloat = 176

    init() {
        let bundle = Bundle.main
        self.appName = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String ?? Self.fallbackAppName
        self.appVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        self.appBuild = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.contentWidth, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        buildLayout()
        refreshLocalization()
        resizeToFit()
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("AboutWindowController 仅支持代码创建")
    }

    /// 权限状态变化时刷新窗口展示（启动、授权恢复或打开关于窗口时调用）。
    func update(status: FullDiskAccessStatus) {
        guard status != permissionStatus else { return }
        permissionStatus = status
        applyPanel()
    }

    /// 系统通知授权状态变化时刷新窗口展示（打开关于窗口、从系统设置返回或切换通知开关时调用）。
    func updateNotifications(_ state: NotificationAuthorizationState) {
        guard state != notificationState else { return }
        notificationState = state
        applyPanel()
    }

    /// 语言切换时按当前语言重新应用所有文案。
    func refreshLocalization() {
        applyPanel()
    }

    /// 诊断信息成功复制到剪贴板后，在按钮下方给出短暂反馈。
    func showDiagnosticsCopied() {
        feedbackLabel.isHidden = false
        resizeToFit()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.feedbackLabel.isHidden = true
        }
    }

    // MARK: - 布局

    private func buildLayout() {
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 64).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 64).isActive = true
        if let appIcon = NSApp.applicationIconImage {
            iconView.image = appIcon
        }

        appNameLabel.font = .boldSystemFont(ofSize: 17)
        versionLabel.font = .systemFont(ofSize: 12)
        versionLabel.textColor = .secondaryLabelColor
        descriptionLabel.font = .systemFont(ofSize: 12)
        descriptionLabel.textColor = .secondaryLabelColor
        permissionStatusLabel.font = .boldSystemFont(ofSize: 12)
        notificationStatusLabel.font = .boldSystemFont(ofSize: 12)
        notificationHintLabel.font = .systemFont(ofSize: 11)
        notificationHintLabel.textColor = .secondaryLabelColor
        notificationHintLabel.isHidden = true
        notificationSettingsButton.isHidden = true
        feedbackLabel.font = .systemFont(ofSize: 11)
        feedbackLabel.textColor = .secondaryLabelColor
        feedbackLabel.isHidden = true

        let buttons = [
            permissionsButton, selfCheckButton, copyDiagnosticsButton, openGitHubButton, notificationSettingsButton
        ]
        for button in buttons {
            button.bezelStyle = .rounded
            button.widthAnchor.constraint(equalToConstant: Self.buttonWidth).isActive = true
        }
        permissionsButton.target = self
        permissionsButton.action = #selector(permissionsClicked(_:))
        selfCheckButton.target = self
        selfCheckButton.action = #selector(selfCheckClicked(_:))
        copyDiagnosticsButton.target = self
        copyDiagnosticsButton.action = #selector(copyDiagnosticsClicked(_:))
        openGitHubButton.target = self
        openGitHubButton.action = #selector(openGitHubClicked(_:))
        notificationSettingsButton.target = self
        notificationSettingsButton.action = #selector(notificationSettingsClicked(_:))

        let headerText = NSStackView(views: [appNameLabel, versionLabel])
        headerText.orientation = .vertical
        headerText.alignment = .leading
        headerText.spacing = 4

        let header = NSStackView(views: [iconView, headerText])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 12

        let firstRow = NSStackView(views: [permissionsButton, selfCheckButton])
        firstRow.orientation = .horizontal
        firstRow.spacing = 10
        let secondRow = NSStackView(views: [copyDiagnosticsButton, openGitHubButton])
        secondRow.orientation = .horizontal
        secondRow.spacing = 10

        let stack = NSStackView(views: [
            header, descriptionLabel, permissionStatusLabel, notificationStatusLabel,
            notificationHintLabel, notificationSettingsButton, firstRow, secondRow, feedbackLabel
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        guard let contentView = window?.contentView else { return }
        contentStack = stack
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Self.horizontalInset),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.horizontalInset),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Self.horizontalInset),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -Self.horizontalInset),
        ])

        for label in [descriptionLabel, notificationHintLabel, feedbackLabel] {
            label.maximumNumberOfLines = 0
            label.lineBreakMode = .byWordWrapping
            label.preferredMaxLayoutWidth = Self.textWidth
            label.widthAnchor.constraint(equalToConstant: Self.textWidth).isActive = true
        }
    }

    private func resizeToFit() {
        guard let window else { return }
        window.contentView?.layoutSubtreeIfNeeded()
        let contentHeight = contentStack.map { $0.fittingSize.height } ?? 0
        let height = max(260, contentHeight + Self.horizontalInset * 2)
        window.setContentSize(NSSize(width: Self.contentWidth, height: height))
    }

    // MARK: - 文案

    private func applyPanel() {
        let panel = AboutPanelModel.make(
            language: L10n.currentLanguage,
            appName: appName,
            version: appVersion,
            build: appBuild,
            permissionStatus: permissionStatus,
            notificationState: notificationState
        )
        window?.title = panel.windowTitle
        appNameLabel.stringValue = panel.appName
        versionLabel.stringValue = panel.version
        descriptionLabel.stringValue = panel.description
        permissionStatusLabel.stringValue = panel.permissionStatus
        permissionStatusLabel.textColor = statusColor
        notificationStatusLabel.stringValue = panel.notificationStatus
        notificationStatusLabel.textColor = notificationStatusColor
        notificationHintLabel.stringValue = panel.notificationHint ?? ""
        notificationHintLabel.isHidden = panel.notificationHint == nil
        feedbackLabel.stringValue = panel.diagnosticsCopied
        let showsNotificationSettings = panel.buttons.contains { $0.action == .openNotificationSettings }
        notificationSettingsButton.isHidden = !showsNotificationSettings
        for button in panel.buttons {
            switch button.action {
            case .permissions: permissionsButton.title = button.title
            case .selfCheck: selfCheckButton.title = button.title
            case .copyDiagnostics: copyDiagnosticsButton.title = button.title
            case .openGitHub: openGitHubButton.title = button.title
            case .openNotificationSettings: notificationSettingsButton.title = button.title
            }
        }
        resizeToFit()
    }

    private var notificationStatusColor: NSColor {
        switch notificationState {
        case .authorized, .provisional, .ephemeral:
            .systemGreen
        case .denied:
            .systemOrange
        case .unknown, .notDetermined:
            .secondaryLabelColor
        }
    }

    private var statusColor: NSColor {
        switch permissionStatus {
        case .granted:
            .systemGreen
        case .denied:
            .systemOrange
        case .unknown:
            .secondaryLabelColor
        }
    }

    // MARK: - 动作

    private func hideFeedback() {
        feedbackLabel.isHidden = true
    }

    @objc private func permissionsClicked(_ sender: Any?) {
        hideFeedback()
        handlers.perform(.permissions)
    }

    @objc private func selfCheckClicked(_ sender: Any?) {
        hideFeedback()
        handlers.perform(.selfCheck)
    }

    @objc private func copyDiagnosticsClicked(_ sender: Any?) {
        hideFeedback()
        handlers.perform(.copyDiagnostics)
    }

    @objc private func openGitHubClicked(_ sender: Any?) {
        hideFeedback()
        handlers.perform(.openGitHub)
    }

    @objc private func notificationSettingsClicked(_ sender: Any?) {
        hideFeedback()
        handlers.perform(.openNotificationSettings)
    }
}

extension AboutWindowController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        hideFeedback()
        onClose?()
    }
}
