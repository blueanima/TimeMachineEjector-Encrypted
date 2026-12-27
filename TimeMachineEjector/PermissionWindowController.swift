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
