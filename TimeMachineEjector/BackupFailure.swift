//
//  BackupFailure.swift
//  TimeMachineEjector Encrypted
//
//  最近一次失败的结构化记录、失败引导与待补录密码的上下文。
//  只保存失败类别、时间与不敏感的卷名，不保存任何密码/hex/密钥材料。
//

import Foundation

/// 最近一次失败的原因。`detail` 仅用于不敏感补充信息（如卸载失败时同盘其它卷名）。
struct BackupFailure: Equatable, Codable {
    enum Code: String, Codable, CaseIterable {
        case volumeUUIDUnknown
        case keychainEntryMissing
        case keychainEntryUnreadable
        case keychainEntryInvalid
        case sandboxDenied
        case mountFailed
        case unlockFailed
        case ejectFailed
        case backupStartFailed
        case backupNotStarted
        case keychainSaveFailed
    }

    let code: Code
    let date: Date
    let detail: [String]?

    init(code: Code, date: Date = .now, detail: [String]? = nil) {
        self.code = code
        self.date = date
        let trimmed = detail?.filter { !$0.isEmpty }
        self.detail = (trimmed?.isEmpty ?? true) ? nil : trimmed
    }
}

/// 失败引导窗口的主按钮动作类型。
enum FailurePrimaryAction: Equatable {
    case none
    case openFDA
    case enterPassphrase
    case runSelfCheck
}

/// 失败引导窗口要展示的全部结构化文案（由 L10n 生成，便于单测）。
struct FailureGuide: Equatable {
    let title: String
    let headline: String
    let explanation: String
    let details: [String]
    let stepsTitle: String
    let steps: [String]
    let primaryAction: FailurePrimaryAction
    let primaryButtonTitle: String?
}

/// 密码补录流程的上下文：补录成功后是仅解锁、继续发起备份，还是进入 Time Machine。
struct PendingUnlock: Equatable {
    enum Action: Equatable {
        case unlockOnly
        case backup
        case enterTimeMachine
    }

    let destinationID: String
    let volumeUUID: String
    let volumeName: String?
    let action: Action

    init(destinationID: String, volumeUUID: String, volumeName: String?, action: Action) {
        self.destinationID = destinationID
        self.volumeUUID = volumeUUID
        self.volumeName = volumeName
        self.action = action
    }
}

extension PendingUnlock {
    /// 口令补录成功后的后续动作。
    enum FollowUp: Equatable {
        /// 仅解锁，不做其它事。
        case none
        /// 立即开始备份。
        case startBackup
        /// 进入 Time Machine 浏览界面。
        case openTimeMachine
    }

    /// 该补录上下文对应的后续动作。
    var followUp: FollowUp {
        switch action {
        case .unlockOnly:
            .none
        case .backup:
            .startBackup
        case .enterTimeMachine:
            .openTimeMachine
        }
    }
}

extension DiskMountFailure {
    /// 映射为可持久化、可展示的失败类别。
    var failureCode: BackupFailure.Code {
        switch self {
        case .keychainEntryMissing:
            .keychainEntryMissing
        case .keychainEntryUnreadable:
            .keychainEntryUnreadable
        case .unlockFailed:
            .unlockFailed
        case .sandboxDenied:
            .sandboxDenied
        case .mountFailed:
            .mountFailed
        }
    }
}
