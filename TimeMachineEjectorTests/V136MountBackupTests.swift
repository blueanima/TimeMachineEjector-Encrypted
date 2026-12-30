//
//  V136MountBackupTests.swift
//  TimeMachineEjectorTests
//
//  v1.3.6 快速模式：挂载边沿即查到点并强制备份的纯逻辑单测。
//  不实例化 AppDelegate、不调用 diskutil/tmutil、不触碰真实磁盘与钥匙串。
//

import Foundation
import XCTest
@testable import TimeMachineEjector

final class V136MountBackupTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let interval: TimeInterval = 86_400

    private struct StatusCase {
        let status: BackupDiskStatus
        let mounted: Bool
        let schedulable: Bool
    }

    private var allStatuses: [StatusCase] {
        [
            StatusCase(status: .noDestination, mounted: false, schedulable: false),
            StatusCase(status: .startingBackup, mounted: false, schedulable: false),
            StatusCase(status: .backingUp(progress: 42), mounted: false, schedulable: false),
            StatusCase(status: .connected, mounted: true, schedulable: true),
            StatusCase(status: .ejected, mounted: false, schedulable: true),
            StatusCase(status: .ejectFailed, mounted: true, schedulable: true),
            StatusCase(status: .notConnected, mounted: false, schedulable: false),
        ]
    }

    private func schedule(
        isAutomatic: Bool = true,
        interval: TimeInterval? = nil,
        lastBackupDate: Date? = nil
    ) -> TimeMachine.Schedule {
        TimeMachine.Schedule(
            isAutomatic: isAutomatic,
            interval: interval ?? self.interval,
            lastBackupDate: lastBackupDate
        )
    }

    // MARK: - 状态分类与守卫

    func testIsMountedIncludesConnectedAndEjectFailedOnly() {
        for item in allStatuses {
            XCTAssertEqual(
                ScheduledBackupPolicy.isMounted(item.status),
                item.mounted,
                "status: \(item.status)"
            )
        }
    }

    func testCanCheckScheduleMatchesCanStartBackup() {
        for item in allStatuses {
            XCTAssertEqual(
                ScheduledBackupPolicy.canCheckSchedule(item.status),
                item.schedulable,
                "status: \(item.status)"
            )
            XCTAssertEqual(
                ScheduledBackupPolicy.canCheckSchedule(item.status),
                item.status.canStartBackup,
                "status: \(item.status)"
            )
        }
    }

    func testNonSchedulableStatusesNeverTriggerMountCheck() {
        for item in allStatuses where !item.schedulable {
            XCTAssertFalse(
                ScheduledBackupPolicy.shouldCheckOnMount(
                    previousDiskStatus: .ejected,
                    currentDiskStatus: item.status,
                    isStartingBackupByApp: false,
                    isDue: true
                ),
                "status: \(item.status)"
            )
        }
    }

    func testMountedSchedulableStatusesEnterCheckOnExternalMountEdge() {
        for item in allStatuses where item.schedulable && item.mounted {
            XCTAssertTrue(
                ScheduledBackupPolicy.shouldCheckOnMount(
                    previousDiskStatus: .ejected,
                    currentDiskStatus: item.status,
                    isStartingBackupByApp: false,
                    isDue: true
                ),
                "status: \(item.status)"
            )
        }
        // .ejected 允许定时检查，但不是「已挂载」，因此不产生挂载边沿
        XCTAssertFalse(
            ScheduledBackupPolicy.shouldCheckOnMount(
                previousDiskStatus: .notConnected,
                currentDiskStatus: .ejected,
                isStartingBackupByApp: false,
                isDue: true
            )
        )
    }

    // MARK: - 挂载边沿

    func testExternalMountEdgeFromEveryUnmountedStatusToEveryMountedStatus() {
        let unmounted = allStatuses.filter { !$0.mounted }
        let mounted = allStatuses.filter { $0.mounted }
        for from in unmounted {
            for to in mounted {
                XCTAssertTrue(
                    ScheduledBackupPolicy.isExternalMountEdge(
                        previousDiskStatus: from.status,
                        currentDiskStatus: to.status,
                        isStartingBackupByApp: false
                    ),
                    "\(from.status) -> \(to.status)"
                )
                XCTAssertTrue(
                    ScheduledBackupPolicy.shouldCheckOnMount(
                        previousDiskStatus: from.status,
                        currentDiskStatus: to.status,
                        isStartingBackupByApp: false,
                        isDue: true
                    ),
                    "\(from.status) -> \(to.status)"
                )
            }
        }
    }

    func testRepeatedRefreshWhileMountedDoesNotRetrigger() {
        XCTAssertFalse(
            ScheduledBackupPolicy.shouldCheckOnMount(
                previousDiskStatus: .connected,
                currentDiskStatus: .connected,
                isStartingBackupByApp: false,
                isDue: true
            )
        )
        XCTAssertFalse(
            ScheduledBackupPolicy.shouldCheckOnMount(
                previousDiskStatus: .ejectFailed,
                currentDiskStatus: .connected,
                isStartingBackupByApp: false,
                isDue: true
            )
        )
    }

    func testUnmountTransitionDoesNotTrigger() {
        XCTAssertFalse(
            ScheduledBackupPolicy.shouldCheckOnMount(
                previousDiskStatus: .connected,
                currentDiskStatus: .ejected,
                isStartingBackupByApp: false,
                isDue: true
            )
        )
        XCTAssertFalse(
            ScheduledBackupPolicy.shouldCheckOnMount(
                previousDiskStatus: .connected,
                currentDiskStatus: .notConnected,
                isStartingBackupByApp: false,
                isDue: true
            )
        )
    }

    func testFirstRefreshHasNoBaselineAndDoesNotTriggerMountEdge() {
        XCTAssertFalse(
            ScheduledBackupPolicy.shouldCheckOnMount(
                previousDiskStatus: nil,
                currentDiskStatus: .connected,
                isStartingBackupByApp: false,
                isDue: true
            )
        )
    }

    func testNotDueSuppressesMountEdgeEvenOnRealTransition() {
        let cases: [TimeMachine.Schedule] = [
            // 未到点
            schedule(interval: 86_400, lastBackupDate: now.addingTimeInterval(-3_600)),
            // 自动备份关闭
            schedule(isAutomatic: false, interval: 86_400, lastBackupDate: now.addingTimeInterval(-200_000)),
            // 无上次备份时间（可能未读到配置，不擅自启动）
            schedule(interval: 86_400, lastBackupDate: nil),
        ]
        for item in cases {
            XCTAssertFalse(
                ScheduledBackupPolicy.shouldCheckOnMount(
                    previousDiskStatus: .ejected,
                    currentDiskStatus: .connected,
                    isStartingBackupByApp: false,
                    isDue: ScheduledBackupPolicy.isDue(schedule: item, at: now, lastAttempt: nil)
                )
            )
        }
    }

    // MARK: - 自挂载防重入

    func testSelfMountDuringAppBackupFlowDoesNotProduceEdge() {
        XCTAssertFalse(
            ScheduledBackupPolicy.isExternalMountEdge(
                previousDiskStatus: .ejected,
                currentDiskStatus: .connected,
                isStartingBackupByApp: true
            )
        )
        XCTAssertFalse(
            ScheduledBackupPolicy.shouldCheckOnMount(
                previousDiskStatus: .ejected,
                currentDiskStatus: .connected,
                isStartingBackupByApp: true,
                isDue: true
            )
        )
        XCTAssertFalse(
            ScheduledBackupPolicy.shouldCheckOnMount(
                previousDiskStatus: .startingBackup,
                currentDiskStatus: .ejectFailed,
                isStartingBackupByApp: true,
                isDue: true
            )
        )
    }

    // MARK: - 强制启动模式

    func testScheduledAndMountTriggersAllUseForcedStartMode() {
        for trigger in ScheduledBackupPolicy.Trigger.allCases {
            let mode = ScheduledBackupPolicy.startMode(for: trigger)
            XCTAssertEqual(mode, .forced, "trigger: \(trigger.logName)")
            XCTAssertFalse(ScheduledBackupPolicy.usesAutomaticFlag(mode), "trigger: \(trigger.logName)")
        }
    }

    func testForcedModeDiffersFromAutomaticMode() {
        XCTAssertNotEqual(ScheduledBackupPolicy.startMode(for: .mount), .automatic)
        XCTAssertTrue(ScheduledBackupPolicy.usesAutomaticFlag(.automatic))
        XCTAssertFalse(ScheduledBackupPolicy.usesAutomaticFlag(.forced))
    }

    func testTriggerLogNamesAreStable() {
        XCTAssertEqual(ScheduledBackupPolicy.Trigger.launch.logName, "launch")
        XCTAssertEqual(ScheduledBackupPolicy.Trigger.timer.logName, "timer")
        XCTAssertEqual(ScheduledBackupPolicy.Trigger.wake.logName, "wake")
        XCTAssertEqual(ScheduledBackupPolicy.Trigger.mount.logName, "mount")
    }

    // MARK: - 限流与每日一次节奏

    func testDueRequiresAutomaticAndLastBackupDate() {
        XCTAssertTrue(
            ScheduledBackupPolicy.isDue(
                schedule: schedule(lastBackupDate: now.addingTimeInterval(-interval)),
                at: now,
                lastAttempt: nil
            )
        )
        XCTAssertFalse(
            ScheduledBackupPolicy.isDue(
                schedule: schedule(isAutomatic: false, lastBackupDate: now.addingTimeInterval(-interval)),
                at: now,
                lastAttempt: nil
            )
        )
        XCTAssertFalse(
            ScheduledBackupPolicy.isDue(
                schedule: schedule(lastBackupDate: nil),
                at: now,
                lastAttempt: nil
            )
        )
    }

    func testAttemptDateThrottlesRepeatedChecksWithinSameInterval() {
        let sched = schedule(lastBackupDate: now.addingTimeInterval(-3 * interval))
        let lastAttempt = now.addingTimeInterval(-60)
        XCTAssertFalse(ScheduledBackupPolicy.isDue(schedule: sched, at: now, lastAttempt: lastAttempt))
        XCTAssertTrue(
            ScheduledBackupPolicy.isDue(
                schedule: sched,
                at: lastAttempt.addingTimeInterval(interval),
                lastAttempt: lastAttempt
            )
        )
    }

    func testMaxOfLastBackupAndLastAttemptIsUsed() {
        let sched = schedule(lastBackupDate: now.addingTimeInterval(-interval - 100))
        // 上次尝试比上次备份更近：以尝试时刻为基准，必须再等满一个间隔。
        let lastAttempt = now.addingTimeInterval(-3_600)
        XCTAssertFalse(ScheduledBackupPolicy.isDue(schedule: sched, at: now, lastAttempt: lastAttempt))
        XCTAssertTrue(
            ScheduledBackupPolicy.isDue(
                schedule: sched,
                at: lastAttempt.addingTimeInterval(interval),
                lastAttempt: lastAttempt
            )
        )
        // 上次备份更近：以备份时刻为基准。
        let recentBackup = schedule(lastBackupDate: now.addingTimeInterval(-3_600))
        XCTAssertFalse(
            ScheduledBackupPolicy.isDue(
                schedule: recentBackup,
                at: now,
                lastAttempt: now.addingTimeInterval(-2 * interval)
            )
        )
    }

    func testMultipleMountEdgesInOneIntervalTriggerOnlyOnce() {
        let sched = schedule(lastBackupDate: now.addingTimeInterval(-2 * interval))
        var lastAttempt: Date?
        var triggered = 0

        // 模拟一天内多次插拔与 refresh：每次挂载边沿先检查 toDetermine 再记录尝试时刻。
        for minute in 0..<10 {
            let at = now.addingTimeInterval(Double(minute) * 60)
            let isDue = ScheduledBackupPolicy.isDue(schedule: sched, at: at, lastAttempt: lastAttempt)
            let shouldStart = ScheduledBackupPolicy.shouldCheckOnMount(
                previousDiskStatus: .ejected,
                currentDiskStatus: .connected,
                isStartingBackupByApp: false,
                isDue: isDue
            )
            if shouldStart {
                triggered += 1
                lastAttempt = at
            }
        }
        XCTAssertEqual(triggered, 1)
    }

    func testKeepMountedAfterBackupDoesNotLoop() {
        // 备份完成后 lastBackupDate 更新为当前时刻；即使盘保持挂载且反复 refresh 产生不了边沿，
        // 也不应该再次触发。
        let sched = schedule(lastBackupDate: now)
        let isDue = ScheduledBackupPolicy.isDue(schedule: sched, at: now, lastAttempt: nil)
        XCTAssertFalse(isDue)
        XCTAssertFalse(
            ScheduledBackupPolicy.shouldCheckOnMount(
                previousDiskStatus: .ejected,
                currentDiskStatus: .connected,
                isStartingBackupByApp: false,
                isDue: isDue
            )
        )
    }

    // MARK: - 完整真值表

    func testExhaustiveMountEdgeTruthTable() {
        let statuses = allStatuses.map(\.status)
        for previous in statuses {
            for current in statuses {
                for isStartingBackupByApp in [false, true] {
                    for isDue in [false, true] {
                        let actual = ScheduledBackupPolicy.shouldCheckOnMount(
                            previousDiskStatus: previous,
                            currentDiskStatus: current,
                            isStartingBackupByApp: isStartingBackupByApp,
                            isDue: isDue
                        )
                        let expected = isDue
                            && !isStartingBackupByApp
                            && ScheduledBackupPolicy.canCheckSchedule(current)
                            && !ScheduledBackupPolicy.isMounted(previous)
                            && ScheduledBackupPolicy.isMounted(current)
                        XCTAssertEqual(
                            actual,
                            expected,
                            "\(previous) -> \(current), byApp=\(isStartingBackupByApp), due=\(isDue)"
                        )
                    }
                }
            }
        }
    }

    // MARK: - 接线契约回归锁

    func testMakeStatePreservesCapturedRunningEdgeForFallbackEject() {
        // refresh() 在覆盖 wasBackupRunning 前捕获旧值并传入 makeState，
        // 边沿兜底路径据此真正执行卸载（不依赖已被覆盖的 self.wasBackupRunning）。
        let state = BackupCompletionPolicy.makeState(
            wasBackupRunningBeforeUpdate: true,
            isRunning: false,
            wasHandled: false,
            isDisabled: false,
            keepMountedAfterBackup: false,
            hasDestination: true,
            hasMountedVolume: true
        )
        XCTAssertTrue(state.wasBackupRunning)
        XCTAssertFalse(state.isRunning)
        XCTAssertEqual(
            BackupCompletionPolicy.decide(source: .runningEdge, state: state, path: "/Volumes/DATA"),
            .eject(path: "/Volumes/DATA")
        )
    }

    func testMakeStateWithOverwrittenValueDropsEdge() {
        // 反例：若误把覆盖后的当前值（false）传入，边沿丢失——接线修复正是为避免这种误传。
        let state = BackupCompletionPolicy.makeState(
            wasBackupRunningBeforeUpdate: false,
            isRunning: false,
            wasHandled: false,
            isDisabled: false,
            keepMountedAfterBackup: false,
            hasDestination: true,
            hasMountedVolume: true
        )
        XCTAssertEqual(
            BackupCompletionPolicy.decide(source: .runningEdge, state: state, path: "/Volumes/DATA"),
            .none
        )
        // 通知路径不依赖边沿，仍按既有语义触发卸载
        XCTAssertEqual(
            BackupCompletionPolicy.decide(source: .notification, state: state, path: "/Volumes/DATA"),
            .eject(path: "/Volumes/DATA")
        )
    }

    func testManualUnlockMountIsNotTreatedAsExternalEdge() {
        // 手动解锁 / 进入 Time Machine / 口令补录期间 appBackupFlowDepth > 0，
        // 即使到点也不得把自挂载识别为外部挂载边沿。
        XCTAssertFalse(
            ScheduledBackupPolicy.shouldCheckOnMount(
                previousDiskStatus: .ejected,
                currentDiskStatus: .connected,
                isStartingBackupByApp: true,
                isDue: true
            )
        )
        // 外部盘物理插入（depth == 0）仍按原契约立即检查
        XCTAssertTrue(
            ScheduledBackupPolicy.shouldCheckOnMount(
                previousDiskStatus: .ejected,
                currentDiskStatus: .connected,
                isStartingBackupByApp: false,
                isDue: true
            )
        )
    }
}
