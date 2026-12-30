#if !APPSTORE
// Sideload build only: compiled out of the App Store build (see STORE.md).
import Foundation
import Observation
import UIKit

/// Finds new TravelRadio versions and hands them to the app it was installed with.
///
/// How the installers behave (studied from their source code):
/// - AltStore / SideStore read our `apps.json` source. An update shows in their Updates tab when the source's
///   newest version or build differs from what's installed. Before installing they check that the IPA's version,
///   build and SHA-256 match the source, and that every permission the app uses is listed in the source,
///   or the update fails. `install?url=` re-installs over the existing app and keeps its data.
/// - SideHub: `sidehub://install?url=` sent from inside SideHub is a self-update. SideHub downloads the IPA and,
///   when its bundle ID matches the app that asked, replaces it without asking and reopens it. Data stays.
/// - LiveContainer: `install?url=` downloads the IPA, sees the same bundle ID and asks whether to
///   replace the installed copy. Choosing Replace keeps favorites, recordings and settings.
@MainActor
@Observable
final class UpdateChecker {
    static let shared = UpdateChecker()

    static let repo = "A-Hackers-Guide/TravelRadio"
    nonisolated static let bundleID = "com.ahackersguide.travelradio"
    nonisolated static let sourceURL = "https://raw.githubusercontent.com/A-Hackers-Guide/TravelRadio/main/apps.json"
    static let repoURL = URL(string: "https://github.com/A-Hackers-Guide/TravelRadio")!

    struct Update: Codable, Equatable {
        var version: String
        var build: String?
        var notes: String
        var ipaURL: String
        var size: Int?
        var date: String?
        var pageURL: String
    }

    private(set) var latest: Update?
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
    /// Set after launching a newer version than last time, so we can say what's new.
    var justUpdated: Update?
    private(set) var backupFile: URL?

    static var currentVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
    static var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0" }

    var latestVersion: String? { latest?.version }
    var updateAvailable: Bool {
        guard let l = latest else { return false }
        if Self.isNewer(l.version, than: Self.currentVersion) { return true }
        // Same version, newer build (a re-release): AltStore treats a different build as an update too.
        if l.version == Self.currentVersion, let b = l.build, let nb = Int(b), let cur = Int(Self.build) { return nb > cur }
        return false
    }
    var showBanner: Bool { updateAvailable && dismissedVersion != latestVersion }
    var ipaURL: String? { latest?.ipaURL }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }, pb = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    init() {
        noteLaunchVersion()
    }

    func checkIfDue() {
        guard Store.shared.settings.checkUpdates else { return }
        if let d = lastChecked, Date().timeIntervalSince(d) < 6 * 3600, latest != nil { return }
        Task { await check() }
    }

    /// Reads the same source file AltStore/SideStore/SideHub read, so the app and the store always agree.
    /// Falls back to the GitHub Releases API if the source can't be reached.
    func check() async {
        checking = true
        lastError = nil
        defer { checking = false }
        var found = await fromSource()
        if found == nil { found = await fromReleases() }
        if let u = found {
            latest = u
            lastChecked = Date()
        } else {
            lastError = "Couldn't reach GitHub."
        }
    }

    private struct Source: Decodable {
        struct App: Decodable {
            struct Version: Decodable {
                var version: String; var buildVersion: String?; var date: String?
                var localizedDescription: String?; var downloadURL: String; var size: Int?; var minOSVersion: String?
            }
            var bundleIdentifier: String; var versions: [Version]
        }
        var apps: [App]
    }

    private func fromSource() async -> Update? {
        var req = URLRequest(url: URL(string: Self.sourceURL)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("TravelRadio/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let src = try? JSONDecoder().decode(Source.self, from: data),
              let app = src.apps.first(where: { $0.bundleIdentifier == Self.bundleID }) else { return nil }
        let os = UIDevice.current.systemVersion
        // Like AltStore: the newest version this iOS can run.
        guard let v = app.versions.first(where: { !Self.isNewer($0.minOSVersion ?? "0", than: os) }) else { return nil }
        return Update(version: v.version, build: v.buildVersion, notes: v.localizedDescription ?? "", ipaURL: v.downloadURL,
                      size: v.size, date: v.date, pageURL: "\(Self.repoURL.absoluteString)/releases/tag/v\(v.version)")
    }

    private struct Release: Decodable {
        struct Asset: Decodable { var name: String; var browser_download_url: String; var size: Int }
        var tag_name: String; var body: String?; var html_url: String; var published_at: String?; var assets: [Asset]
    }

    private func fromReleases() async -> Update? {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("TravelRadio/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let r = try? JSONDecoder().decode(Release.self, from: data),
              let ipa = r.assets.first(where: { $0.name.hasSuffix(".ipa") }) else { return nil }
        return Update(version: r.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV")), build: nil, notes: r.body ?? "",
                      ipaURL: ipa.browser_download_url, size: ipa.size, date: r.published_at.map { String($0.prefix(10)) }, pageURL: r.html_url)
    }

    // MARK: Before & after updating

    /// Saves favorites, places and settings to a file before handing off to an installer, just in case.
    func backupBeforeUpdate() {
        guard let data = Store.shared.exportData() else { return }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("TravelRadio-\(Self.currentVersion)-before-update.json")
        if (try? data.write(to: url, options: .atomic)) != nil { backupFile = url }
        if let l = latest, let d = try? JSONEncoder().encode(l) { UserDefaults.standard.set(d, forKey: "pendingUpdate") }
    }

    private func noteLaunchVersion() {
        let d = UserDefaults.standard
        let current = "\(Self.currentVersion) (\(Self.build))"
        defer { d.set(current, forKey: "lastLaunchVersion"); d.removeObject(forKey: "pendingUpdate") }
        guard let last = d.string(forKey: "lastLaunchVersion"), last != current else { return }
        let lastVersion = String(last.split(separator: " ").first ?? "")
        guard Self.isNewer(Self.currentVersion, than: lastVersion) || lastVersion == Self.currentVersion else { return }
        if let p = d.data(forKey: "pendingUpdate"), let u = try? JSONDecoder().decode(Update.self, from: p), u.version == Self.currentVersion {
            justUpdated = u
        } else {
            justUpdated = Update(version: Self.currentVersion, build: Self.build, notes: "", ipaURL: "", size: nil, date: nil,
                                 pageURL: "\(Self.repoURL.absoluteString)/releases/tag/v\(Self.currentVersion)")
            Task { if let u = await fromSource(), u.version == Self.currentVersion { justUpdated = u } }
        }
    }

    // MARK: Installers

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
        var runsInside: Bool { self == .sidehub || self == .livecontainer }

        /// What happens after tapping, so nobody is surprised by the installer's own prompt.
        var hint: String {
            switch self {
            case .sidehub:
                "SideHub downloads the update, installs it over this copy and reopens TravelRadio, with no questions. Your favorites, recordings and settings stay. (An older SideHub asks first: choose Replace.)"
            case .livecontainer:
                "LiveContainer switches to its own screen, downloads the update and asks what to do with the copy you have. Choose Replace to keep your favorites, recordings and settings. If it only says to restart, use Copy update link below, then in LiveContainer tap + and paste it."
            case .altstore, .sidestore:
                "\(rawValue) downloads, signs and installs the update over this copy. Your favorites, recordings and settings stay."
            }
        }

        private static let allowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=?+"))

        func installURL(ipa: String) -> URL? {
            URL(string: "\(scheme)://install?url=\(ipa.addingPercentEncoding(withAllowedCharacters: Self.allowed) ?? ipa)")
        }

        func sourceURL() -> URL? {
            URL(string: "\(scheme)://source?url=\(UpdateChecker.sourceURL.addingPercentEncoding(withAllowedCharacters: Self.allowed) ?? "")")
        }

        /// AltStore can open TravelRadio's page in its store, where the Update button lives.
        var storePageURL: URL? {
            self == .altstore ? URL(string: "altstore://viewapp?bundleid=\(UpdateChecker.bundleID)") : nil
        }
    }

    /// Best guess at which app installed this copy.
    /// LiveContainer-based hosts run apps from their own Documents/Applications folder;
    /// AltStore and SideStore stamp the Info.plist with ALTBundleIdentifier when they sign.
    static var installedVia: Installer? {
        let path = Bundle.main.bundlePath
        if path.contains("/Documents/Applications/") || ProcessInfo.processInfo.environment["LC_HOME_PATH"] != nil {
            return Installer.sidehub.installed ? .sidehub : .livecontainer
        }
        if Bundle.main.object(forInfoDictionaryKey: "ALTBundleIdentifier") != nil {
            if Installer.sidestore.installed && !Installer.altstore.installed { return .sidestore }
            if Installer.altstore.installed && !Installer.sidestore.installed { return .altstore }
            return Installer.sidestore.installed ? .sidestore : .altstore
        }
        return nil
    }

    /// Installers in the order to offer them: the one that installed us first, then any others on this device.
    static var orderedInstallers: [Installer] {
        let via = installedVia
        return Installer.allCases.sorted { a, b in
            if a == via { return true }
            if b == via { return false }
            return a.installed && !b.installed
        }
    }
}

#endif
