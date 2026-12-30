import Foundation

enum AgendaIndex {
    // End dates are exclusive. A zero-duration event belongs to its start day.
    static func group<Item>(_ items: [Item], in range: DateInterval, calendar: Calendar,
                            dates: (Item) -> (Date, Date)) -> [Date: [Item]] {
        var result = [Date: [Item]]()
        for item in items {
            let (start, end) = dates(item)
            guard start < range.end, end > range.start || start == range.start else { continue }
            var day = calendar.startOfDay(for: max(start, range.start))
            repeat {
                result[day, default: []].append(item)
                guard let next = calendar.date(byAdding: .day, value: 1, to: day), next > day else { break }
                day = next
            } while day < min(end, range.end)
        }
        return result
    }
}
