//
//  SelfCheckWindowController.swift
//  TimeMachineEjector Encrypted
//
//  自检结果窗口（纯代码 NSWindow）：状态图标 + 标题/详情、总览、重新检查与关闭。
//

import AppKit

@MainActor
final class SelfCheckWindowController: NSWindowController {
    var onRerun: (() -> Void)?
    var onEnterPassphrase: (() -> Void)?

    private var report: SelfCheckReport?
    private var isRunning = false

    private let explanationLabel = NSTextField(wrappingLabelWithString: "")
    private let placeholderLabel = NSTextField(labelWithString: "")
    private let itemsStack = NSStackView()
    private let summaryLabel = NSTextField(wrappingLabelWithString: "")
    private let rerunButton = NSButton(title: "", target: nil, action: nil)
    private let enterPassphraseButton = NSButton(title: "", target: nil, action: nil)
    private let closeButton = NSButton(title: "", target: nil, action: nil)

    private static let contentWidth: CGFloat = 560
    private static let horizontalInset: CGFloat = 20
    private static let textWidth: CGFloat = contentWidth - horizontalInset * 2

    private var contentStack: NSStackView?

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.contentWidth, height: 320),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        super.init(window: window)
        buildLayout()
        applyStaticStrings()
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("SelfCheckWindowController 仅支持代码创建")
    }

    /// 窗口打开时先显示「正在检查…」。
    func presentChecking() {
        report = nil
        isRunning = true
        applyStaticStrings()
        placeholderLabel.stringValue = L10n.current.selfCheckInProgress
        placeholderLabel.isHidden = false
        clearItemRows()
        summaryLabel.isHidden = true
        enterPassphraseButton.isHidden = true
        rerunButton.isEnabled = false
        resizeToFit()
    }

    func setRunning(_ running: Bool) {
        isRunning = running
        rerunButton.isEnabled = !running
        if running, report == nil {
            placeholderLabel.stringValue = L10n.current.selfCheckInProgress
            placeholderLabel.isHidden = false
        }
    }

    /// 展示新的自检报告。
    func show(report: SelfCheckReport) {
        self.report = report
        isRunning = false
        renderReport()
    }

    /// 语言切换时仅重新渲染已有报告（不重跑探针）。
    func updateLocalization() {
        applyStaticStrings()
        if report != nil {
            renderReport()
        } else {
            placeholderLabel.stringValue = L10n.current.selfCheckInProgress
        }
    }

    // MARK: - 布局

    private func buildLayout() {
        explanationLabel.font = .systemFont(ofSize: 12)
        explanationLabel.textColor = .secondaryLabelColor
        placeholderLabel.font = .systemFont(ofSize: 13)
        placeholderLabel.textColor = .secondaryLabelColor
        summaryLabel.font = .boldSystemFont(ofSize: 12)
        itemsStack.orientation = .vertical
        itemsStack.alignment = .leading
        itemsStack.spacing = 8

        rerunButton.bezelStyle = .rounded
        rerunButton.target = self
        rerunButton.action = #selector(rerunClicked(_:))
        enterPassphraseButton.bezelStyle = .rounded
        enterPassphraseButton.target = self
        enterPassphraseButton.action = #selector(enterPassphraseClicked(_:))
        closeButton.bezelStyle = .rounded
        closeButton.target = self
        closeButton.action = #selector(closeWindow(_:))
        closeButton.keyEquivalent = "\u{1b}"

        let buttonRow = NSStackView(views: [rerunButton, enterPassphraseButton, closeButton])
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.spacing = 10

        let stack = NSStackView(views: [explanationLabel, placeholderLabel, itemsStack, summaryLabel, buttonRow])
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

        for label in [explanationLabel, summaryLabel] {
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

    // MARK: - 文案与渲染

    private func applyStaticStrings() {
        let l10n = L10n.current
        window?.title = l10n.selfCheckWindowTitle
        explanationLabel.stringValue = l10n.selfCheckExplanation
        rerunButton.title = l10n.selfCheckRerunButton
        rerunButton.isEnabled = !isRunning
        enterPassphraseButton.title = l10n.enterPassphraseMenu
        closeButton.title = l10n.closeButton
    }

    private func clearItemRows() {
        for view in itemsStack.arrangedSubviews {
            itemsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
    }

    private func renderReport() {
        guard let report else { return }
        let l10n = L10n.current
        applyStaticStrings()
        clearItemRows()
        for item in report.items {
            itemsStack.addArrangedSubview(makeRow(for: item, l10n: l10n))
        }
        summaryLabel.stringValue = l10n.selfCheckSummary(
            passed: report.passedCount,
            failed: report.failedCount,
            warning: report.warningCount,
            skipped: report.skippedCount
        )
        summaryLabel.isHidden = false
        placeholderLabel.isHidden = true
        enterPassphraseButton.isHidden = !report.hasKeychainFailure
        rerunButton.isEnabled = true
        resizeToFit()
    }

    private func makeRow(for item: SelfCheckItem, l10n: L10n) -> NSView {
        let iconLabel = NSTextField(labelWithString: iconText(item.severity))
        iconLabel.font = .boldSystemFont(ofSize: 13)
        iconLabel.textColor = iconColor(item.severity)
        iconLabel.alignment = .center
        iconLabel.translatesAutoresizingMaskIntoConstraints = false
        iconLabel.widthAnchor.constraint(equalToConstant: 18).isActive = true

        let titleLabel = NSTextField(labelWithString: l10n.selfCheckItemTitle(item.id))
        titleLabel.font = .boldSystemFont(ofSize: 12)

        let detailLabel = NSTextField(wrappingLabelWithString: item.detail)
        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.maximumNumberOfLines = 0
        detailLabel.lineBreakMode = .byWordWrapping
        let detailWidth = Self.textWidth - 26
        detailLabel.preferredMaxLayoutWidth = detailWidth
        detailLabel.widthAnchor.constraint(equalToConstant: detailWidth).isActive = true

        let textStack = NSStackView(views: [titleLabel, detailLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2

        let row = NSStackView(views: [iconLabel, textStack])
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 8
        return row
    }

    private func iconText(_ severity: SelfCheckItem.Severity) -> String {
        switch severity {
        case .passed: "✓"
        case .failed: "✕"
        case .warning: "!"
        case .skipped: "–"
        }
    }

    private func iconColor(_ severity: SelfCheckItem.Severity) -> NSColor {
        switch severity {
        case .passed: .systemGreen
        case .failed: .systemRed
        case .warning: .systemOrange
        case .skipped: .secondaryLabelColor
        }
    }

    // MARK: - 动作

    @objc private func rerunClicked(_ sender: Any?) {
        onRerun?()
    }

    @objc private func enterPassphraseClicked(_ sender: Any?) {
        onEnterPassphrase?()
    }

    @objc private func closeWindow(_ sender: Any?) {
        window?.close()
    }
}
