//
//  StatusIcon.swift
//  TimeMachineEjector Encrypted
//
//  菜单栏图标状态（不改变 BackupDiskStatus.symbolName 的既有行为）。
//

import Foundation

struct StatusIconState: Equatable {
    let symbolName: String
    /// 菜单栏图标旁文字；为空时仅显示图标。
    let title: String
    let accessibilityDescription: String

    static func make(
        diskStatus: BackupDiskStatus,
        hasFailure: Bool,
        isStale: Bool,
        appName: String,
        language: ResolvedLanguage = L10n.currentLanguage
    ) -> StatusIconState {
        let l10n = L10n(language: language)
        var accessibility = l10n.statusAccessibilityDescription(
            appName: appName,
            status: diskStatus.statusText(language: language)
        )
        if hasFailure {
            accessibility += l10n.accessibilityFailureSuffix
        } else if isStale {
            accessibility += l10n.accessibilityStaleSuffix
        }

        if diskStatus.isBackupInProgress {
            let title: String
            switch diskStatus {
            case .startingBackup:
                title = "…"
            case .backingUp(let progress):
                title = "\(progress)%"
            default:
                title = ""
            }
            return StatusIconState(
                symbolName: "externaldrive.fill.badge.timemachine",
                title: title,
                accessibilityDescription: accessibility
            )
        }

        let needsAttention = hasFailure || isStale || diskStatus == .ejectFailed
        return StatusIconState(
            symbolName: needsAttention ? "externaldrive.fill.badge.exclamationmark" : "externaldrive.fill",
            title: "",
            accessibilityDescription: accessibility
        )
    }
}
