import Foundation

/// Facts about this build that every platform shares.
enum AppInfo {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1" }
    static var versionString: String { "\(version) (\(build))" }

    static let supportURL = URL(string: "https://a-hackers-guide.github.io/apps/travelradio/")!
    static let privacyURL = URL(string: "https://a-hackers-guide.github.io/apps/travelradio/privacy.html")!

    /// True in the App Store build, false in the sideload build.
    static var isStoreBuild: Bool {
        #if APPSTORE
        true
        #else
        false
        #endif
    }
}

/// What media the build may use from third parties (see STORE.md for the reasons).
enum MediaPolicy {
    /// Music-video previews from the iTunes Search API, re-cut into lock screen art or played
    /// behind Now Playing. Only the sideload build does this; the App Store build shows still
    /// album art (with an Apple Music link) instead.
    static var musicVideos: Bool { !AppInfo.isStoreBuild }

    /// TuneIn's and iHeartRadio's undocumented web APIs (extra streams and HD2/HD3 channels).
    /// Their terms don't allow use without a partner agreement, so only the sideload build
    /// calls them; the App Store build uses the open Radio Browser directory and the stations'
    /// own stream providers.
    static var privateDirectoryAPIs: Bool { !AppInfo.isStoreBuild }
}
