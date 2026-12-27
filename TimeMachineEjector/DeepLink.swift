//
//  DeepLink.swift
//  TimeMachineEjector Encrypted
//
//  URL scheme（tmejector://）命令解析：只接受 tmejector 协议与已知命令。
//

import Foundation

enum DeepLinkCommand: String, Equatable {
    case backup
    case unlock
    case eject
    case status
    case selfcheck
}

enum DeepLink {
    /// 例：`tmejector://backup`、`tmejector:///status`、`tmejector://unlock/`；忽略 query 与尾斜杠。
    static func parse(_ url: URL) -> DeepLinkCommand? {
        guard url.scheme?.lowercased() == "tmejector" else {
            return nil
        }
        var candidate = url.host?.lowercased()
        if candidate == nil || candidate?.isEmpty == true {
            candidate = url.pathComponents
                .filter { $0 != "/" && !$0.isEmpty }
                .first?
                .lowercased()
        }
        guard let candidate, !candidate.isEmpty else {
            return nil
        }
        return DeepLinkCommand(rawValue: candidate)
    }
}
