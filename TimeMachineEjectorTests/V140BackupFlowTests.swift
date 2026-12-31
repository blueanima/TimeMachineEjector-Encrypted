//
//  V140BackupFlowTests.swift
//  TimeMachineEjectorTests
//
//  v1.4.0 巡检改进 2/3/4：
//  - 接线层可测试性：挂载会话、流程深度、BackupRefreshPlanner、计划执行器、挂载通知协调器
//  - 每次外部挂载都备份的行为规则
//  - 更新检查失败有限重试策略
//  不实例化 AppDelegate、不注册真实通知中心、不触发真实备份。
//

import AppKit
import Foundation
import XCTest
@testable import TimeMachineEjector

final class V140BackupFlowTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func schedule(
        isAutomatic: Bool = true,
        interval: TimeInterval = 86_400,
        lastBackupDate: Date? = nil
    ) -> TimeMachine.Schedule {
        TimeMachine.Schedule(isAutomatic: isAutomatic, interval: interval, lastBackupDate: lastBackupDate)
    }

    private func plannerInput(
        previous: BackupDiskStatus?,
        current: BackupDiskStatus,
        isStartingBackupByApp: Bool = false,
        schedule: TimeMachine.Schedule? = nil,
        lastAttempt: Date? = nil,
        now: Date? = nil,
        session: MountBackupSessionTracker = MountBackupSessionTracker(),
        wasBackupRunningBeforeUpdate: Bool = false,
        isRunning: Bool = false
    ) -> BackupRefreshInput {
        BackupRefreshInput(
            wasBackupRunningBeforeUpdate: wasBackupRunningBeforeUpdate,
            isRunning: isRunning,
            previousDiskStatus: previous,
            currentDiskStatus: current,
            isStartingBackupByApp: isStartingBackupByApp,
            schedule: schedule,
            lastAttempt: lastAttempt,
            now: now ?? self.now,
            mountSession: session
        )
    }

    // MARK: - 挂载会话（改进 3）

    func testMountBackupSessionTrackerLifecycle() {
        var session = MountBackupSessionTracker()
        XCTAssertFalse(session.isActive)
        XCTAssertFalse(session.isHandled)
        XCTAssertFalse(session.isPending)

        session.openSession()
        XCTAssertTrue(session.isActive)
        XCTAssertFalse(session.isHandled)
        XCTAssertTrue(session.isPending)

        XCTAssertTrue(session.markHandled())
        XCTAssertTrue(session.isHandled)
        XCTAssertFalse(session.isPending)
        // 已处理会话不重复标记
        XCTAssertFalse(session.markHandled())

        session.closeSession()
        XCTAssertFalse(session.isActive)
        XCTAssertFalse(session.isHandled)
        XCTAssertFalse(session.isPending)
    }

    func testReopenSessionAfterUnmountIsPendingAgain() {
        var session = MountBackupSessionTracker()
        session.openSession()
        session.markHandled()
        session.closeSession()
        session.openSession()
        XCTAssertTrue(session.isPending)
        // 第二次挂载会话可以再次触发
        XCTAssertTrue(session.markHandled())
    }

    // MARK: - 流程深度（改进 2）

    func testBackupFlowDepthTracksNestingAndClampsAtZero() {
        let flow = BackupFlowDepth()
        XCTAssertEqual(flow.depth, 0)
        XCTAssertFalse(flow.isActive)

        flow.enter()
        XCTAssertEqual(flow.depth, 1)
        XCTAssertTrue(flow.isActive)
        flow.enter()
        XCTAssertEqual(flow.depth, 2)
        flow.leave()
        XCTAssertEqual(flow.depth, 1)
        XCTAssertTrue(flow.isActive)
        flow.leave()
        XCTAssertEqual(flow.depth, 0)
        XCTAssertFalse(flow.isActive)
        // 多余的 leave 不会让深度变负
        flow.leave()
        XCTAssertEqual(flow.depth, 0)
        XCTAssertFalse(flow.isActive)
    }

    func testAppBackupFlowsSuppressExternalMountEdgeViaFlowDepth() {
        // 手动解锁 / 进入时间机器 / 口令补录等路径用 BackupFlowDepth 包裹：
        // 期间观察到的自挂载（ejected -> connected）不算外部边沿，不派发挂载备份。
        let dueSchedule = schedule(lastBackupDate: now.addingTimeInterval(-3_600))
        for flowName in ["performUnlock", "unlockCurrentVolume", "enterTimeMachineFlow"] {
            let flow = BackupFlowDepth()
            flow.enter()
            XCTAssertTrue(flow.isActive, "flow: \(flowName)")
            let plan = BackupRefreshPlanner.plan(plannerInput(
                previous: .ejected,
                current: .connected,
                isStartingBackupByApp: flow.isActive,
                schedule: dueSchedule
            ))
            XCTAssertFalse(plan.shouldCheckMountBackup, "flow: \(flowName)")
            XCTAssertFalse(plan.shouldDispatchMountCheck, "flow: \(flowName)")
            XCTAssertFalse(plan.mountSession.isActive, "flow: \(flowName)")
            flow.leave()

            // 流程结束后同一状态转移（深度为 0）才是真正的外部挂载边沿
            let externalPlan = BackupRefreshPlanner.plan(plannerInput(
                previous: .ejected,
                current: .connected,
                isStartingBackupByApp: flow.isActive,
                schedule: dueSchedule
            ))
            XCTAssertTrue(externalPlan.shouldDispatchMountCheck, "flow: \(flowName)")
        }
    }

    // MARK: - refresh 计划（改进 2/3）

    func testPlannerRunningEdgeMatchesCompletionPolicy() {
        let edge = BackupRefreshPlanner.plan(plannerInput(
            previous: .connected,
            current: .connected,
            wasBackupRunningBeforeUpdate: true,
            isRunning: false
        ))
        XCTAssertTrue(edge.shouldHandleBackupFinish)

        let steadyIdle = BackupRefreshPlanner.plan(plannerInput(
            previous: .connected,
            current: .connected,
            wasBackupRunningBeforeUpdate: false,
            isRunning: false
        ))
        XCTAssertFalse(steadyIdle.shouldHandleBackupFinish)

        let stillRunning = BackupRefreshPlanner.plan(plannerInput(
            previous: .connected,
            current: .connected,
            wasBackupRunningBeforeUpdate: true,
            isRunning: true
        ))
        XCTAssertFalse(stillRunning.shouldHandleBackupFinish)
    }

    func testPlannerOpensSessionOnExternalMountEdgeAndDispatchesWhenDue() {
        let plan = BackupRefreshPlanner.plan(plannerInput(
            previous: .ejected,
            current: .connected,
            schedule: schedule(lastBackupDate: now.addingTimeInterval(-3_600))
        ))
        XCTAssertTrue(plan.shouldCheckMountBackup)
        XCTAssertTrue(plan.shouldDispatchMountCheck)
        XCTAssertTrue(plan.mountSession.isActive)
        XCTAssertTrue(plan.mountSession.isPending)
    }

    func testPlannerDispatchesForNewDiskWithoutLastBackupDate() {
        let plan = BackupRefreshPlanner.plan(plannerInput(
            previous: .notConnected,
            current: .connected,
            schedule: schedule(lastBackupDate: nil)
        ))
        XCTAssertTrue(plan.shouldDispatchMountCheck)
    }

    func testPlannerDoesNotDispatchWithinDebounceWindow() {
        let plan = BackupRefreshPlanner.plan(plannerInput(
            previous: .ejected,
            current: .connected,
            schedule: schedule(lastBackupDate: now.addingTimeInterval(-5 * 60))
        ))
        XCTAssertTrue(plan.shouldCheckMountBackup)
        XCTAssertFalse(plan.shouldDispatchMountCheck)
        // 会话仍然开启：同一挂载会话不会在后续 refresh 再次产生边沿
        XCTAssertTrue(plan.mountSession.isActive)
        let next = BackupRefreshPlanner.plan(plannerInput(
            previous: .connected,
            current: .connected,
            schedule: schedule(lastBackupDate: now.addingTimeInterval(-5 * 60)),
            session: plan.mountSession
        ))
        XCTAssertFalse(next.shouldCheckMountBackup)
        XCTAssertFalse(next.shouldDispatchMountCheck)
    }

    func testPlannerDoesNotDispatchWhenAutomaticBackupOff() {
        let plan = BackupRefreshPlanner.plan(plannerInput(
            previous: .ejected,
            current: .connected,
            schedule: schedule(isAutomatic: false, lastBackupDate: now.addingTimeInterval(-3 * 86_400))
        ))
        XCTAssertTrue(plan.shouldCheckMountBackup)
        XCTAssertFalse(plan.shouldDispatchMountCheck)
    }

    func testPlannerNeverDispatchesWithoutSchedule() {
        let plan = BackupRefreshPlanner.plan(plannerInput(
            previous: .ejected,
            current: .connected,
            schedule: nil
        ))
        XCTAssertFalse(plan.shouldCheckMountBackup)
        XCTAssertFalse(plan.shouldDispatchMountCheck)
    }

    func testPlannerClosesSessionWhenUnmounted() {
        var session = MountBackupSessionTracker()
        session.openSession()
        session.markHandled()
        let plan = BackupRefreshPlanner.plan(plannerInput(
            previous: .connected,
            current: .ejected,
            schedule: schedule(lastBackupDate: now.addingTimeInterval(-3_600)),
            session: session
        ))
        XCTAssertFalse(plan.mountSession.isActive)
        XCTAssertFalse(plan.mountSession.isHandled)
        XCTAssertFalse(plan.shouldDispatchMountCheck)
    }

    func testPlannerDoesNotDispatchForHandledSessionWithoutNewEdge() {
        var session = MountBackupSessionTracker()
        session.openSession()
        session.markHandled()
        // 同一挂载会话内保持已挂载（无新边沿）：即使到点/防抖已满足也不派发。
        let plan = BackupRefreshPlanner.plan(plannerInput(
            previous: .connected,
            current: .connected,
            schedule: schedule(lastBackupDate: now.addingTimeInterval(-3_600)),
            session: session
        ))
        XCTAssertFalse(plan.shouldCheckMountBackup)
        XCTAssertFalse(plan.shouldDispatchMountCheck)
        XCTAssertTrue(plan.mountSession.isActive)
        XCTAssertTrue(plan.mountSession.isHandled)
    }

    func testSessionHandledStateSurvivesBackupInProgressAndCompletion() {
        // 外部挂载边沿开启会话
        let opened = BackupRefreshPlanner.plan(plannerInput(
            previous: .ejected,
            current: .connected,
            schedule: schedule(lastBackupDate: now.addingTimeInterval(-3_600))
        ))
        XCTAssertTrue(opened.mountSession.isPending)
        var session = opened.mountSession
        session.markHandled()

        // 备份启动中 / 备份中：会话保持「已处理」，不被关闭或重置
        let starting = BackupRefreshPlanner.plan(plannerInput(
            previous: .connected,
            current: .startingBackup,
            session: session
        ))
        XCTAssertTrue(starting.mountSession.isActive)
        XCTAssertTrue(starting.mountSession.isHandled)
        let running = BackupRefreshPlanner.plan(plannerInput(
            previous: .startingBackup,
            current: .backingUp(progress: 42),
            session: starting.mountSession
        ))
        XCTAssertTrue(running.mountSession.isHandled)

        // 备份完成（backingUp -> connected，keepMounted 场景）：不重置已处理会话
        let finished = BackupRefreshPlanner.plan(plannerInput(
            previous: .backingUp(progress: 100),
            current: .connected,
            schedule: schedule(lastBackupDate: now),
            lastAttempt: now,
            now: now,
            session: running.mountSession
        ))
        XCTAssertTrue(finished.mountSession.isActive)
        XCTAssertTrue(finished.mountSession.isHandled)
        XCTAssertFalse(finished.shouldDispatchMountCheck)
    }

    func testNewExternalEdgeAfterHandledSessionStartsNewPendingSession() {
        var session = MountBackupSessionTracker()
        session.openSession()
        session.markHandled()
        // 卸载后重新挂载是新的挂载会话：开启新的未处理会话，允许再次触发。
        let plan = BackupRefreshPlanner.plan(plannerInput(
            previous: .ejected,
            current: .connected,
            schedule: schedule(lastBackupDate: now.addingTimeInterval(-3_600)),
            session: session
        ))
        XCTAssertTrue(plan.shouldCheckMountBackup)
        XCTAssertTrue(plan.shouldDispatchMountCheck)
        XCTAssertTrue(plan.mountSession.isPending)
    }

    func testRemountAfterUnmountTriggersSecondSessionBackup() {
        let dueSchedule = schedule(lastBackupDate: now.addingTimeInterval(-3_600))
        // 第一次外部挂载
        let first = BackupRefreshPlanner.plan(plannerInput(
            previous: .ejected,
            current: .connected,
            schedule: dueSchedule
        ))
        XCTAssertTrue(first.shouldDispatchMountCheck)
        var session = first.mountSession
        session.markHandled()
        // 同一挂载会话内反复 refresh + 定时检查不重复
        let repeated = BackupRefreshPlanner.plan(plannerInput(
            previous: .connected,
            current: .connected,
            schedule: dueSchedule,
            session: session
        ))
        XCTAssertFalse(repeated.shouldDispatchMountCheck)
        // 卸载后重新挂载（且距上次尝试已满 10 分钟）触发第二次
        let unmounted = BackupRefreshPlanner.plan(plannerInput(
            previous: .connected,
            current: .ejected,
            schedule: dueSchedule,
            session: repeated.mountSession
        ))
        let second = BackupRefreshPlanner.plan(plannerInput(
            previous: .ejected,
            current: .connected,
            schedule: dueSchedule,
            lastAttempt: now.addingTimeInterval(-11 * 60),
            now: now,
            session: unmounted.mountSession
        ))
        XCTAssertTrue(second.shouldDispatchMountCheck)
        XCTAssertTrue(second.mountSession.isPending)
    }

    func testTimerFallbackStillWorksAfter24HoursWhileKeptMounted() {
        let last = now.addingTimeInterval(-86_399)
        let beforeDue = BackupRefreshPlanner.plan(plannerInput(
            previous: .connected,
            current: .connected,
            schedule: schedule(lastBackupDate: last),
            now: now,
            session: MountBackupSessionTracker()
        ))
        // 挂载边沿路径不派发（当前没有边沿），定时路径由 ScheduledBackupPolicy.isDue 决定
        XCTAssertFalse(beforeDue.shouldDispatchMountCheck)
        XCTAssertFalse(ScheduledBackupPolicy.isDue(
            schedule: schedule(lastBackupDate: last),
            at: now,
            lastAttempt: now.addingTimeInterval(-86_399)
        ))
        XCTAssertTrue(ScheduledBackupPolicy.isDue(
            schedule: schedule(lastBackupDate: last),
            at: now.addingTimeInterval(86_400),
            lastAttempt: now.addingTimeInterval(-86_399)
        ))
    }

    // MARK: - 计划执行器接线契约（改进 2）

    func testPlanExecutorInvokesHandleThenDispatchWithCapturedValues() async {
        let executor = BackupRefreshPlanExecutor()
        var events: [String] = []
        executor.handleBackupFinish = { wasBackupRunningBeforeUpdate, isRunning in
            events.append("handle:\(wasBackupRunningBeforeUpdate):\(isRunning)")
        }
        executor.dispatchMountCheck = {
            events.append("dispatch")
        }
        let plan = BackupRefreshPlan(
            shouldHandleBackupFinish: true,
            shouldCheckMountBackup: true,
            shouldDispatchMountCheck: true,
            mountSession: MountBackupSessionTracker()
        )
        await executor.execute(plan, wasBackupRunningBeforeUpdate: true, isRunning: false)
        // 完成处理必须先于挂载派发，且旧值（覆盖前捕获）原样传入
        XCTAssertEqual(events, ["handle:true:false", "dispatch"])
    }

    func testPlanExecutorSkipsDispatchWhenStatusGuardFails() async {
        let executor = BackupRefreshPlanExecutor()
        var dispatched = 0
        executor.dispatchMountCheck = { dispatched += 1 }
        executor.canDispatchMountCheck = { false }
        let plan = BackupRefreshPlan(shouldDispatchMountCheck: true)
        await executor.execute(plan, wasBackupRunningBeforeUpdate: false, isRunning: false)
        XCTAssertEqual(dispatched, 0)
    }

    func testPlanExecutorDoesNotInvokeMountDispatchWhenPlanFlagIsFalse() async {
        let executor = BackupRefreshPlanExecutor()
        var handled = 0
        var dispatched = 0
        executor.handleBackupFinish = { _, _ in handled += 1 }
        executor.dispatchMountCheck = { dispatched += 1 }
        // 只有完成处理：不应派发挂载检查
        let handleOnly = BackupRefreshPlan(shouldHandleBackupFinish: true, shouldDispatchMountCheck: false)
        await executor.execute(handleOnly, wasBackupRunningBeforeUpdate: true, isRunning: false)
        XCTAssertEqual(handled, 1)
        XCTAssertEqual(dispatched, 0)

        // 两者都为 false：什么都不做
        let none = BackupRefreshPlan()
        await executor.execute(none, wasBackupRunningBeforeUpdate: true, isRunning: false)
        XCTAssertEqual(handled, 1)
        XCTAssertEqual(dispatched, 0)

        // 只有挂载派发：必须调用 dispatchMountCheck（删除该分支会被本断言捕获）
        let dispatchOnly = BackupRefreshPlan(shouldDispatchMountCheck: true)
        await executor.execute(dispatchOnly, wasBackupRunningBeforeUpdate: false, isRunning: false)
        XCTAssertEqual(dispatched, 1)
    }

    // MARK: - 挂载通知协调器（改进 2）

    func testMountObserverCoordinatorRegistersOnceAndStops() {
        let center = NotificationCenter()
        var callbacks = 0
        let coordinator = MountObserverCoordinator(center: center, queue: nil) {
            callbacks += 1
        }
        XCTAssertFalse(coordinator.isObserving)

        coordinator.start()
        coordinator.start()
        XCTAssertTrue(coordinator.isObserving)
        XCTAssertEqual(coordinator.registrationCount, 1)

        center.post(name: NSWorkspace.didMountNotification, object: nil)
        XCTAssertEqual(callbacks, 1)

        coordinator.stop()
        XCTAssertFalse(coordinator.isObserving)
        center.post(name: NSWorkspace.didMountNotification, object: nil)
        XCTAssertEqual(callbacks, 1)

        // stop 后可以重新注册
        coordinator.start()
        XCTAssertEqual(coordinator.registrationCount, 2)
        center.post(name: NSWorkspace.didMountNotification, object: nil)
        XCTAssertEqual(callbacks, 2)
    }

    func testMountObserverCallbackTriggersRefreshAndIgnoresOtherNotifications() {
        let center = NotificationCenter()
        var refreshCount = 0
        let coordinator = MountObserverCoordinator(center: center, queue: nil) {
            // 对应 AppDelegate 中 onMount -> refresh()
            refreshCount += 1
        }
        coordinator.start()
        center.post(name: NSWorkspace.didUnmountNotification, object: nil)
        center.post(name: Notification.Name("unrelated"), object: nil)
        XCTAssertEqual(refreshCount, 0)
        center.post(name: NSWorkspace.didMountNotification, object: nil)
        XCTAssertEqual(refreshCount, 1)
        coordinator.stop()
        center.post(name: NSWorkspace.didMountNotification, object: nil)
        XCTAssertEqual(refreshCount, 1)
    }

    // MARK: - 更新检查失败有限重试（改进 4）

    func testUpdateRetryPolicyConstants() {
        XCTAssertEqual(UpdateRetryPolicy.retryDelaySeconds, 10)
        XCTAssertEqual(UpdateRetryPolicy.retryDelay, .seconds(10))
        XCTAssertEqual(UpdateRetryPolicy.maxRetryCount, 1)
    }

    func testUpdateRetryPolicyAutoFailureRetriesOnceThenStops() {
        let failed = UpdateChecker.UpdateCheckResult.failed(message: "timeout")
        XCTAssertTrue(UpdateRetryPolicy.shouldRetry(result: failed, manual: false, retriesAlreadyDone: 0))
        XCTAssertFalse(UpdateRetryPolicy.shouldRetry(result: failed, manual: false, retriesAlreadyDone: 1))
        // 手动检查失败不重试
        XCTAssertFalse(UpdateRetryPolicy.shouldRetry(result: failed, manual: true, retriesAlreadyDone: 0))
        XCTAssertFalse(UpdateRetryPolicy.shouldRetry(manual: true, retriesAlreadyDone: 0))
    }

    func testUpdateRetryPolicySuccessDoesNotRetry() {
        let upToDate = UpdateChecker.UpdateCheckResult.upToDate(
            current: SemanticVersion(major: 1, minor: 4, patch: 0)
        )
        let available = UpdateChecker.UpdateCheckResult.updateAvailable(
            latest: SemanticVersion(major: 1, minor: 5, patch: 0),
            url: URL(string: "https://example.com/release")!
        )
        for result in [upToDate, available] {
            XCTAssertFalse(UpdateRetryPolicy.shouldRetry(result: result, manual: false, retriesAlreadyDone: 0))
            XCTAssertFalse(UpdateRetryPolicy.shouldRetry(result: result, manual: true, retriesAlreadyDone: 0))
        }
    }

    func testUpdateRetryPolicySimulatesAutoAndManualAttemptLifecycle() {
        let failed = UpdateChecker.UpdateCheckResult.failed(message: "offline")
        // 自动检查：失败 -> 重试 1 次 -> 仍失败则停止（共 2 次尝试）
        var autoAttempts = 0
        var retriesDone = 0
        while true {
            autoAttempts += 1
            if case .failed = failed,
               UpdateRetryPolicy.shouldRetry(result: failed, manual: false, retriesAlreadyDone: retriesDone) {
                retriesDone += 1
                continue
            }
            break
        }
        XCTAssertEqual(autoAttempts, 2)
        XCTAssertEqual(retriesDone, 1)

        // 手动检查：失败后不重试（共 1 次尝试）
        var manualAttempts = 0
        var manualRetries = 0
        while true {
            manualAttempts += 1
            if case .failed = failed,
               UpdateRetryPolicy.shouldRetry(result: failed, manual: true, retriesAlreadyDone: manualRetries) {
                manualRetries += 1
                continue
            }
            break
        }
        XCTAssertEqual(manualAttempts, 1)
        XCTAssertEqual(manualRetries, 0)
    }
}
