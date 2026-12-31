//
//  UpdateRetryPolicy.swift
//  TimeMachineEjector Encrypted
//
//  v1.4.0：更新检查失败时的有限重试策略（纯逻辑，可单测）。
//  自动检查失败后最多重试 1 次（延迟 10 秒）；手动检查失败不重试，保持现有失败弹窗。
//

import Foundation

enum UpdateRetryPolicy {
    /// 自动检查失败后的重试延迟（秒）。
    static let retryDelaySeconds: TimeInterval = 10
    /// 重试延迟的 Duration 形式。
    static let retryDelay: Duration = .seconds(10)
    /// 自动检查失败后最多重试次数。
    static let maxRetryCount: Int = 1

    /// 失败后是否应重试：仅自动检查（`manual == false`），且已重试次数未达上限。
    static func shouldRetry(manual: Bool, retriesAlreadyDone: Int) -> Bool {
        guard !manual else { return false }
        return retriesAlreadyDone < maxRetryCount
    }

    /// 根据检查结果决定是否重试；只有 `.failed` 才可能重试，成功（最新/有更新）不重试。
    static func shouldRetry(
        result: UpdateChecker.UpdateCheckResult,
        manual: Bool,
        retriesAlreadyDone: Int
    ) -> Bool {
        guard case .failed = result else { return false }
        return shouldRetry(manual: manual, retriesAlreadyDone: retriesAlreadyDone)
    }
}
