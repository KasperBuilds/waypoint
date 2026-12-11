import SwiftUI

struct ClockSettings: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var zones: [String]
    @State private var filter = ""

    private var matches: [String] {
        guard !filter.isEmpty else { return [] }
        return WorldClock.available.filter {
            !zones.contains($0) && ($0.localizedStandardContains(filter) || WorldClock.name($0).localizedStandardContains(filter))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("World Clock").font(.title2.bold())
            Text("Waypoint always shows your Mac’s local time. Add the cities you want to see when you type now.")
                .foregroundStyle(.secondary)
            TextField("Find a city or time zone", text: $filter).textFieldStyle(.roundedBorder)
            List {
                Section("Saved time zones") {
                    ForEach(zones, id: \.self) { id in
                        zoneRow(id, label: "Remove", icon: "minus.circle") { zones.removeAll { $0 == id } }
                    }
                }
                if !filter.isEmpty {
                    Section("Search results") {
                        if matches.isEmpty { Text("No matching time zones").foregroundStyle(.secondary) }
                        ForEach(matches, id: \.self) { id in
                            zoneRow(id, label: "Add", icon: "plus.circle") { zones.append(id); filter = "" }
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 490, height: 360)
    }

    private func zoneRow(_ id: String, label: String, icon: String, action: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(WorldClock.name(id))
                Text(id).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: action) { Image(systemName: icon) }
                .buttonStyle(.borderless)
                .accessibilityLabel("\(label) \(WorldClock.name(id))")
        }
    }
}
