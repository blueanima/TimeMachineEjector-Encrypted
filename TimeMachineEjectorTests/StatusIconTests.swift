//
//  StatusIconTests.swift
//  TimeMachineEjectorTests
//
//  菜单栏图标呈现（StatusIconState.make）的单元测试：
//  正常态与备份中与新应用图标统一为时间机器符号，异常时显示感叹号徽章。
//  不依赖 AppKit 绘制、真实磁盘或钥匙串。
//

import Foundation
import XCTest
@testable import TimeMachineEjector

final class StatusIconTests: XCTestCase {
    private let appName = "TimeMachineEjector Encrypted"

    private func makeState(
        _ diskStatus: BackupDiskStatus,
        hasFailure: Bool = false,
        isStale: Bool = false,
        language: ResolvedLanguage = .zhHans
    ) -> StatusIconState {
        StatusIconState.make(
            diskStatus: diskStatus,
            hasFailure: hasFailure,
            isStale: isStale,
            appName: appName,
            language: language
        )
    }

    func testNormalStatesUseTimeMachineSymbolWithEmptyTitle() {
        let cases: [(BackupDiskStatus, String)] = [
            (.noDestination, "无备份磁盘"),
            (.connected, "已挂载"),
            (.ejected, "已卸载（可安全拔出）"),
            (.notConnected, "未连接")
        ]
        for (diskStatus, statusText) in cases {
            let state = makeState(diskStatus)
            XCTAssertEqual(
                state.symbolName,
                StatusIconState.normalSymbolName,
                "\(diskStatus.diagnosticName) 应使用时间机器符号"
            )
            XCTAssertEqual(state.symbolName, "externaldrive.fill.badge.timemachine")
            XCTAssertEqual(state.title, "", "\(diskStatus.diagnosticName) 不应显示进度文字")
            XCTAssertTrue(state.accessibilityDescription.contains(appName))
            XCTAssertTrue(state.accessibilityDescription.contains(statusText))
        }
    }

    func testStartingBackupUsesTimeMachineSymbolWithEllipsisTitle() {
        let state = makeState(.startingBackup)
        XCTAssertEqual(state.symbolName, "externaldrive.fill.badge.timemachine")
        XCTAssertEqual(state.title, "…")
        XCTAssertTrue(state.accessibilityDescription.contains("正在启动备份…"))
    }

    func testBackingUpUsesTimeMachineSymbolWithProgressTitle() {
        for progress in [0, 42, 100] {
            let state = makeState(.backingUp(progress: progress))
            XCTAssertEqual(state.symbolName, "externaldrive.fill.badge.timemachine")
            XCTAssertEqual(state.title, "\(progress)%")
            XCTAssertTrue(state.accessibilityDescription.contains("正在备份… \(progress)%"))
        }
    }

    func testHasFailureShowsAttentionSymbolAndFailureSuffix() {
        let state = makeState(.connected, hasFailure: true)
        XCTAssertEqual(state.symbolName, StatusIconState.attentionSymbolName)
        XCTAssertEqual(state.symbolName, "externaldrive.fill.badge.exclamationmark")
        XCTAssertEqual(state.title, "")
        XCTAssertTrue(state.accessibilityDescription.contains(appName))
        XCTAssertTrue(state.accessibilityDescription.contains("已挂载"))
        XCTAssertTrue(state.accessibilityDescription.contains("上次操作失败"))

        let english = makeState(.connected, hasFailure: true, language: .english)
        XCTAssertEqual(english.symbolName, "externaldrive.fill.badge.exclamationmark")
        XCTAssertTrue(english.accessibilityDescription.contains("Mounted"))
        XCTAssertTrue(english.accessibilityDescription.contains("last operation failed"))
    }

    func testIsStaleShowsAttentionSymbolAndStaleSuffix() {
        let state = makeState(.ejected, isStale: true)
        XCTAssertEqual(state.symbolName, "externaldrive.fill.badge.exclamationmark")
        XCTAssertEqual(state.title, "")
        XCTAssertTrue(state.accessibilityDescription.contains("已卸载（可安全拔出）"))
        XCTAssertTrue(state.accessibilityDescription.contains("备份已超期"))

        let english = makeState(.ejected, isStale: true, language: .english)
        XCTAssertEqual(english.symbolName, "externaldrive.fill.badge.exclamationmark")
        XCTAssertTrue(english.accessibilityDescription.contains("Ejected (Safe to Remove)"))
        XCTAssertTrue(english.accessibilityDescription.contains("backup overdue"))
    }

    func testEjectFailedShowsAttentionSymbol() {
        let state = makeState(.ejectFailed)
        XCTAssertEqual(state.symbolName, "externaldrive.fill.badge.exclamationmark")
        XCTAssertEqual(state.title, "")
        XCTAssertTrue(state.accessibilityDescription.contains("卸载失败"))

        let english = makeState(.ejectFailed, language: .english)
        XCTAssertEqual(english.symbolName, "externaldrive.fill.badge.exclamationmark")
        XCTAssertTrue(english.accessibilityDescription.contains("Eject Failed"))
    }

    func testAttentionSymbolAppliesToEveryNonBackupState() {
        for diskStatus in [BackupDiskStatus.noDestination, .connected, .ejected, .ejectFailed, .notConnected] {
            let state = makeState(diskStatus, hasFailure: true)
            XCTAssertEqual(
                state.symbolName,
                "externaldrive.fill.badge.exclamationmark",
                "\(diskStatus.diagnosticName) 在失败态应显示警示徽章"
            )
        }
    }

    func testBackupInProgressKeepsProgressTitleAndAccessibilityWithFailureFlags() {
        let starting = makeState(.startingBackup, hasFailure: true, isStale: true)
        XCTAssertEqual(starting.symbolName, "externaldrive.fill.badge.timemachine")
        XCTAssertEqual(starting.title, "…")
        XCTAssertTrue(starting.accessibilityDescription.contains("上次操作失败"))

        let backingUp = makeState(.backingUp(progress: 42), isStale: true)
        XCTAssertEqual(backingUp.symbolName, "externaldrive.fill.badge.timemachine")
        XCTAssertEqual(backingUp.title, "42%")
        XCTAssertTrue(backingUp.accessibilityDescription.contains("备份已超期"))
    }

    func testFailureSuffixTakesPrecedenceOverStaleSuffix() {
        let state = makeState(.connected, hasFailure: true, isStale: true)
        XCTAssertEqual(state.symbolName, "externaldrive.fill.badge.exclamationmark")
        XCTAssertTrue(state.accessibilityDescription.contains("上次操作失败"))
        XCTAssertFalse(state.accessibilityDescription.contains("备份已超期"))
    }
}
