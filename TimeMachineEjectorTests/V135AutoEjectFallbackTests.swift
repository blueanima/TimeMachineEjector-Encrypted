//
//  V135AutoEjectFallbackTests.swift
//  TimeMachineEjectorTests
//
//  v1.3.5 根因修复：backupd 未发出 NewSystemBackupAvailable 通知时的
//  「备份运行→结束」边沿兜底自动卸载纯逻辑单测。
//  不实例化 AppDelegate、不调用 diskutil/tmutil、不触碰真实磁盘与钥匙串。
//

import Foundation
import XCTest
@testable import TimeMachineEjector

final class V135AutoEjectFallbackTests: XCTestCase {
    private let mountPath = "/Volumes/DATA"
    private let machineStorePath = "/Volumes/DATA/Backups.backupdb/Mac"

    private func state(
        wasBackupRunning: Bool = true,
        isRunning: Bool = false,
        wasHandled: Bool = false,
        isDisabled: Bool = false,
        keepMountedAfterBackup: Bool = false,
        hasDestination: Bool = true,
        hasMountedVolume: Bool = true
    ) -> BackupCompletionPolicy.State {
        BackupCompletionPolicy.State(
            wasBackupRunning: wasBackupRunning,
            isRunning: isRunning,
            wasHandled: wasHandled,
            isDisabled: isDisabled,
            keepMountedAfterBackup: keepMountedAfterBackup,
            hasDestination: hasDestination,
            hasMountedVolume: hasMountedVolume
        )
    }

    // MARK: - 边沿语义

    func testRunningEdgeIsOnlyTrueToFalseTransition() {
        XCTAssertTrue(BackupCompletionPolicy.isRunningEdge(wasBackupRunning: true, isRunning: false))
        XCTAssertFalse(BackupCompletionPolicy.isRunningEdge(wasBackupRunning: false, isRunning: false))
        XCTAssertFalse(BackupCompletionPolicy.isRunningEdge(wasBackupRunning: true, isRunning: true))
        XCTAssertFalse(BackupCompletionPolicy.isRunningEdge(wasBackupRunning: false, isRunning: true))
    }

    func testFallbackTriggersOnTrueToFalseEdge() {
        let action = BackupCompletionPolicy.decide(
            source: .runningEdge,
            state: state(wasBackupRunning: true, isRunning: false),
            path: mountPath
        )
        XCTAssertEqual(action, .eject(path: mountPath))
    }

    func testFallbackDoesNotTriggerOnFalseToFalseStaticMount() {
        // 用户手动解锁挂载查看备份文件，或打开菜单时，Running 始终为 0：绝不卸载。
        let action = BackupCompletionPolicy.decide(
            source: .runningEdge,
            state: state(wasBackupRunning: false, isRunning: false),
            path: mountPath
        )
        XCTAssertEqual(action, .none)
    }

    func testFallbackDoesNotTriggerWhileBackupStillRunning() {
        let action = BackupCompletionPolicy.decide(
            source: .runningEdge,
            state: state(wasBackupRunning: true, isRunning: true),
            path: mountPath
        )
        XCTAssertEqual(action, .none)
    }

    func testFallbackDoesNotTriggerOnFalseToTrueStartEdge() {
        let action = BackupCompletionPolicy.decide(
            source: .runningEdge,
            state: state(wasBackupRunning: false, isRunning: true),
            path: mountPath
        )
        XCTAssertEqual(action, .none)
    }

    // MARK: - 幂等去重

    func testNotificationHandledSuppressesFallbackEdge() {
        // 通知晚于 Running 落 0 时，通知已卸载完成，随后边沿不得重复卸载/通知。
        let action = BackupCompletionPolicy.decide(
            source: .runningEdge,
            state: state(wasBackupRunning: true, isRunning: false, wasHandled: true),
            path: mountPath
        )
        XCTAssertEqual(action, .none)
    }

    func testFallbackHandledSuppressesLateNotification() {
        // 边沿先卸载完成，迟到的通知只输出 BackupMonitor 自身日志，不再重复处理。
        let action = BackupCompletionPolicy.decide(
            source: .notification,
            state: state(wasBackupRunning: true, isRunning: false, wasHandled: true),
            path: machineStorePath
        )
        XCTAssertEqual(action, .none)
    }

    func testFallbackTriggersExactlyOnceAcrossRepeatedPolling() {
        var handled = false
        var actions: [BackupCompletionPolicy.Action] = []
        for _ in 0..<5 {
            let action = BackupCompletionPolicy.decide(
                source: .runningEdge,
                state: state(wasBackupRunning: true, isRunning: false, wasHandled: handled),
                path: mountPath
            )
            actions.append(action)
            if action != .none {
                handled = true
            }
        }
        XCTAssertEqual(actions, [.eject(path: mountPath), .none, .none, .none, .none])
    }

    func testNewBackupSessionResetsHandledFlag() {
        // 会话 1：通知处理完成
        let first = BackupCompletionPolicy.decide(
            source: .notification,
            state: state(),
            path: machineStorePath
        )
        XCTAssertEqual(first, .eject(path: machineStorePath))
        // 新会话开始（false → true）时清空 handled；会话 2 的边沿仍可触发。
        var handled = true
        let startState = state(wasBackupRunning: false, isRunning: true, wasHandled: handled)
        XCTAssertTrue(startState.isRunning && !startState.wasBackupRunning)
        handled = false
        let second = BackupCompletionPolicy.decide(
            source: .runningEdge,
            state: state(wasBackupRunning: true, isRunning: false, wasHandled: handled),
            path: mountPath
        )
        XCTAssertEqual(second, .eject(path: mountPath))
    }

    // MARK: - 开关与前置条件

    func testFallbackRespectsDisabled() {
        XCTAssertEqual(
            BackupCompletionPolicy.decide(
                source: .runningEdge,
                state: state(isDisabled: true),
                path: mountPath
            ),
            .none
        )
        XCTAssertEqual(
            BackupCompletionPolicy.decide(
                source: .notification,
                state: state(isDisabled: true),
                path: machineStorePath
            ),
            .none
        )
    }

    func testFallbackRespectsKeepMountedAfterBackup() {
        XCTAssertEqual(
            BackupCompletionPolicy.decide(
                source: .runningEdge,
                state: state(keepMountedAfterBackup: true),
                path: mountPath
            ),
            .none
        )
        // 通知路径在保持挂载开关下仍给出同一套完成语义（不卸载 + 完成通知）。
        XCTAssertEqual(
            BackupCompletionPolicy.decide(
                source: .notification,
                state: state(keepMountedAfterBackup: true),
                path: machineStorePath
            ),
            .keepMounted(path: machineStorePath)
        )
    }

    func testFallbackRequiresDestination() {
        XCTAssertEqual(
            BackupCompletionPolicy.decide(
                source: .runningEdge,
                state: state(hasDestination: false),
                path: mountPath
            ),
            .none
        )
    }

    func testFallbackRequiresMountedVolume() {
        XCTAssertEqual(
            BackupCompletionPolicy.decide(
                source: .runningEdge,
                state: state(hasMountedVolume: false),
                path: mountPath
            ),
            .none
        )
    }

    // MARK: - 两条路径的共用完成语义

    func testBothPathsShareSameActionTypeAndEjectSemantics() {
        let notification = BackupCompletionPolicy.decide(
            source: .notification,
            state: state(),
            path: machineStorePath
        )
        let fallback = BackupCompletionPolicy.decide(
            source: .runningEdge,
            state: state(),
            path: mountPath
        )
        guard case .eject(let notificationPath) = notification,
              case .eject(let fallbackPath) = fallback else {
            return XCTFail("Both paths should produce .eject")
        }
        XCTAssertEqual(notificationPath, machineStorePath)
        XCTAssertEqual(fallbackPath, mountPath)
    }

    func testFallbackPathPreservesMachineStorePathWhenAvailable() {
        let action = BackupCompletionPolicy.decide(
            source: .runningEdge,
            state: state(),
            path: machineStorePath
        )
        XCTAssertEqual(action, .eject(path: machineStorePath))
    }

    func testNotificationPathTriggersWithoutObservedEdge() {
        // 通知路径是第一时间卸载通道，不依赖 AppDelegate 已经观测到 Running 边沿。
        let action = BackupCompletionPolicy.decide(
            source: .notification,
            state: state(wasBackupRunning: false, isRunning: false),
            path: machineStorePath
        )
        XCTAssertEqual(action, .eject(path: machineStorePath))
    }

    func testExhaustiveEdgeTruthTable() {
        // 针对运行边沿相关的 5 个布尔条件做完整真值表（共 32 种），
        // 仅「边沿 ∧ 未处理 ∧ 未禁用 ∧ 非保持挂载 ∧ 有目的地 ∧ 已挂载」允许触发。
        for wasBackupRunning in [false, true] {
            for isRunning in [false, true] {
                for wasHandled in [false, true] {
                    for isDisabled in [false, true] {
                        for keepMountedAfterBackup in [false, true] {
                            let base = state(
                                wasBackupRunning: wasBackupRunning,
                                isRunning: isRunning,
                                wasHandled: wasHandled,
                                isDisabled: isDisabled,
                                keepMountedAfterBackup: keepMountedAfterBackup
                            )
                            for hasDestination in [false, true] {
                                for hasMountedVolume in [false, true] {
                                    var current = base
                                    current.hasDestination = hasDestination
                                    current.hasMountedVolume = hasMountedVolume
                                    let action = BackupCompletionPolicy.decide(
                                        source: .runningEdge,
                                        state: current,
                                        path: mountPath
                                    )
                                    let expected = wasBackupRunning && !isRunning
                                        && !wasHandled && !isDisabled && !keepMountedAfterBackup
                                        && hasDestination && hasMountedVolume
                                    XCTAssertEqual(
                                        action == .eject(path: mountPath),
                                        expected,
                                        "state: \(current)"
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
