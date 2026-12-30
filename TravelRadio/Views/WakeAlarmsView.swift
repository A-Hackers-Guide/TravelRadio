import SwiftUI

struct WakeAlarmsView: View {
    @Environment(WakeAlarms.self) private var alarms
    @State private var adding = false

    var body: some View {
        List {
            if alarms.alarms.isEmpty {
                ContentUnavailableView {
                    Label("No wake-up alarms", systemImage: "alarm")
                } description: {
                    Text("Set a real alarm that rings even in Silent mode, then tap Play radio to wake up to your station.")
                } actions: {
                    Button("Add alarm") { adding = true }.buttonStyle(.liquidGlassProminent)
                }
            }
            ForEach(alarms.alarms) { a in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.timeText).font(.system(size: 40, weight: .light, design: .rounded)).monospacedDigit()
                        Text("\(a.stationName) · \(a.repeatText)").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("On", isOn: Binding(get: { a.enabled }, set: { on in Task { await alarms.setEnabled(a, on) } }))
                        .labelsHidden()
                }
                .opacity(a.enabled ? 1 : 0.5)
                .swipeActions { Button("Delete", role: .destructive) { alarms.delete(a) } }
            }
            if let e = alarms.lastError {
                Section { Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.footnote) }
            }
        }
        .navigationTitle("Wake to Radio")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { adding = true } label: { Image(systemName: "plus") }.accessibilityLabel("Add alarm")
            }
        }
        .sheet(isPresented: $adding) { NewWakeAlarmView() }
    }
}

struct NewWakeAlarmView: View {
    @Environment(WakeAlarms.self) private var alarms
    @Environment(\.dismiss) private var dismiss
    @State private var time = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var days: Set<Int> = Set(2...6)
    @State private var stationID: String = ""
    private let stations = StationDirectory.all()

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel).labelsHidden().frame(maxWidth: .infinity)
                Section("Repeat") {
                    HStack {
                        ForEach(1...7, id: \.self) { d in
                            let on = days.contains(d)
                            Button(String(Calendar.current.veryShortWeekdaySymbols[d - 1])) {
                                if on { days.remove(d) } else { days.insert(d) }
                            }
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 34, height: 34)
                            .background(on ? Color.accentColor : Color.secondary.opacity(0.15), in: .circle)
                            .foregroundStyle(on ? .white : .primary)
                            .buttonStyle(.plain)
                            .frame(maxWidth: .infinity)
                        }
                    }
                    Text(days.isEmpty ? "Rings once" : "Repeats on the days you picked").font(.caption).foregroundStyle(.secondary)
                }
                Section("Station") {
                    if stations.isEmpty {
                        Text("Play or favorite a station first.").foregroundStyle(.secondary)
                    } else {
                        Picker("Station", selection: $stationID) {
                            ForEach(stations.prefix(60)) { st in
                                Text(st.band == .online ? st.displayName : "\(st.dialLabel) · \(st.displayName)").tag(st.id)
                            }
                        }
                        .pickerStyle(.navigationLink)
                    }
                }
            }
            .navigationTitle("New Alarm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let st = stations.first(where: { $0.id == stationID }) else { return }
                        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
                        let a = WakeAlarms.WakeAlarm(hour: c.hour ?? 7, minute: c.minute ?? 0, weekdays: days.sorted(),
                                                     stationID: st.id, stationName: st.displayName)
                        Task { await alarms.add(a); dismiss() }
                    }
                    .disabled(stationID.isEmpty)
                }
            }
            .onAppear {
                if stationID.isEmpty {
                    stationID = (Store.shared.lastPlayedID.flatMap { id in stations.first { $0.id == id } } ?? stations.first)?.id ?? ""
                }
            }
        }
    }
}
