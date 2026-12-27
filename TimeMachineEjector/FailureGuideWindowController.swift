//
//  FailureGuideWindowController.swift
//  TimeMachineEjector Encrypted
//
//  失败原因与修复引导窗口（纯代码 NSWindow）。关闭窗口不清除失败记录。
//

import AppKit

@MainActor
final class FailureGuideWindowController: NSWindowController {
    /// 用户点击主按钮（如「输入卷密码…」「打开系统设置」「运行自检…」）。
    var onPrimaryAction: ((FailurePrimaryAction) -> Void)?

    private var failure: BackupFailure?
    private var currentGuide: FailureGuide?

    private let headlineLabel = NSTextField(wrappingLabelWithString: "")
    private let explanationLabel = NSTextField(wrappingLabelWithString: "")
    private let detailsLabel = NSTextField(wrappingLabelWithString: "")
    private let stepsTitleLabel = NSTextField(labelWithString: "")
    private let stepLabels = (0..<4).map { _ in NSTextField(wrappingLabelWithString: "") }
    private let primaryButton = NSButton(title: "", target: nil, action: nil)
    private let closeButton = NSButton(title: "", target: nil, action: nil)

    private static let contentWidth: CGFloat = 520
    private static let horizontalInset: CGFloat = 20
    private static let textWidth: CGFloat = contentWidth - horizontalInset * 2

    private var contentStack: NSStackView?

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.contentWidth, height: 360),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = false
        super.init(window: window)
        buildLayout()
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("FailureGuideWindowController 仅支持代码创建")
    }

    /// 展示指定失败的引导；可重复调用切换内容。
    func show(failure: BackupFailure) {
        self.failure = failure
        applyStrings()
    }

    /// 语言切换后仅重新应用文案。
    func updateLocalization() {
        applyStrings()
    }

    // MARK: - 布局

    private func buildLayout() {
        headlineLabel.font = .boldSystemFont(ofSize: 15)
        explanationLabel.font = .systemFont(ofSize: 12)
        explanationLabel.textColor = .secondaryLabelColor
        detailsLabel.font = .systemFont(ofSize: 11)
        detailsLabel.textColor = .tertiaryLabelColor
        stepsTitleLabel.font = .boldSystemFont(ofSize: 13)
        for label in stepLabels {
            label.font = .systemFont(ofSize: 12)
        }

        primaryButton.bezelStyle = .rounded
        primaryButton.target = self
        primaryButton.action = #selector(primaryActionClicked(_:))
        primaryButton.keyEquivalent = "\r"
        closeButton.bezelStyle = .rounded
        closeButton.target = self
        closeButton.action = #selector(closeWindow(_:))

        let buttonRow = NSStackView(views: [primaryButton, closeButton])
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.spacing = 10

        let stack = NSStackView(
            views: [headlineLabel, explanationLabel, detailsLabel, stepsTitleLabel] + stepLabels + [buttonRow]
        )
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
        for label in [headlineLabel, explanationLabel, detailsLabel, stepsTitleLabel] + stepLabels {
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
        let height = max(300, contentHeight + Self.horizontalInset * 2)
        window.setContentSize(NSSize(width: Self.contentWidth, height: height))
    }

    // MARK: - 文案

    private func applyStrings() {
        guard let failure else { return }
        let l10n = L10n.current
        let guide = l10n.failureGuide(failure)
        currentGuide = guide
        window?.title = guide.title
        headlineLabel.stringValue = guide.headline
        explanationLabel.stringValue = guide.explanation
        detailsLabel.stringValue = guide.details.joined(separator: "\n")
        detailsLabel.isHidden = guide.details.isEmpty
        stepsTitleLabel.stringValue = guide.stepsTitle
        for (index, label) in stepLabels.enumerated() {
            if index < guide.steps.count {
                label.stringValue = guide.steps[index]
                label.isHidden = false
            } else {
                label.stringValue = ""
                label.isHidden = true
            }
        }
        if guide.primaryAction != .none, let title = guide.primaryButtonTitle {
            primaryButton.title = title
            primaryButton.isHidden = false
        } else {
            primaryButton.isHidden = true
        }
        closeButton.title = l10n.closeButton
        resizeToFit()
    }

    // MARK: - 动作

    @objc private func primaryActionClicked(_ sender: Any?) {
        guard let action = currentGuide?.primaryAction, action != .none else { return }
        onPrimaryAction?(action)
    }

    @objc private func closeWindow(_ sender: Any?) {
        window?.close()
    }
}
