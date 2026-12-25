import PlayerCore
import SwiftUI

struct ScheduleView: View {
    @ObservedObject var model: PlayerModel

    var body: some View {
        Form {
            Section("Wyłącznik czasowy") {
                HStack {
                    Text(sleepText)
                    Spacer()
                    ForEach([15, 30, 60, 90], id: \.self) { minutes in
                        Button("\(minutes) min") { model.sleep(after: Double(minutes * 60)) }
                    }
                    Button("Wyłącz") { model.sleep(after: nil) }.disabled(model.sleepAt == nil)
                }
                Toggle("Zatrzymaj po bieżącym utworze", isOn: $model.stopAfterCurrent)
            }
            Section("Harmonogram i budzik") {
                if model.library.alarms.isEmpty { Text("Brak zadań.").foregroundStyle(.secondary) }
                ForEach($model.library.alarms) { $alarm in row($alarm) }
                Button("Dodaj zadanie") {
                    model.library.alarms.append(Alarm(hour: 7, minute: 0, action: .playlist, target: model.playlist.id))
                }
                Text("Zadania działają, gdy program jest uruchomiony, a komputer nie śpi.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 640, height: 480)
    }

    private var sleepText: String {
        guard let end = model.sleepAt else { return String(localized: "Wyłączony") }
        return String(localized: "Zatrzymam o \(end.formatted(date: .omitted, time: .shortened))")
    }

    private func row(_ alarm: Binding<Alarm>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle("", isOn: alarm.enabled).labelsHidden()
                DatePicker("", selection: time(alarm), displayedComponents: .hourAndMinute).labelsHidden().fixedSize()
                Picker("", selection: alarm.action) {
                    Text("Włącz playlistę").tag(Alarm.Action.playlist)
                    Text("Włącz stację").tag(Alarm.Action.station)
                    Text("Zatrzymaj").tag(Alarm.Action.stop)
                    Text("Zamknij program").tag(Alarm.Action.quit)
                }.labelsHidden().fixedSize()
                target(alarm)
                Spacer()
                Button { model.library.alarms.removeAll { $0.id == alarm.wrappedValue.id } } label: { Image(systemName: "trash") }
                    .help("Usuń zadanie")
            }
            HStack(spacing: 4) {
                ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { day in
                    Toggle(Calendar.current.shortWeekdaySymbols[day - 1], isOn: Binding(
                        get: { alarm.wrappedValue.weekdays.contains(day) },
                        set: { on in
                            if on { alarm.wrappedValue.weekdays.insert(day) } else { alarm.wrappedValue.weekdays.remove(day) }
                        }))
                    .toggleStyle(.button).controlSize(.small)
                }
                if alarm.wrappedValue.weekdays.isEmpty { Text("jeden raz").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                if [.playlist, .station].contains(alarm.wrappedValue.action) {
                    Toggle("Stopniowo", isOn: alarm.fadeIn).toggleStyle(.checkbox)
                }
                if alarm.wrappedValue.action == .station { Toggle("Nagrywaj", isOn: alarm.record).toggleStyle(.checkbox) }
            }
        }
    }

    @ViewBuilder private func target(_ alarm: Binding<Alarm>) -> some View {
        switch alarm.wrappedValue.action {
        case .playlist:
            Picker("", selection: alarm.target) {
                ForEach(model.library.playlists) { Text($0.name).tag(Optional($0.id)) }
            }.labelsHidden().fixedSize()
        case .station:
            Picker("", selection: alarm.target) {
                ForEach(model.library.stations) { Text($0.name).tag(Optional($0.id)) }
            }.labelsHidden().fixedSize()
        default:
            EmptyView()
        }
    }

    private func time(_ alarm: Binding<Alarm>) -> Binding<Date> {
        Binding(get: {
            Calendar.current.date(bySettingHour: alarm.wrappedValue.hour, minute: alarm.wrappedValue.minute, second: 0,
                                  of: Date()) ?? Date()
        }, set: {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
            alarm.wrappedValue.hour = parts.hour ?? 0
            alarm.wrappedValue.minute = parts.minute ?? 0
        })
    }
}
