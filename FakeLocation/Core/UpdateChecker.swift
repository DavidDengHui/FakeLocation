import Foundation
import UIKit

struct AppUpdateInfo: Sendable {
    let version: String
    let build: String
    let downloadURL: URL
    let size: Int?
    let notes: String
}

enum UpdateCheckError: LocalizedError {
    case network(String)
    case invalidResponse
    case notFound

    var errorDescription: String? {
        switch self {
        case .network(let message): return "检查更新失败：\(message)"
        case .invalidResponse: return "检查更新失败：更新源返回数据无效。"
        case .notFound: return "检查更新失败：更新源中未找到本应用。"
        }
    }
}

enum UpdateChecker {
    static let sourceURL = URL(string: "https://thub-sajbma2ryjz.qoder.zone/functions/v1/app/altstore.json")!

    static var currentVersion: (version: String, build: String) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return (version, build)
    }

    /// 拉取聚合 AltStore 源，选出本应用最新版本；无更新返回 nil。
    static func fetchLatestUpdate() async throws -> AppUpdateInfo? {
        var request = URLRequest(url: sourceURL)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let data: Data
        do {
            let (responseData, _) = try await URLSession.shared.data(for: request)
            data = responseData
        } catch {
            throw UpdateCheckError.network(error.localizedDescription)
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let apps = root["apps"] as? [[String: Any]] else {
            throw UpdateCheckError.invalidResponse
        }
        let bundleID = Bundle.main.bundleIdentifier ?? "com.ddh.Blink"
        guard let app = apps.first(where: { ($0["bundleIdentifier"] as? String) == bundleID }) else {
            throw UpdateCheckError.notFound
        }
        let versions = app["versions"] as? [[String: Any]] ?? []
        var candidates: [AppUpdateInfo] = []
        for item in versions {
            guard let version = item["version"] as? String,
                  let urlString = item["downloadURL"] as? String,
                  let url = URL(string: urlString) else { continue }
            let build = (item["buildVersion"] as? String) ?? ""
            let size = item["size"] as? Int
            let notes = (item["localizedDescription"] as? String)
                ?? (item["tagline"] as? String) ?? ""
            candidates.append(AppUpdateInfo(version: version, build: build, downloadURL: url, size: size, notes: notes))
        }
        guard let best = candidates.max(by: { compare($0.version, $0.build, $1.version, $1.build) < 0 }) else {
            return nil
        }
        let current = currentVersion
        return compare(best.version, best.build, current.version, current.build) > 0 ? best : nil
    }

    static func compare(_ v1: String, _ b1: String, _ v2: String, _ b2: String) -> Int {
        let p1 = v1.split(separator: ".").map { Int($0) ?? 0 }
        let p2 = v2.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(p1.count, p2.count) {
            let a = i < p1.count ? p1[i] : 0
            let b = i < p2.count ? p2[i] : 0
            if a != b { return a > b ? 1 : -1 }
        }
        let n1 = Int(b1) ?? 0
        let n2 = Int(b2) ?? 0
        if n1 != n2 { return n1 > n2 ? 1 : -1 }
        return 0
    }
}

struct SideloaderApp: Identifiable, Sendable {
    let id: String
    let name: String
    let queryScheme: String

    static let all: [SideloaderApp] = [
        .init(id: "altstore", name: "AltStore", queryScheme: "altstore"),
        .init(id: "sidestore", name: "SideStore", queryScheme: "sidestore"),
        .init(id: "feather", name: "Feather", queryScheme: "feather"),
        .init(id: "livecontainer", name: "LiveContainer", queryScheme: "livecontainer"),
        .init(id: "gtgo", name: "通广铁", queryScheme: "gtgo"),
        .init(id: "trollstore", name: "TrollStore", queryScheme: "apple-magnifier"),
    ]

    func installURL(for ipa: URL) -> URL? {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let encoded = ipa.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        switch id {
        case "feather":
            return URL(string: "feather://install/" + ipa.absoluteString)
        case "livecontainer":
            return URL(string: "livecontainer://install?url=\(encoded)")
        case "gtgo":
            let bundleID = Bundle.main.bundleIdentifier ?? "com.ddh.Blink"
            let encodedBundle = bundleID.addingPercentEncoding(withAllowedCharacters: allowed) ?? bundleID
            return URL(string: "gtgo://install?url=\(encoded)&type=independent&bundleId=\(encodedBundle)")
        default:
            return URL(string: "\(queryScheme)://install?url=\(encoded)")
        }
    }

    @MainActor
    static func installed() -> [SideloaderApp] {
        all.filter { app in
            guard let url = URL(string: "\(app.queryScheme)://") else { return false }
            return UIApplication.shared.canOpenURL(url)
        }
    }
}
