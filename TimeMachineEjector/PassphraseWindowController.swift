//
//  PassphraseWindowController.swift
//  TimeMachineEjector Encrypted
//
//  钥匙串缺密码时的补录窗口（纯代码 NSWindow + NSSecureTextField）。
//  安全：输入内容只在内存中传给 onSubmit；不打印、不写日志、不进剪贴板，关闭时清空。
//

import AppKit

enum PassphraseSubmitResult: Equatable {
    case success
    case incorrect
    case permissionDenied
    case saveFailed
    case failed
}

@MainActor
final class PassphraseWindowController: NSWindowController, NSWindowDelegate {
    /// 提交回调：返回验证/保存结果，由 AppDelegate 注入。
    var onSubmit: ((String) async -> PassphraseSubmitResult)?
    /// 取消或关闭窗口（未成功提交）时回调。
    var onCancel: (() -> Void)?

    private var pending: PendingUnlock?
    private var isSubmitting = false

    private let headlineLabel = NSTextField(wrappingLabelWithString: "")
    private let explanationLabel = NSTextField(wrappingLabelWithString: "")
    private let passphraseField = NSSecureTextField()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private let submitButton = NSButton(title: "", target: nil, action: nil)
    private let cancelButton = NSButton(title: "", target: nil, action: nil)

    private static let contentWidth: CGFloat = 460
    private static let horizontalInset: CGFloat = 20
    private static let textWidth: CGFloat = contentWidth - horizontalInset * 2

    private var contentStack: NSStackView?

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.contentWidth, height: 240),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        buildLayout()
        applyStrings()
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("PassphraseWindowController 仅支持代码创建")
    }

    /// 打开窗口准备补录密码。
    func show(pending: PendingUnlock) {
        self.pending = pending
        passphraseField.stringValue = ""
        hideError()
        isSubmitting = false
        setControlsEnabled(true)
        applyStrings()
        window?.makeFirstResponder(passphraseField)
    }

    /// 语言切换时重新应用文案（输入框内容不清空，仅在关闭/错误/成功时清空）。
    func updateLocalization() {
        applyStrings()
    }

    // MARK: - 布局

    private func buildLayout() {
        headlineLabel.font = .boldSystemFont(ofSize: 15)
        explanationLabel.font = .systemFont(ofSize: 12)
        explanationLabel.textColor = .secondaryLabelColor
        passphraseField.font = .systemFont(ofSize: 13)
        passphraseField.translatesAutoresizingMaskIntoConstraints = false
        errorLabel.font = .systemFont(ofSize: 12)
        errorLabel.textColor = .systemRed
        errorLabel.isHidden = true

        submitButton.bezelStyle = .rounded
        submitButton.target = self
        submitButton.action = #selector(submit(_:))
        submitButton.keyEquivalent = "\r"
        cancelButton.bezelStyle = .rounded
        cancelButton.target = self
        cancelButton.action = #selector(cancel(_:))
        cancelButton.keyEquivalent = "\u{1b}"

        let buttonRow = NSStackView(views: [cancelButton, submitButton])
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.spacing = 10

        let stack = NSStackView(views: [headlineLabel, explanationLabel, passphraseField, errorLabel, buttonRow])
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
            passphraseField.widthAnchor.constraint(equalToConstant: Self.textWidth),
            passphraseField.heightAnchor.constraint(equalToConstant: 24),
        ])

        for label in [headlineLabel, explanationLabel, errorLabel] {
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
        let height = max(200, contentHeight + Self.horizontalInset * 2)
        window.setContentSize(NSSize(width: Self.contentWidth, height: height))
    }

    // MARK: - 文案

    private func applyStrings() {
        let l10n = L10n.current
        window?.title = l10n.passphraseWindowTitle
        headlineLabel.stringValue = l10n.passphraseHeadline
        explanationLabel.stringValue = l10n.passphraseExplanation(
            volumeName: pending?.volumeName,
            action: pending?.action ?? .unlockOnly
        )
        passphraseField.placeholderString = l10n.passphraseFieldPlaceholder
        submitButton.title = l10n.passphraseSubmitButton
        cancelButton.title = l10n.cancel
        resizeToFit()
    }

    private func hideError() {
        errorLabel.stringValue = ""
        errorLabel.isHidden = true
    }

    private func showError(_ message: String, color: NSColor) {
        errorLabel.stringValue = message
        errorLabel.textColor = color
        errorLabel.isHidden = false
        resizeToFit()
    }

    private func setControlsEnabled(_ enabled: Bool) {
        passphraseField.isEnabled = enabled
        submitButton.isEnabled = enabled
        cancelButton.isEnabled = enabled
    }

    // MARK: - 动作

    @objc private func submit(_ sender: Any?) {
        guard !isSubmitting, let onSubmit else { return }
        let value = passphraseField.stringValue
        guard !value.isEmpty else {
            showError(L10n.current.passphraseErrorEmpty, color: .systemRed)
            passphraseField.stringValue = ""
            window?.makeFirstResponder(passphraseField)
            return
        }
        isSubmitting = true
        setControlsEnabled(false)
        showError(L10n.current.passphraseVerifying, color: .secondaryLabelColor)
        Task { [weak self] in
            let result = await onSubmit(value)
            guard let self else { return }
            self.isSubmitting = false
            self.setControlsEnabled(true)
            switch result {
            case .success, .saveFailed:
                // 成功后立即清空输入框并关闭窗口
                self.passphraseField.stringValue = ""
                self.hideError()
                self.window?.close()
            case .incorrect:
                self.passphraseField.stringValue = ""
                self.showError(L10n.current.passphraseErrorIncorrect, color: .systemRed)
                self.window?.makeFirstResponder(self.passphraseField)
            case .permissionDenied:
                self.passphraseField.stringValue = ""
                self.showError(L10n.current.passphraseErrorPermissionDenied, color: .systemRed)
                self.window?.makeFirstResponder(self.passphraseField)
            case .failed:
                self.passphraseField.stringValue = ""
                self.showError(L10n.current.passphraseErrorFailed, color: .systemRed)
                self.window?.makeFirstResponder(self.passphraseField)
            }
        }
    }

    @objc private func cancel(_ sender: Any?) {
        passphraseField.stringValue = ""
        hideError()
        window?.close()
        onCancel?()
    }

    func windowWillClose(_ notification: Notification) {
        passphraseField.stringValue = ""
        hideError()
        if !isSubmitting {
            onCancel?()
        }
    }
}
