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

struct HourSlot: Identifiable {
    let id: Int
    let start: Int
    let end: Int
    let lane: Int
    var lanes = 1

    static func layout(_ spans: [(Int, Int)]) -> [HourSlot] {
        var slots = [HourSlot]()
        var ends = [Int]()
        var first = 0
        for index in spans.indices.sorted(by: { spans[$0].0 < spans[$1].0 }) {
            // Keep even a 23:59 reminder visible and include its full display
            // height in overlap calculations. The event itself keeps its real time.
            let (minute, finish) = spans[index]
            let start = min(minute, 1440 - 18)
            let end = min(1440, max(start + 18, finish))
            if ends.allSatisfy({ $0 <= start }) {
                for i in first..<slots.count { slots[i].lanes = ends.count }
                first = slots.count
                ends.removeAll()
            }
            let lane = ends.firstIndex { $0 <= start } ?? ends.count
            if lane == ends.count { ends.append(end) } else { ends[lane] = end }
            slots.append(HourSlot(id: index, start: start, end: end, lane: lane))
        }
        for i in first..<slots.count { slots[i].lanes = ends.count }
        return slots
    }
}
