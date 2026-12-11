import SwiftUI

struct MonthGrid {
    let month: Date
    let dates: [Date]
    let weekdays: [String]

    init?(containing date: Date, calendar: Calendar) {
        guard let interval = calendar.dateInterval(of: .month, for: date) else { return nil }
        month = interval.start
        let offset = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        guard let first = calendar.date(byAdding: .day, value: -offset, to: month) else { return nil }
        let symbols = calendar.shortStandaloneWeekdaySymbols
        let firstIndex = calendar.firstWeekday - 1
        weekdays = Array(symbols[firstIndex...] + symbols[..<firstIndex])
        dates = (0..<42).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }
}

struct MiniCalendarView: View {
    @Binding var selected: Date
    let calendar: Calendar
    let copy: (String) -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    var body: some View {
        if let grid = MonthGrid(containing: selected, calendar: calendar) {
            VStack(spacing: 8) {
                HStack {
                    Text(grid.month.formatted(.dateTime.month(.wide).year()))
                        .font(.system(size: 20, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Today") { selected = .now }.foregroundStyle(Color.accentColor)
                    HStack(spacing: 0) {
                        monthArrow(-1, symbol: "chevron.left", label: "Previous month")
                        monthArrow(1, symbol: "chevron.right", label: "Next month")
                    }
                }.buttonStyle(.plain)
                LazyVGrid(columns: columns, spacing: 3) {
                    ForEach(Array(grid.weekdays.enumerated()), id: \.offset) { _, weekday in
                        Text(weekday).font(.system(size: 13)).foregroundStyle(.secondary).frame(height: 17)
                    }
                    ForEach(grid.dates, id: \.self) { date in
                        dateCell(date, month: grid.month)
                    }
                }
                HStack {
                    Text(selected.formatted(date: .complete, time: .omitted))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button("Copy Date") { copy(selected.formatted(date: .complete, time: .omitted)) }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                }.font(.system(size: 13))
            }
            .frame(maxWidth: 438)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
        }
    }

    private func dateCell(_ date: Date, month: Date) -> some View {
        let chosen = calendar.isDate(date, inSameDayAs: selected)
        let today = calendar.isDateInToday(date)
        let currentMonth = calendar.isDate(date, equalTo: month, toGranularity: .month)
        return Button { selected = date } label: {
            Text(calendar.component(.day, from: date).formatted())
                .font(.system(size: 15, weight: chosen || today ? .semibold : .regular))
                .monospacedDigit()
                .frame(maxWidth: .infinity, minHeight: 29)
                .foregroundStyle(chosen ? Color.white : today ? .accentColor : currentMonth ? .primary : .secondary)
                .background {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(chosen ? Color.accentColor : today ? Color.accentColor.opacity(0.13) : Color.clear)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func monthArrow(_ offset: Int, symbol: String, label: String) -> some View {
        Button { moveMonth(offset) } label: {
            Image(systemName: symbol)
                .frame(width: 48, height: 40)
                .contentShape(Rectangle())
        }
        .help(label)
        .accessibilityLabel(label)
    }

    private func moveMonth(_ offset: Int) {
        if let date = calendar.date(byAdding: .month, value: offset, to: selected) { selected = date }
    }
}
