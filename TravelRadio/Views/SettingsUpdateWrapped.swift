import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(Store.self) private var store
    @Environment(StationsModel.self) private var model
    #if !APPSTORE
    @Environment(UpdateChecker.self) private var updates
    #endif
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var showUpdate = false
    @State private var exporting = false
    @State private var importing = false
    @State private var importResult: String?

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Form {
                Section("Finding stations") {
                    VStack(alignment: .leading) {
                        Text("Search radius: \(store.settings.units.format(km: store.settings.radiusKm))")
                        Slider(value: $store.settings.radiusKm, in: 30...300, step: 10)
                    }
                    Toggle("Low-power FM stations", isOn: $store.settings.includeLowPower)
                    Toggle("FM translators", isOn: $store.settings.includeTranslators)
                    Toggle("Online stations from the area", isOn: $store.settings.showOnlineNearby)
                    Button("Reload with these settings") { model.refresh(settings: store.settings); dismiss() }
                }
                Section {
                    Toggle("Refresh as I travel", isOn: $store.settings.autoRefresh)
                    if store.settings.autoRefresh {
                        VStack(alignment: .leading) {
                            Text("Every \(store.settings.units.format(km: store.settings.autoRefreshKm)) driven")
                            Slider(value: $store.settings.autoRefreshKm, in: 5...100, step: 5)
                        }
                    }
                    Toggle("Resume last station on launch", isOn: $store.settings.autoPlayLast)
                    #if os(iOS) && !targetEnvironment(macCatalyst)
                    Toggle("Live Activity on the Lock Screen", isOn: $store.settings.liveActivity)
                    #endif
                } header: { Text("Road trip") } footer: {
                    Text("While you drive, distances, directions and signal estimates update live, and the station list reloads when you've moved far enough.")
                }
                Section {
                    if MediaPolicy.musicVideos {
                        Toggle("Music videos on Now Playing & lock screen", isOn: $store.settings.showVideos)
                        if store.settings.showVideos { Toggle("Play video sound", isOn: $store.settings.videoSound) }
                    } else {
                        Toggle("Animated lock screen art", isOn: $store.settings.showVideos)
                    }
                    Toggle("Album art & animations", isOn: $store.settings.albumArt)
                } header: { Text("Songs") } footer: {
                    Text(MediaPolicy.musicVideos
                         ? "When a station sends the song title, TravelRadio looks up the album art, a music-video preview and links for Apple Music, Spotify and more. The lock screen shows the album art."
                         : "When a station sends the song title, TravelRadio looks up the album art and a link to the song in Apple Music. The lock screen shows the album art with a slow zoom.")
                }
                Section {
                    Picker("Filter mode", selection: $store.settings.filterLevel) {
                        ForEach(FilterLevel.allCases) { Text($0.title).tag($0) }
                    }
                    Text(store.settings.filterLevel.detail).font(.caption).foregroundStyle(.secondary)
                } header: { Text("Family filter") } footer: {
                    Text("Filters song titles, station names and stream text. Strict levels mute songs Apple marks explicit until the next song. Radio audio itself can't be bleeped word-by-word.")
                }
                Section("Display") {
                    Picker("Units", selection: $store.settings.units) {
                        Text("Miles").tag(Units.miles)
                        Text("Kilometers").tag(Units.kilometers)
                    }
                    Picker("Accent", selection: $store.settings.accent) {
                        ForEach(["orange", "red", "pink", "purple", "indigo", "blue", "teal", "green"], id: \.self) { c in
                            Label(c.capitalized, systemImage: "circle.fill").tag(c)
                                .foregroundStyle(AppSettings(accent: c).accentColor)
                        }
                    }
                }
                #if APPSTORE
                Section("About this app") {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(AppInfo.versionString).foregroundStyle(.secondary)
                    }
                }
                #else
                Section {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text("\(UpdateChecker.currentVersion) (\(UpdateChecker.build))").foregroundStyle(.secondary)
                    }
                    Toggle("Check GitHub for updates", isOn: $store.settings.checkUpdates)
                    Button {
                        Task { await updates.check(); if updates.updateAvailable { showUpdate = true } }
                    } label: {
                        HStack {
                            Text(updates.checking ? "Checking…" : "Check now")
                            Spacer()
                            if updates.updateAvailable { Text("v\(updates.latestVersion ?? "") available").foregroundStyle(.green) }
                            else if updates.latest != nil { Text("Up to date").foregroundStyle(.secondary) }
                            else if let e = updates.lastError { Text(e).foregroundStyle(.red).font(.caption) }
                        }
                    }
                    if updates.updateAvailable { Button("See what's new") { showUpdate = true } }
                } header: { Text("Updates") }
                Section {
                    ForEach(UpdateChecker.Installer.allCases) { inst in
                        Button {
                            if let u = inst.sourceURL() { openURL(u) }
                        } label: {
                            Label("Add source to \(inst.rawValue)", systemImage: inst.icon)
                        }
                    }
                    Button {
                        UIPasteboard.general.string = UpdateChecker.sourceURL
                    } label: { Label("Copy source URL", systemImage: "doc.on.doc") }
                } header: { Text("Sideloading") } footer: {
                    Text("With the TravelRadio source added, AltStore and SideStore list new versions in their Updates tab, and SideHub shows them under Sources. TravelRadio also checks by itself and offers a one-tap update.")
                }
                #endif
                Section("Your data") {
                    Button { exporting = true } label: { Label("Export favorites & settings", systemImage: "square.and.arrow.up") }
                    Button { importing = true } label: { Label("Import backup", systemImage: "square.and.arrow.down") }
                    if let importResult { Text(importResult).font(.caption).foregroundStyle(.secondary) }
                    Button("Reset listening stats", role: .destructive) { ListeningStats.shared.reset() }
                }
                Section("About") {
                    Link(destination: AppInfo.supportURL) { Label("Help & support", systemImage: "questionmark.circle") }
                    Link(destination: AppInfo.privacyURL) { Label("Privacy policy", systemImage: "hand.raised") }
                    #if !APPSTORE
                    Link(destination: UpdateChecker.repoURL) { Label("TravelRadio on GitHub", systemImage: "chevron.left.forwardslash.chevron.right") }
                    #endif
                    Text("Station facts come from the FCC's public CDBS database. Stream links come from the community directory at radio-browser.info. Reception ranges are estimates from each station's class, power and antenna height.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            #if !APPSTORE
            .sheet(isPresented: $showUpdate) { UpdateView() }
            #endif
            .fileExporter(isPresented: $exporting, document: BackupDocument(data: store.exportData() ?? Data()),
                          contentType: .json, defaultFilename: "TravelRadio-backup") { _ in }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                guard case .success(let url) = result else { return }
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                if let d = try? Data(contentsOf: url), store.importData(d) { importResult = "Imported \(store.favorites.count) favorites." }
                else { importResult = "That file isn't a TravelRadio backup." }
            }
        }
    }
}

struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

#if !APPSTORE
struct UpdateView: View {
    @Environment(UpdateChecker.self) private var updates
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var showOthers = false

    private var installers: [UpdateChecker.Installer] { UpdateChecker.orderedInstallers }
    private var primary: UpdateChecker.Installer? {
        UpdateChecker.installedVia ?? installers.first { $0.installed }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Image(systemName: "arrow.down.app.fill").font(.system(size: 52)).foregroundStyle(.tint)
                            .symbolEffect(.bounce, options: .repeat(2))
                        VStack(alignment: .leading) {
                            Text("TravelRadio \(updates.latestVersion ?? "")").font(.title2.weight(.bold))
                            Text(subtitle).foregroundStyle(.secondary).font(.subheadline)
                        }
                    }
                    if let notes = updates.latest?.notes, !notes.isEmpty {
                        Text(LocalizedStringKey(notes)).font(.subheadline)
                            .padding()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .liquidGlass(.regular, in: .rect(cornerRadius: 18))
                    }
                    if let ipa = updates.ipaURL {
                        if let p = primary {
                            Button { install(p, ipa) } label: {
                                Label("Update with \(p.rawValue)", systemImage: p.icon)
                                    .font(.headline).padding(.vertical, 8).frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.liquidGlassProminent)
                            Text(p.hint).font(.caption).foregroundStyle(.secondary)
                            if UpdateChecker.installedVia == p {
                                Label("You installed TravelRadio with \(p.rawValue).", systemImage: "checkmark.seal")
                                    .font(.caption).foregroundStyle(.green)
                            }
                            if let page = p.storePageURL {
                                Button("Open TravelRadio in \(p.rawValue) instead") { updates.backupBeforeUpdate(); openURL(page) }
                                    .font(.footnote)
                            }
                        }
                        DisclosureGroup("Other ways to install", isExpanded: $showOthers) {
                            GlassGroup {
                                VStack(spacing: 10) {
                                    ForEach(installers.filter { $0 != primary }) { inst in
                                        Button { install(inst, ipa) } label: {
                                            HStack {
                                                Label(inst.rawValue, systemImage: inst.icon)
                                                Spacer()
                                                Text(inst.installed ? "Installed" : "Not on this device").font(.caption).foregroundStyle(.secondary)
                                            }
                                            .padding(.vertical, 6).frame(maxWidth: .infinity)
                                        }
                                        .buttonStyle(.liquidGlass)
                                        .disabled(!inst.installed)
                                    }
                                    Button {
                                        updates.backupBeforeUpdate()
                                        UIPasteboard.general.string = ipa
                                    } label: {
                                        Label("Copy update link", systemImage: "doc.on.doc").padding(.vertical, 6).frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.liquidGlass)
                                    Button { if let u = URL(string: ipa) { openURL(u) } } label: {
                                        Label("Download the IPA in Safari", systemImage: "safari").padding(.vertical, 6).frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(.liquidGlass)
                                }
                                .padding(.top, 8)
                            }
                        }
                        .onAppear { if primary == nil { showOthers = true } }
                    }
                    if let file = updates.backupFile {
                        Label("Backup saved: Files › TravelRadio › Backups › \(file.lastPathComponent)", systemImage: "externaldrive.badge.checkmark")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let u = updates.latest, let url = URL(string: u.pageURL) {
                        Link("View release on GitHub", destination: url).font(.footnote)
                    }
                }
                .padding()
            }
            .navigationTitle("Update available")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Later") { updates.dismissedVersion = updates.latestVersion; dismiss() }
                }
            }
        }
    }

    private var subtitle: String {
        var parts = ["You have \(UpdateChecker.currentVersion)"]
        if let s = updates.latest?.size, s > 0 { parts.append(ByteCountFormatter.string(fromByteCount: Int64(s), countStyle: .file)) }
        return parts.joined(separator: " · ")
    }

    private func install(_ inst: UpdateChecker.Installer, _ ipa: String) {
        updates.backupBeforeUpdate()
        if let u = inst.installURL(ipa: ipa) { openURL(u) }
    }
}

/// Shown once, the first time a new version opens.
struct WhatsNewView: View {
    let update: UpdateChecker.Update
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "sparkles").font(.system(size: 56)).foregroundStyle(.tint)
                .symbolEffect(.bounce, options: .repeat(2))
            Text("Updated to \(update.version)").font(.largeTitle.weight(.bold))
            if !update.notes.isEmpty {
                ScrollView {
                    Text(LocalizedStringKey(update.notes)).font(.body)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
                .liquidGlass(.regular, in: .rect(cornerRadius: 20))
            } else if let url = URL(string: update.pageURL) {
                Link("Read what's new on GitHub", destination: url)
            }
            Text("Your favorites, recordings and settings came with you.").font(.footnote).foregroundStyle(.secondary)
            Button { dismiss() } label: { Text("Continue").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6) }
                .buttonStyle(.liquidGlassProminent)
        }
        .padding(24)
        .presentationDetents([.large])
    }
}

#endif

/// A swipeable, animated year-in-review of your radio listening.
struct WrappedView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    @State private var appear = false
    private let stats = ListeningStats.shared
    private let year = Calendar.current.component(.year, from: Date())

    var body: some View {
        let top = stats.topStations(year: year)
        let total = stats.totalSeconds(year: year)
        ZStack {
            AuroraBackground(color: [Color.pink, .orange, .purple, .teal, .blue, .green][page % 6])
                .animation(.easeInOut(duration: 0.8), value: page)
            TabView(selection: $page) {
                card(0) {
                    Text("\(String(year))").font(.system(size: 90, weight: .black, design: .rounded))
                    Text("Your year on the radio").font(.title.weight(.bold))
                    Text(total > 0 ? "Swipe to see it →" : "Start listening and your Wrapped fills in.").foregroundStyle(.white.opacity(0.8))
                }
                card(1) {
                    Text("You listened for").font(.title2)
                    Text(Self.duration(total)).font(.system(size: 64, weight: .black, design: .rounded))
                        .contentTransition(.numericText())
                    Text("across \(top.count) station\(top.count == 1 ? "" : "s")").font(.title3)
                }
                card(2) {
                    Text("Your top stations").font(.title.weight(.bold))
                    ForEach(Array(top.prefix(5).enumerated()), id: \.offset) { i, e in
                        HStack {
                            Text("\(i + 1)").font(.title.weight(.black)).frame(width: 36)
                            VStack(alignment: .leading) {
                                Text(e.name).font(.headline).lineLimit(1)
                                Text("\(e.dial) · \(e.city)").font(.caption).opacity(0.8)
                            }
                            Spacer()
                            Text(Self.duration(e.seconds)).font(.caption.weight(.bold))
                        }
                        .padding(10)
                        .liquidGlass(.regular, in: .rect(cornerRadius: 14))
                        .offset(x: appear ? 0 : 300)
                        .animation(.spring.delay(Double(i) * 0.12), value: appear)
                    }
                }
                card(3) {
                    Text("Your sound").font(.title.weight(.bold))
                    let g = stats.topGenres(year: year)
                    ForEach(Array(g.prefix(4).enumerated()), id: \.offset) { i, pair in
                        let frac = total > 0 ? pair.1 / total : 0
                        VStack(alignment: .leading) {
                            Text(pair.0).font(.headline)
                            GeometryReader { geo in
                                Capsule().fill(.white.opacity(0.9)).frame(width: geo.size.width * (appear ? frac : 0))
                                    .animation(.spring.delay(Double(i) * 0.15), value: appear)
                            }
                            .frame(height: 10)
                            Text("\(Int(frac * 100))%").font(.caption)
                        }
                    }
                }
                card(4) {
                    Text("Songs on repeat").font(.title.weight(.bold))
                    let songs = stats.topSongs(year: year)
                    if songs.isEmpty { Text("No song titles yet. Many stations send them while you listen.") }
                    ForEach(Array(songs.prefix(5).enumerated()), id: \.offset) { i, s in
                        HStack { Text("\(i + 1).").bold(); Text(s.0).lineLimit(1); Spacer(); Text("×\(s.1)") }
                    }
                }
                card(5) {
                    Text("On the road").font(.title.weight(.bold))
                    let places = stats.places(year: year)
                    Text("\(places.count)").font(.system(size: 80, weight: .black, design: .rounded))
                    Text("place\(places.count == 1 ? "" : "s") you listened from").font(.title3)
                    Text(places.prefix(6).joined(separator: " · ")).font(.caption).multilineTextAlignment(.center)
                    if let h = stats.peakHour(year: year) {
                        Text("Peak hour: \(Self.hour(h))").font(.headline).padding(.top)
                    }
                    Text("Longest streak: \(stats.streakDays(year: year)) days").font(.headline)
                }
                card(6) {
                    Image(systemName: "radio.fill").font(.system(size: 70)).symbolEffect(.bounce, value: appear)
                    Text("Thanks for listening").font(.largeTitle.weight(.black))
                    ShareLink(item: shareSummary(top: top, total: total)) {
                        Label("Share my Wrapped", systemImage: "square.and.arrow.up").padding(.horizontal).padding(.vertical, 8)
                    }
                    .buttonStyle(.liquidGlassProminent)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .foregroundStyle(.white)
            .overlay(alignment: .topTrailing) {
                Button { dismiss() } label: { Image(systemName: "xmark").padding(10) }
                    .buttonStyle(.liquidGlass).buttonBorderShape(.circle).padding()
            }
        }
        .onAppear { withAnimation { appear = true } }
        .onChange(of: page) { _, _ in appear = false; withAnimation(.spring) { appear = true } }
    }

    private func card<C: View>(_ tag: Int, @ViewBuilder content: () -> C) -> some View {
        VStack(spacing: 14) { content() }
            .padding(28)
            .frame(maxWidth: 500)
            .scaleEffect(appear ? 1 : 0.92)
            .opacity(appear ? 1 : 0.4)
            .tag(tag)
    }

    private func shareSummary(top: [ListeningStats.Entry], total: Double) -> String {
        var s = "📻 My \(year) TravelRadio Wrapped\n\(Self.duration(total)) of radio\n"
        for (i, e) in top.prefix(5).enumerated() { s += "\(i + 1). \(e.name) (\(e.dial))\n" }
        return s
    }

    static func duration(_ s: Double) -> String {
        let h = Int(s) / 3600, m = (Int(s) % 3600) / 60
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m) min"
    }

    static func hour(_ h: Int) -> String {
        let f = DateFormatter(); f.dateFormat = "h a"
        return f.string(from: Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date())!)
    }
}
