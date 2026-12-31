//
//  V136MountBackupTests.swift
//  TimeMachineEjectorTests
//
//  v1.3.6 快速模式：挂载边沿即查到点并强制备份的纯逻辑单测。
//  v1.4.0：更新为「每次外部挂载都备份」规则（10 分钟防抖 + 挂载会话 + 自动备份开关），
//  保留 24h 定时兜底与完成处理接线契约测试。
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

    /// 新开启、未处理的挂载会话。
    private func pendingSession() -> MountBackupSessionTracker {
        var session = MountBackupSessionTracker()
        session.openSession()
        return session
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
                    session: pendingSession()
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
                    session: pendingSession()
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
                session: pendingSession()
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
                        session: pendingSession()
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
                session: pendingSession()
            )
        )
        XCTAssertFalse(
            ScheduledBackupPolicy.shouldCheckOnMount(
                previousDiskStatus: .ejectFailed,
                currentDiskStatus: .connected,
                isStartingBackupByApp: false,
                session: pendingSession()
            )
        )
    }

    func testUnmountTransitionDoesNotTrigger() {
        XCTAssertFalse(
            ScheduledBackupPolicy.shouldCheckOnMount(
                previousDiskStatus: .connected,
                currentDiskStatus: .ejected,
                isStartingBackupByApp: false,
                session: pendingSession()
            )
        )
        XCTAssertFalse(
            ScheduledBackupPolicy.shouldCheckOnMount(
                previousDiskStatus: .connected,
                currentDiskStatus: .notConnected,
                isStartingBackupByApp: false,
                session: pendingSession()
            )
        )
    }

    func testFirstRefreshHasNoBaselineAndDoesNotTriggerMountEdge() {
        XCTAssertFalse(
            ScheduledBackupPolicy.shouldCheckOnMount(
                previousDiskStatus: nil,
                currentDiskStatus: .connected,
                isStartingBackupByApp: false,
                session: pendingSession()
            )
        )
    }

    // MARK: - v1.4.0：每次外部挂载都备份（10 分钟防抖 + 自动备份开关）

    func testMountBackupRequiresAutomaticBackupEnabledAndDebounceElapsed() {
        XCTAssertEqual(ScheduledBackupPolicy.mountBackupDebounce, 10 * 60)

        // 系统自动备份关闭：即使距离上次备份很久也不主动备份
        XCTAssertFalse(
            ScheduledBackupPolicy.isMountBackupDue(
                schedule: schedule(isAutomatic: false, lastBackupDate: now.addingTimeInterval(-200_000)),
                at: now,
                lastAttempt: nil
            )
        )
        // 距上次备份 9 分钟：防抖未满，不触发
        XCTAssertFalse(
            ScheduledBackupPolicy.isMountBackupDue(
                schedule: schedule(lastBackupDate: now.addingTimeInterval(-9 * 60)),
                at: now,
                lastAttempt: nil
            )
        )
        // 距上次备份刚好 10 分钟：触发
        XCTAssertTrue(
            ScheduledBackupPolicy.isMountBackupDue(
                schedule: schedule(lastBackupDate: now.addingTimeInterval(-10 * 60)),
                at: now,
                lastAttempt: nil
            )
        )
        // 白天插盘、距上次备份仅 1 小时（未满 24h）：v1.4.0 起仍触发
        XCTAssertTrue(
            ScheduledBackupPolicy.isMountBackupDue(
                schedule: schedule(lastBackupDate: now.addingTimeInterval(-3_600)),
                at: now,
                lastAttempt: nil
            )
        )
        // 距上次尝试 5 分钟：防抖未满
        XCTAssertFalse(
            ScheduledBackupPolicy.isMountBackupDue(
                schedule: schedule(lastBackupDate: now.addingTimeInterval(-3 * interval)),
                at: now,
                lastAttempt: now.addingTimeInterval(-5 * 60)
            )
        )
        // 新盘/无快照历史（lastBackupDate == nil）也视为需要备份
        XCTAssertTrue(
            ScheduledBackupPolicy.isMountBackupDue(
                schedule: schedule(lastBackupDate: nil),
                at: now,
                lastAttempt: nil
            )
        )
        // 无快照历史但刚刚尝试过：仍遵守 10 分钟防抖
        XCTAssertFalse(
            ScheduledBackupPolicy.isMountBackupDue(
                schedule: schedule(lastBackupDate: nil),
                at: now,
                lastAttempt: now.addingTimeInterval(-60)
            )
        )
    }

    func testShouldBackUpOnMountCombinesEdgeSessionAndDebounce() {
        let dueSchedule = schedule(lastBackupDate: now.addingTimeInterval(-3_600))
        XCTAssertTrue(
            ScheduledBackupPolicy.shouldBackUpOnMount(
                previousDiskStatus: .ejected,
                currentDiskStatus: .connected,
                isStartingBackupByApp: false,
                schedule: dueSchedule,
                lastAttempt: nil,
                now: now,
                session: pendingSession()
            )
        )
        // 会话已处理：同一挂载会话不再触发
        var handled = pendingSession()
        handled.markHandled()
        XCTAssertFalse(
            ScheduledBackupPolicy.shouldBackUpOnMount(
                previousDiskStatus: .ejected,
                currentDiskStatus: .connected,
                isStartingBackupByApp: false,
                schedule: dueSchedule,
                lastAttempt: nil,
                now: now,
                session: handled
            )
        )
        // 会话未开启（例如本应用自挂载后保持挂载）：不触发
        XCTAssertFalse(
            ScheduledBackupPolicy.shouldBackUpOnMount(
                previousDiskStatus: .ejected,
                currentDiskStatus: .connected,
                isStartingBackupByApp: false,
                schedule: dueSchedule,
                lastAttempt: nil,
                now: now,
                session: MountBackupSessionTracker()
            )
        )
        // 系统自动备份关闭：不触发
        XCTAssertFalse(
            ScheduledBackupPolicy.shouldBackUpOnMount(
                previousDiskStatus: .ejected,
                currentDiskStatus: .connected,
                isStartingBackupByApp: false,
                schedule: schedule(isAutomatic: false, lastBackupDate: now.addingTimeInterval(-3_600)),
                lastAttempt: nil,
                now: now,
                session: pendingSession()
            )
        )
        // 10 分钟内刚备份过：不触发
        XCTAssertFalse(
            ScheduledBackupPolicy.shouldBackUpOnMount(
                previousDiskStatus: .ejected,
                currentDiskStatus: .connected,
                isStartingBackupByApp: false,
                schedule: schedule(lastBackupDate: now.addingTimeInterval(-5 * 60)),
                lastAttempt: nil,
                now: now,
                session: pendingSession()
            )
        )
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
                session: pendingSession()
            )
        )
        XCTAssertFalse(
            ScheduledBackupPolicy.shouldCheckOnMount(
                previousDiskStatus: .startingBackup,
                currentDiskStatus: .ejectFailed,
                isStartingBackupByApp: true,
                session: pendingSession()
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

    // MARK: - 24h 定时兜底与限流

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

    func testEachMountSessionTriggersOnceWithinDebounceWindow() {
        // 模拟多次插拔（每次都是新的挂载会话）：10 分钟防抖内只触发一次，满 10 分钟后再次挂载可触发第二次。
        let sched = schedule(lastBackupDate: now.addingTimeInterval(-2 * interval))
        var lastAttempt: Date?
        var triggeredMinutes: [Int] = []
        for minute in 0...11 {
            let at = now.addingTimeInterval(Double(minute) * 60)
            var session = MountBackupSessionTracker()
            session.openSession()
            let shouldStart = ScheduledBackupPolicy.shouldBackUpOnMount(
                previousDiskStatus: .ejected,
                currentDiskStatus: .connected,
                isStartingBackupByApp: false,
                schedule: sched,
                lastAttempt: lastAttempt,
                now: at,
                session: session
            )
            if shouldStart {
                triggeredMinutes.append(minute)
                lastAttempt = at
                session.markHandled()
            }
        }
        XCTAssertEqual(triggeredMinutes, [0, 10])
    }

    func testKeepMountedAfterBackupDoesNotLoop() {
        // 备份完成（lastBackupDate 更新为当前时刻）且设置了「备份后保持挂载」：
        // 同一会话已处理，不再由挂载边沿触发；24h 定时兜底在间隔内也不触发。
        let sched = schedule(lastBackupDate: now)
        var session = pendingSession()
        session.markHandled()
        XCTAssertFalse(
            ScheduledBackupPolicy.shouldBackUpOnMount(
                previousDiskStatus: .ejected,
                currentDiskStatus: .connected,
                isStartingBackupByApp: false,
                schedule: sched,
                lastAttempt: now,
                now: now,
                session: session
            )
        )
        XCTAssertFalse(
            ScheduledBackupPolicy.isDue(schedule: sched, at: now, lastAttempt: now)
        )
        // 盘持续挂载超过 24h 后，定时兜底仍会再次发起
        XCTAssertTrue(
            ScheduledBackupPolicy.isDue(
                schedule: sched,
                at: now.addingTimeInterval(interval),
                lastAttempt: now
            )
        )
    }

    // MARK: - 完整真值表

    func testExhaustiveMountEdgeTruthTable() {
        let statuses = allStatuses.map(\.status)
        var pending = MountBackupSessionTracker()
        pending.openSession()
        var handled = pending
        handled.markHandled()
        let inactive = MountBackupSessionTracker()
        let sessions: [(MountBackupSessionTracker, Bool)] = [
            (pending, true), (handled, false), (inactive, false),
        ]
        for previous in statuses {
            for current in statuses {
                for isStartingBackupByApp in [false, true] {
                    for (session, sessionPending) in sessions {
                        let actual = ScheduledBackupPolicy.shouldCheckOnMount(
                            previousDiskStatus: previous,
                            currentDiskStatus: current,
                            isStartingBackupByApp: isStartingBackupByApp,
                            session: session
                        )
                        let expected = sessionPending
                            && !isStartingBackupByApp
                            && ScheduledBackupPolicy.canCheckSchedule(current)
                            && !ScheduledBackupPolicy.isMounted(previous)
                            && ScheduledBackupPolicy.isMounted(current)
                        XCTAssertEqual(
                            actual,
                            expected,
                            "\(previous) -> \(current), byApp=\(isStartingBackupByApp), pending=\(sessionPending)"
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
        // 手动解锁 / 进入 Time Machine / 口令补录期间 depth > 0，
        // 即使到点也不得把自挂载识别为外部挂载边沿。
        XCTAssertFalse(
            ScheduledBackupPolicy.shouldCheckOnMount(
                previousDiskStatus: .ejected,
                currentDiskStatus: .connected,
                isStartingBackupByApp: true,
                session: pendingSession()
            )
        )
        // 外部盘物理插入（depth == 0）仍按新规则立即检查
        XCTAssertTrue(
            ScheduledBackupPolicy.shouldCheckOnMount(
                previousDiskStatus: .ejected,
                currentDiskStatus: .connected,
                isStartingBackupByApp: false,
                session: pendingSession()
            )
        )
    }
}
