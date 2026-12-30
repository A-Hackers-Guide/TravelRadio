import SwiftUI

/// A car-radio style tuner: drag across the dial, seek between stations, auto-play when you land on one.
struct DialView: View {
    @Environment(Store.self) private var store
    @Environment(StationsModel.self) private var model
    @Environment(RadioPlayer.self) private var player
    @State private var am = false
    @State private var position: Int?
    @State private var autoPlay = true
    @State private var settleTask: Task<Void, Never>?
    @State private var userTuned = false

    private var steps: [Double] {
        am ? stride(from: 530.0, through: 1700.0, by: 10).map { $0 }
           : stride(from: 87.7, through: 107.95, by: 0.2).map { ($0 * 10).rounded() / 10 }
    }

    private var bandStations: [Station] {
        model.stations.filter { am ? $0.band == .am : $0.band.isFMFamily }
    }

    private var current: Double { steps[min(max(position ?? 0, 0), steps.count - 1)] }

    private var stationsHere: [Station] {
        bandStations.filter { abs($0.frequency - current) < (am ? 1 : 0.05) }
            .sorted { $0.signalQuality > $1.signalQuality || ($0.signalQuality == $1.signalQuality && $0.distanceKm < $1.distanceKm) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackground(color: am ? .teal : .orange).opacity(0.55)
                VStack(spacing: 20) {
                    Picker("Band", selection: $am) {
                        Text("FM").tag(false)
                        Text("AM").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 180)

                    readout
                    tuner
                    controls
                    stationCards
                    Spacer(minLength: 0)
                }
                .padding()
            }
            .navigationTitle("Dial")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Toggle(isOn: $autoPlay) { Image(systemName: autoPlay ? "play.circle.fill" : "play.circle") }
                        .toggleStyle(.button)
                        .accessibilityLabel("Auto-play when tuned")
                }
            }
            .onAppear { if position == nil { position = initialIndex() } }
            .onChange(of: am) { _, _ in userTuned = false; position = initialIndex() }
            .simultaneousGesture(DragGesture(minimumDistance: 5).onChanged { _ in userTuned = true })
            .onChange(of: position) { _, _ in
                settleTask?.cancel()
                guard autoPlay, userTuned else { return }
                settleTask = Task {
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    guard !Task.isCancelled, let st = stationsHere.first(where: { $0.stream != nil }), player.station?.id != st.id else { return }
                    player.play(st)
                }
            }
            .sensoryFeedback(.selection, trigger: position)
        }
    }

    private func initialIndex() -> Int {
        if let p = player.station, p.band.isAM == am, let i = steps.firstIndex(where: { abs($0 - p.frequency) < (am ? 1 : 0.05) }) { return i }
        if let best = bandStations.filter({ $0.stream != nil }).max(by: { $0.signalQuality < $1.signalQuality }),
           let i = steps.firstIndex(where: { abs($0 - best.frequency) < (am ? 1 : 0.05) }) { return i }
        return steps.count / 2
    }

    private var readout: some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(am ? String(format: "%.0f", current) : String(format: "%.1f", current))
                    .font(.system(size: 76, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: current))
                    .animation(.snappy, value: current)
                Text(am ? "AM" : "FM").font(.title.weight(.bold)).foregroundStyle(.secondary)
            }
            if let st = stationsHere.first {
                HStack(spacing: 6) {
                    SignalBars(bars: st.signalBars, tint: st.band.color)
                    Text(st.callSign).font(.headline)
                    if let n = st.friendlyName { Text(n).foregroundStyle(.secondary).lineLimit(1) }
                }
            } else {
                Text("Static — no local station here").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .liquidGlass(.regular, in: .rect(cornerRadius: 30))
    }

    private var tuner: some View {
        GeometryReader { geo in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(steps.indices, id: \.self) { i in
                        tick(i).frame(width: 16)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, geo.size.width / 2 - 8, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $position, anchor: .center)
            .overlay {
                Capsule().fill(.red).frame(width: 3, height: 96).shadow(color: .red, radius: 6)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: 110)
        .liquidGlass(.regular.interactive(), in: .rect(cornerRadius: 22))
    }

    private func tick(_ i: Int) -> some View {
        let f = steps[i]
        let major = am ? Int(f) % 100 == 0 : abs((f * 10).truncatingRemainder(dividingBy: 20) - 1) < 0.01 // odd whole numbers
        let st = bandStations.first { abs($0.frequency - f) < (am ? 1 : 0.05) }
        return VStack(spacing: 4) {
            Circle()
                .fill(st.map { $0.stream != nil ? $0.band.color : Color.secondary } ?? .clear)
                .frame(width: 7, height: 7)
                .opacity(st.map { 0.35 + 0.65 * $0.signalQuality } ?? 0)
            Rectangle().fill(.primary.opacity(major ? 0.9 : 0.35)).frame(width: major ? 2 : 1, height: major ? 34 : 18)
            Text(major ? (am ? String(format: "%.0f", f) : String(format: "%.0f", f)) : " ")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .fixedSize()
        }
        .frame(maxHeight: .infinity)
    }

    private var controls: some View {
        GlassGroup(spacing: 18) {
            HStack(spacing: 18) {
                Button { seek(-1) } label: { Image(systemName: "backward.end.alt.fill").font(.title2).frame(width: 54, height: 54) }
                    .buttonStyle(.liquidGlass).buttonBorderShape(.circle)
                Button {
                    if let st = stationsHere.first(where: { $0.stream != nil }) {
                        if player.station?.id == st.id { player.togglePlayPause() } else { player.play(st) }
                    }
                } label: {
                    Image(systemName: player.isPlaying && stationsHere.contains { $0.id == player.station?.id } ? "pause.fill" : "play.fill")
                        .font(.largeTitle).frame(width: 76, height: 76)
                }
                .buttonStyle(.liquidGlassProminent).buttonBorderShape(.circle)
                .disabled(!stationsHere.contains { $0.stream != nil })
                Button { seek(1) } label: { Image(systemName: "forward.end.alt.fill").font(.title2).frame(width: 54, height: 54) }
                    .buttonStyle(.liquidGlass).buttonBorderShape(.circle)
            }
        }
    }

    @ViewBuilder private var stationCards: some View {
        if stationsHere.count > 0 {
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(stationsHere) { st in
                        NavigationLink(value: st) { StationRow(station: st) }
                            .buttonStyle(.plain)
                            .padding(12)
                            .liquidGlass(.regular, in: .rect(cornerRadius: 20))
                    }
                }
            }
            .navigationDestination(for: Station.self) { StationDetailView(station: $0) }
        }
    }

    /// Seek like a car radio: jump to the next frequency that has a receivable station.
    private func seek(_ dir: Int) {
        userTuned = true
        guard let p = position else { return }
        var i = p + dir
        while i >= 0 && i < steps.count {
            let f = steps[i]
            if bandStations.contains(where: { abs($0.frequency - f) < (am ? 1 : 0.05) && ($0.signalBars > 0 || $0.stream != nil) }) {
                withAnimation(.snappy) { position = i }
                return
            }
            i += dir
        }
        // wrap around
        withAnimation(.snappy) { position = dir > 0 ? 0 : steps.count - 1 }
    }
}
