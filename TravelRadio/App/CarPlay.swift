#if canImport(CarPlay) && os(iOS) && !targetEnvironment(macCatalyst)
import CarPlay
import UIKit

/// CarPlay audio app: Nearby / Favorites / Recents / Generated, then the system Now Playing screen.
/// Needs the com.apple.developer.carplay-audio entitlement in the signing profile.
@MainActor
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate, CPTabBarTemplateDelegate {
    private var interface: CPInterfaceController?
    private var tabBar: CPTabBarTemplate?
    private var refreshTimer: Timer?
    private var artCache: [String: UIImage] = [:]

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect interfaceController: CPInterfaceController) {
        interface = interfaceController
        let tabs = CPTabBarTemplate(templates: makeTemplates())
        tabs.delegate = self
        tabBar = tabs
        interfaceController.setRootTemplate(tabs, animated: false, completion: nil)
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        if StationsModel.shared.stations.isEmpty { StationsModel.shared.refresh(settings: Store.shared.settings) }
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        refreshTimer?.invalidate()
        interface = nil
        tabBar = nil
    }

    nonisolated func tabBarTemplate(_ tabBarTemplate: CPTabBarTemplate, didSelect selectedTemplate: CPTemplate) {
        Task { @MainActor in self.refresh() }
    }

    private func refresh() {
        guard let tabBar else { return }
        tabBar.updateTemplates(makeTemplates())
    }

    private var limit: Int { min(CPListTemplate.maximumItemCount, 60) }

    private func makeTemplates() -> [CPTemplate] {
        let model = StationsModel.shared
        let store = Store.shared
        let nearby = model.stations.filter { $0.stream != nil }.sorted { $0.distanceKm < $1.distanceKm }
        let nearbyT = CPListTemplate(title: "Nearby", sections: [CPListSection(items: nearby.prefix(limit).map(item))])
        nearbyT.tabImage = UIImage(systemName: "antenna.radiowaves.left.and.right")
        nearbyT.emptyViewTitleVariants = [model.loading ? "Finding stations…" : "No stations with streams yet"]

        let favT = CPListTemplate(title: "Favorites", sections: [CPListSection(items: store.favorites.prefix(limit).map(item))])
        favT.tabImage = UIImage(systemName: "star.fill")
        favT.emptyViewTitleVariants = ["Star stations on your iPhone"]

        let recT = CPListTemplate(title: "Recents", sections: [CPListSection(items: store.recents.prefix(limit).map(item))])
        recT.tabImage = UIImage(systemName: "clock")

        // Road Trip lineup (planned on the iPhone), one row per leg.
        let legs = RoutePlanner.shared.trip?.legs ?? []
        let tripItems = legs.filter { $0.station.stream != nil }.prefix(limit).map { leg -> CPListItem in
            let i = item(leg.station)
            i.setDetailText("\(RoutePlannerView.clock(leg.fromMinutes))–\(RoutePlannerView.clock(leg.toMinutes)) · \(leg.station.genreGuess ?? leg.station.city.capitalized)")
            return i
        }
        let tripT = CPListTemplate(title: "Road Trip", sections: [CPListSection(items: Array(tripItems))])
        tripT.tabImage = UIImage(systemName: "car.rear.road.lane.dashed")
        tripT.emptyViewTitleVariants = ["Plan a road trip on your iPhone"]
        #if !APPSTORE
        let genItems = GeneratorEngine.shared.profiles.map { p -> CPListItem in
            let i = CPListItem(text: p.name, detailText: "Styled after \(p.station.callSign)", image: UIImage(systemName: "wand.and.sparkles"))
            i.handler = { [weak self] _, done in
                Task { @MainActor in
                    _ = GeneratedStationPlayer.shared.run(p, offlineOnly: false)
                    self?.showNowPlaying()
                    done()
                }
            }
            return i
        }
        let genT = CPListTemplate(title: "Studio", sections: [CPListSection(items: genItems)])
        genT.tabImage = UIImage(systemName: "wand.and.sparkles")
        genT.emptyViewTitleVariants = ["Make a generated station in the Studio tab"]
        return [nearbyT, favT, tripT, recT, genT]
        #else
        return [nearbyT, favT, tripT, recT]
        #endif
    }

    private func item(_ st: Station) -> CPListItem {
        var detail = st.friendlyName ?? st.city
        detail += " · " + Store.shared.settings.units.format(km: st.distanceKm)
        let i = CPListItem(text: "\(st.dialLabel)  \(st.callSign)", detailText: detail, image: art(for: st))
        i.isPlaying = RadioPlayer.shared.station?.id == st.id
        i.playingIndicatorLocation = .trailing
        i.handler = { [weak self] _, done in
            Task { @MainActor in
                RadioPlayer.shared.play(st)
                self?.showNowPlaying()
                done()
            }
        }
        return i
    }

    private func showNowPlaying() {
        guard let interface else { return }
        let np = CPNowPlayingTemplate.shared
        if interface.topTemplate !== np { interface.pushTemplate(np, animated: true, completion: nil) }
    }

    /// Dial-number tiles in the band color.
    private func art(for st: Station) -> UIImage {
        let key = "\(st.band.rawValue)-\(st.dialLabel)"
        if let c = artCache[key] { return c }
        let size = CGSize(width: 90, height: 90)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor(st.band.color).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 18).fill()
            let num = st.band == .online ? "♫" : st.frequencyNumber
            let p = NSMutableParagraphStyle(); p.alignment = .center
            let a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: num.count > 4 ? 24 : 30, weight: .heavy), .foregroundColor: UIColor.white, .paragraphStyle: p]
            (num as NSString).draw(in: CGRect(x: 0, y: 22, width: 90, height: 36), withAttributes: a)
            let b: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 14, weight: .bold), .foregroundColor: UIColor.white.withAlphaComponent(0.85), .paragraphStyle: p]
            (st.band.shortLabel as NSString).draw(in: CGRect(x: 0, y: 58, width: 90, height: 20), withAttributes: b)
        }
        artCache[key] = img
        return img
    }
}
#endif
