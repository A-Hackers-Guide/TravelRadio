import SwiftUI

/// Listening history: every station you played, by day, with how long and what songs.
struct HistoryView: View {
    @Environment(RadioPlayer.self) private var player
    @State private var log = ListeningLog.shared
    @State private var confirmClear = false

    var body: some View {
        List {
            if log.sessions.isEmpty {
                ContentUnavailableView("No listening yet", systemImage: "clock.arrow.circlepath",
                                       description: Text("Stations you play show up here by day, with how long you listened and the songs you heard."))
            }
            ForEach(log.byDay, id: \.day) { group in
                Section {
                    ForEach(group.sessions) { s in
                        HistoryRow(session: s)
                            .swipeActions {
                                Button("Delete", systemImage: "trash", role: .destructive) { log.delete([s.id]) }
                            }
                    }
                } header: {
                    HStack {
                        Text(Self.dayTitle(group.day))
                        Spacer()
                        Text("\(group.sessions.reduce(0) { $0 + $1.minutes }) min").monospacedDigit()
                    }
                }
            }
        }
        .navigationTitle("History")
        .toolbar {
            if !log.sessions.isEmpty {
                Button("Clear", role: .destructive) { confirmClear = true }
            }
        }
        .confirmationDialog("Clear your listening history?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) { log.clear() }
        }
    }
}

extension HistoryView {
    static func dayTitle(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(date: .complete, time: .omitted)
    }
}

struct HistoryRow: View {
    var session: ListeningLog.Session
    @Environment(RadioPlayer.self) private var player
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                StationArt(station: session.station, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.station.band == .online ? session.station.displayName : "\(session.station.callSign) · \(session.station.dialLabel)")
                        .font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text("\(session.start.formatted(date: .omitted, time: .shortened)) · \(session.minutes) min\(session.place.map { " · \($0)" } ?? "")")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if !session.songs.isEmpty {
                    Button { withAnimation { expanded.toggle() } } label: {
                        Label("\(session.songs.count)", systemImage: "music.note.list").font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(session.songs.count) songs heard")
                }
                Button { player.play(session.station) } label: { Image(systemName: "play.fill") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Play \(session.station.displayName) again")
                    .disabled(session.station.stream == nil)
            }
            if expanded {
                ForEach(session.songs, id: \.self) { s in
                    Text(s).font(.caption).foregroundStyle(.secondary).padding(.leading, 52)
                }
            }
        }
    }
}
