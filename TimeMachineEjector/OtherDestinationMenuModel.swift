//
//  OtherDestinationMenuModel.swift
//  TimeMachineEjector Encrypted
//
//  多备份目的地：主目的地选择规则与「其他备份卷」子菜单的纯模型。
//

import Foundation

struct OtherDestinationSnapshot: Equatable {
    let destination: TimeMachine.Destination
    let volume: Disk.Info?
}

enum OtherDestinationMenuModel {
    enum Action: Equatable {
        case unlock(destinationID: String)
    }

    struct Row: Equatable {
        enum Kind: Equatable {
            case separator
            case status
            case encryption
            case unlockAction
        }

        let kind: Kind
        let title: String
        let isEnabled: Bool
        let action: Action?
    }

    /// 主目的地：优先 `lastDestination == 1`，否则取第一个。
    static func primaryDestination(from destinations: [TimeMachine.Destination]) -> TimeMachine.Destination? {
        destinations.first(where: { $0.lastDestination == 1 }) ?? destinations.first
    }

    /// 除主目的地之外的附加目的地（保持原顺序）。
    static func extras(from destinations: [TimeMachine.Destination]) -> [TimeMachine.Destination] {
        guard let primary = primaryDestination(from: destinations) else {
            return []
        }
        return destinations.filter { $0.id != primary.id }
    }

    /// 为附加目的地生成子菜单行：状态行、加密状态行（可选）、解锁并挂载动作行，目的地之间用分隔符。
    static func build(
        snapshots: [OtherDestinationSnapshot],
        volumeUUIDs: [String: String],
        language: ResolvedLanguage
    ) -> [Row] {
        let l10n = L10n(language: language)
        var rows: [Row] = []
        for (index, snapshot) in snapshots.enumerated() {
            if index > 0 {
                rows.append(Row(kind: .separator, title: "", isEnabled: false, action: nil))
            }
            let destination = snapshot.destination
            let volume = snapshot.volume
            let status = BackupDiskStatus(destination: destination, status: nil, volume: volume, didFailToEject: false)
            rows.append(Row(
                kind: .status,
                title: status.title(destinationName: destination.name, language: language),
                isEnabled: false,
                action: nil
            ))
            if let encryptionTitle = BackupDiskStatus.encryptionStatusTitle(for: volume, language: language) {
                rows.append(Row(kind: .encryption, title: encryptionTitle, isEnabled: false, action: nil))
            }
            let uuid = volumeUUIDs[destination.id]
            let canUnlock = uuid != nil
                && !(uuid ?? "").isEmpty
                && volume?.volumeUUID == uuid
                && volume?.isEncryptedLocked == true
            rows.append(Row(
                kind: .unlockAction,
                title: l10n.unlockAndMountShort,
                isEnabled: canUnlock,
                action: canUnlock ? .unlock(destinationID: destination.id) : nil
            ))
        }
        return rows
    }
}
