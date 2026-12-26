import Foundation
import Observation
import UIKit

/// Checks GitHub Releases for a newer TravelRadio and hands the IPA to AltStore, SideStore or SideHub.
@MainActor
@Observable
final class UpdateChecker {
    static let shared = UpdateChecker()

    static let repo = "A-Hackers-Guide/TravelRadio"
    nonisolated static let sourceURL = "https://raw.githubusercontent.com/A-Hackers-Guide/TravelRadio/main/apps.json"
    static let repoURL = URL(string: "https://github.com/A-Hackers-Guide/TravelRadio")!

    struct Release: Decodable {
        struct Asset: Decodable { var name: String; var browser_download_url: String; var size: Int }
        var tag_name: String
        var name: String?
        var body: String?
        var html_url: String
        var published_at: String?
        var assets: [Asset]
    }

    var latest: Release?
    var checking = false
    var lastError: String?
    var lastChecked: Date? {
        get { UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "lastUpdateCheck") }
    }
    var dismissedVersion: String? {
        get { UserDefaults.standard.string(forKey: "dismissedUpdate") }
        set { UserDefaults.standard.set(newValue, forKey: "dismissedUpdate") }
    }

    static var currentVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
    static var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0" }

    var latestVersion: String? { latest.map { $0.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV")) } }
    var updateAvailable: Bool { latestVersion.map { Self.isNewer($0, than: Self.currentVersion) } ?? false }
    var showBanner: Bool { updateAvailable && dismissedVersion != latestVersion }
    var ipaURL: String? { latest?.assets.first { $0.name.hasSuffix(".ipa") }?.browser_download_url }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }, pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    func checkIfDue() {
        guard Store.shared.settings.checkUpdates else { return }
        if let d = lastChecked, Date().timeIntervalSince(d) < 6 * 3600, latest != nil { return }
        Task { await check() }
    }

    func check() async {
        checking = true
        lastError = nil
        defer { checking = false }
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("TravelRadio/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            latest = try JSONDecoder().decode(Release.self, from: data)
            lastChecked = Date()
        } catch {
            lastError = "Couldn't reach GitHub."
        }
    }

    enum Installer: String, CaseIterable, Identifiable {
        case sidehub = "SideHub", sidestore = "SideStore", altstore = "AltStore", livecontainer = "LiveContainer"
        var id: String { rawValue }
        var scheme: String { rawValue.lowercased() }
        var icon: String {
            switch self {
            case .sidehub: "square.stack.3d.up.fill"
            case .sidestore: "shippingbox.fill"
            case .altstore: "a.circle.fill"
            case .livecontainer: "cube.transparent.fill"
            }
        }
        var installed: Bool { UIApplication.shared.canOpenURL(URL(string: "\(scheme)://")!) }

        func installURL(ipa: String) -> URL? {
            let enc = ipa.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=?"))) ?? ipa
            return URL(string: "\(scheme)://install?url=\(enc)")
        }

        func sourceURL() -> URL? {
            let enc = UpdateChecker.sourceURL.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=?"))) ?? ""
            return URL(string: "\(scheme)://source?url=\(enc)")
        }
    }
}
