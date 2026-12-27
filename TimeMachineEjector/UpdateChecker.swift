//
//  UpdateChecker.swift
//  TimeMachineEjector Encrypted
//
//  基于 GitHub Releases API 的更新检查（无第三方依赖）。网络请求通过闭包注入，便于单测不联网。
//

import Foundation

struct SemanticVersion: Equatable, Comparable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int

    init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// 解析 `v1.2.0` / `1.2.0` / `V1.2`（缺省 patch = 0）；非法输入返回 nil。
    init?(_ string: String) {
        var text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") {
            text.removeFirst()
        }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3 else {
            return nil
        }
        guard let major = Int(parts[0]), let minor = Int(parts[1]) else {
            return nil
        }
        let patch: Int
        if parts.count == 3 {
            guard let parsedPatch = Int(parts[2]) else { return nil }
            patch = parsedPatch
        } else {
            patch = 0
        }
        guard major >= 0, minor >= 0, patch >= 0 else { return nil }
        self.init(major: major, minor: minor, patch: patch)
    }

    static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    var description: String {
        "\(major).\(minor).\(patch)"
    }
}

enum UpdateChecker {
    static let releaseAPIURL = URL(string: "https://api.github.com/repos/blueanima/TimeMachineEjector-Encrypted/releases/latest")!

    struct Release: Equatable {
        let tagName: String
        let htmlURL: URL
        let notes: String?
    }

    enum UpdateCheckResult: Equatable {
        case upToDate(current: SemanticVersion)
        case updateAvailable(latest: SemanticVersion, url: URL)
        case failed(message: String)
    }

    static func parseRelease(data: Data) -> Release? {
        struct Payload: Decodable {
            let tag_name: String
            let html_url: String
            let body: String?
        }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
              let url = URL(string: payload.html_url) else {
            return nil
        }
        return Release(tagName: payload.tag_name, htmlURL: url, notes: payload.body)
    }

    static func check(
        current: SemanticVersion,
        fetch: @escaping (URLRequest) async throws -> (Data, URLResponse) = { try await URLSession.shared.data(for: $0) }
    ) async -> UpdateCheckResult {
        var request = URLRequest(url: releaseAPIURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("TimeMachineEjector-Encrypted/\(current)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await fetch(request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return .failed(message: "HTTP \(http.statusCode)")
            }
            guard let release = parseRelease(data: data), let latest = SemanticVersion(release.tagName) else {
                return .failed(message: "Malformed release response")
            }
            if latest > current {
                return .updateAvailable(latest: latest, url: release.htmlURL)
            }
            return .upToDate(current: current)
        } catch {
            return .failed(message: error.localizedDescription)
        }
    }
}
