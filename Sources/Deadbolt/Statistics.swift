import Charts
import DeadboltCore
import SwiftUI

struct StatisticsPage: View {
    @EnvironmentObject var model: Model
    @State private var range = 7

    private struct Day: Identifiable {
        let date: Date
        let hours: Double
        var id: Date { date }
    }

    var body: some View {
        let cal = Calendar.current
        let start = cal.date(byAdding: .day, value: -(range - 1), to: cal.startOfDay(for: Date()))!
        let sessions = model.sessions.filter { $0.start >= start }
        let total = sessions.reduce(0) { $0 + $1.seconds }
        let days: [Day] = (0..<range).map { i in
            let d = cal.date(byAdding: .day, value: i, to: start)!
            let secs = sessions.filter { cal.isDate($0.start, inSameDayAs: d) }.reduce(0) { $0 + $1.seconds }
            return Day(date: d, hours: secs / 3600)
        }
        let blocked = blockedCounts(since: start)

        VStack(alignment: .leading, spacing: 22) {
            PageHeader(title: "Statistics", subtitle: "How you've used your blocks.") {
                Segmented(options: [(7, "7 days"), (30, "30 days")], selection: $range)
            }

            HStack(spacing: 14) {
                StatTile(title: "Focus time", value: formatHours(total), caption: "last \(range) days")
                StatTile(title: "Sessions", value: "\(sessions.count)", caption: "blocks started")
                StatTile(title: "Blocked", value: "\(blocked.reduce(0) { $0 + $1.count })", caption: "attempts stopped")
                StatTile(title: "Longest", value: formatHours(sessions.map(\.seconds).max() ?? 0), caption: "single session")
            }

            Card {
                CardHeader("Focus time per day")
                Chart(days) { day in
                    BarMark(x: .value("Day", day.date, unit: .day), y: .value("Hours", day.hours))
                        .foregroundStyle(cal.isDateInToday(day.date) ? Ink.red : Ink.red.opacity(0.65))
                        .cornerRadius(3)
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: range == 7 ? 1 : 5)) { _ in
                        AxisValueLabel(format: range == 7 ? .dateTime.weekday(.abbreviated) : .dateTime.day().month(.abbreviated))
                            .foregroundStyle(Ink.muted)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine().foregroundStyle(Ink.line)
                        AxisValueLabel {
                            if let h = value.as(Double.self) { Text(h == 0 ? "0" : "\(h.formatted(.number.precision(.fractionLength(0...1))))h") }
                        }
                        .foregroundStyle(Ink.muted)
                    }
                }
                .chartYScale(domain: 0...max(1, (days.map(\.hours).max() ?? 0) * 1.15))
                .frame(height: 230)
            }

            HStack(alignment: .top, spacing: 16) {
                Card {
                    CardHeader("Most blocked", caption: "Apps closed and pages stopped while a block was on.")
                    if blocked.isEmpty {
                        EmptyState(icon: "hand.raised", title: "Nothing blocked yet", message: "Attempts show up here.")
                    } else {
                        let top = Array(blocked.prefix(8))
                        let maxCount = top.first?.count ?? 1
                        VStack(spacing: 11) {
                            ForEach(top, id: \.item) { row in
                                HStack(spacing: 12) {
                                    Text(row.item).font(.system(size: 13)).lineLimit(1).frame(width: 130, alignment: .leading)
                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            Capsule().fill(Ink.raised)
                                            Capsule().fill(Ink.red)
                                                .frame(width: max(6, geo.size.width * CGFloat(row.count) / CGFloat(maxCount)))
                                        }
                                    }
                                    .frame(height: 7)
                                    Text("\(row.count)").font(Typo.mono(12, .semibold)).frame(width: 34, alignment: .trailing)
                                }
                            }
                        }
                    }
                }

                Card {
                    CardHeader("Sessions")
                    if sessions.isEmpty {
                        EmptyState(icon: "clock", title: "No sessions", message: "Nothing in the last \(range) days.")
                    } else {
                        let list = Array(sessions.reversed().prefix(8))
                        VStack(spacing: 0) {
                            ForEach(Array(list.enumerated()), id: \.element.id) { i, s in
                                SessionRow(session: s)
                                if i < list.count - 1 { Rectangle().fill(Ink.line).frame(height: 1) }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Apps (from the blocker) and sites/words (from the browser watcher), most-blocked first.
    private func blockedCounts(since start: Date) -> [(item: String, count: Int)] {
        let startKey = History.dayKey(start)
        var totals: [String: Int] = [:]
        for source in [model.history.blocked, model.webHistory.blocked] {
            for (day, items) in source where day >= startKey {
                for (item, n) in items { totals[item, default: 0] += n }
            }
        }
        return totals.map { ($0.key, $0.value) }.sorted { $0.count > $1.count }
    }
}
