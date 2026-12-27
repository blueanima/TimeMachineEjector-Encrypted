//
//  KeychainStore.swift
//  TimeMachineEjector Encrypted
//
//  把备份卷密码写入登录钥匙串。安全约束：
//  - 明文/hex 只通过 stdin（`security -i` 脚本）传入，绝不出现在任何命令参数、日志或剪贴板；
//  - 写入后立即读回校验，逐字节一致才算成功；
//  - 日志只记录退出码与成功/失败，不记录脚本与输出内容。
//

import Foundation
import os

/// 密码写入抽象，便于单元测试注入 mock。
protocol PassphraseWriting: Sendable {
    func save(hex: String, volumeUUID: String, volumeName: String?) async -> Bool
}

struct SecurityCLIKeychainWriter: PassphraseWriting {
    /// 构造 `security -i` 交互脚本。hex 只出现在脚本（stdin）中。
    /// volumeName 中的 `\` 与 `"` 做转义，其余字符保留 UTF-8。
    static func script(hex: String, volumeUUID: String, volumeName: String?) -> String {
        var arguments = ["add-generic-password", "-U", "-s", volumeUUID, "-a", volumeUUID]
        if let volumeName, !volumeName.isEmpty {
            let escaped = volumeName
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            arguments.append(contentsOf: ["-l", "\"\(escaped)\""])
        }
        arguments.append(contentsOf: ["-D", "\"Encrypted Volume Password\"", "-w", hex])
        return arguments.joined(separator: " ") + "\n"
    }

    func save(hex: String, volumeUUID: String, volumeName: String?) async -> Bool {
        let script = Self.script(hex: hex, volumeUUID: volumeUUID, volumeName: volumeName)
        guard let result = await Command.run("/usr/bin/security", ["-i"], stdin: Data(script.utf8)) else {
            AppLogger.error("Keychain save failed: couldn't run security -i")
            return false
        }
        guard result.isSuccess else {
            AppLogger.error("Keychain save failed: security -i returned \(result.exitStatus)")
            return false
        }
        // 读回校验：解码后的字节必须与输入字节逐字节一致；比较结果不落日志。
        guard let expected = EncryptedVolumeKeychain.decodePassphrase(hex) else {
            AppLogger.error("Keychain save failed: couldn't decode hex for verification")
            return false
        }
        let lookup = await EncryptedVolumeKeychain.lookup(for: volumeUUID, volumeName: volumeName)
        guard case .found(let stored) = lookup, stored == expected else {
            AppLogger.error("Keychain save verification failed for the written passphrase")
            return false
        }
        AppLogger.notice("Keychain save succeeded and verified")
        return true
    }
}
