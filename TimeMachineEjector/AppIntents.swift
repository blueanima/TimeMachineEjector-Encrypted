//
//  AppIntents.swift
//  TimeMachineEjector Encrypted
//
//  快捷指令 / Siri 入口：复用 AppDelegate 的同一套业务逻辑。
//

import AppIntents
import Foundation

@available(macOS 13.0, *)
struct BackUpNowIntent: AppIntent {
    static var title: LocalizedStringResource = "Back Up Now"
    static var description = IntentDescription("Request a Time Machine backup now.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let delegate = AppDelegate.shared else {
            return .result(dialog: "The app isn't ready yet. Please try again.")
        }
        return .result(dialog: "\(await delegate.intentBackUpNow())")
    }
}

@available(macOS 13.0, *)
struct UnlockBackupVolumeIntent: AppIntent {
    static var title: LocalizedStringResource = "Unlock Backup Volume"
    static var description = IntentDescription("Unlock and mount the encrypted Time Machine backup volume.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let delegate = AppDelegate.shared else {
            return .result(dialog: "The app isn't ready yet. Please try again.")
        }
        return .result(dialog: "\(await delegate.intentUnlockBackupVolume())")
    }
}

@available(macOS 13.0, *)
struct EjectBackupVolumeIntent: AppIntent {
    static var title: LocalizedStringResource = "Eject Backup Volume"
    static var description = IntentDescription("Safely eject the mounted Time Machine backup disk.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let delegate = AppDelegate.shared else {
            return .result(dialog: "The app isn't ready yet. Please try again.")
        }
        return .result(dialog: "\(await delegate.intentEjectBackupVolume())")
    }
}

@available(macOS 13.0, *)
struct BackupStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "Backup Status"
    static var description = IntentDescription("Report the current Time Machine backup disk status.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let delegate = AppDelegate.shared else {
            return .result(dialog: "The app isn't ready yet. Please try again.")
        }
        return .result(dialog: "\(await delegate.intentStatusSummary())")
    }
}
