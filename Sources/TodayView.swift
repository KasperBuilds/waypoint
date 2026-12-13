import EventKit
import SwiftUI

private actor DayStore {
    private let store = EKEventStore()

    struct Entry {
        let title: String
        let time: String
        let calendar: String
    }

    func read(day: DateInterval) async throws -> [Entry]? {
        let access = EKEventStore.authorizationStatus(for: .event)
        if access == .notDetermined || access == .writeOnly {
            guard try await store.requestFullAccessToEvents() else { return nil }
        }
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
        let predicate = store.predicateForEvents(withStart: day.start, end: day.end, calendars: nil)
        return store.events(matching: predicate)
            .filter { $0.status != .canceled && $0.startDate < day.end && $0.endDate > day.start }
            .sorted {
                if $0.isAllDay != $1.isAllDay { return $0.isAllDay }
                return $0.startDate < $1.startDate
            }
            .map { event in
                let start = event.startDate < day.start ? "Yesterday or earlier" : event.startDate.formatted(date: .omitted, time: .shortened)
                let end = event.endDate > day.end ? "Tomorrow or later" : event.endDate.formatted(date: .omitted, time: .shortened)
                return Entry(title: event.title ?? "Untitled", time: event.isAllDay ? "All day" : "\(start) – \(end)",
                             calendar: event.calendar.title)
            }
    }
}

struct TodayView: View {
    @Binding var permissionPending: Bool
    @State private var store = DayStore()
    @State private var entries: [DayStore.Entry] = []
    @State private var message = "Loading events…"
    @State private var needsAccess = false
    @State private var revision = UUID()
    @State private var date = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(date.formatted(date: .complete, time: .omitted)).fontWeight(.semibold)
                Spacer()
                if needsAccess {
                    Link("Calendar Settings", destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
                }
            }
            if entries.isEmpty {
                Text(message).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(entries.indices, id: \.self) { i in
                            let entry = entries[i]
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.title).fontWeight(.medium)
                                    Text(entry.calendar).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(entry.time).monospacedDigit().foregroundStyle(.secondary)
                            }.lineLimit(1).frame(height: 48)
                        }
                    }
                }.frame(height: CGFloat(min(entries.count, 6)) * 48)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in revision = UUID() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in revision = UUID() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in revision = UUID() }
        .task(id: revision) {
            date = .now
            guard let day = Calendar.current.dateInterval(of: .day, for: date) else { return }
            do {
                let access = EKEventStore.authorizationStatus(for: .event)
                permissionPending = access == .notDetermined || access == .writeOnly
                defer { permissionPending = false }
                let events = try await store.read(day: day)
                guard !Task.isCancelled else { return }
                entries = events ?? []
                needsAccess = events == nil
                message = needsAccess ? "Allow Waypoint full calendar access to see today’s events." : "No events today"
            } catch {
                guard !Task.isCancelled else { return }
                entries = []
                message = "Couldn’t load calendar events."
            }
        }
    }
}
