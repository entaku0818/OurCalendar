import XCTest

final class AgendaIndexTests: XCTestCase {
    func testMidnightAndMonthEdges() {
        let calendar = Calendar(identifier: .gregorian)
        let start = calendar.startOfDay(for: Date())
        let next = calendar.date(byAdding: .day, value: 1, to: start)!
        let end = calendar.date(byAdding: .day, value: 2, to: start)!
        let dates = [(start.addingTimeInterval(-60), start), (start, start), (start, next),
                     (start.addingTimeInterval(-60), end.addingTimeInterval(60)), (end, end)]
        let groups = AgendaIndex.group(Array(dates.indices), in: DateInterval(start: start, end: end),
                                       calendar: calendar) { dates[$0] }
        XCTAssertEqual(groups, [start: [1, 2, 3], next: [3]])
    }

    func testSpringForward() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let start = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8))!
        let end = start.addingTimeInterval(24 * 3600)
        let groups = AgendaIndex.group([1], in: DateInterval(start: start, end: end),
                                       calendar: calendar) { _ in (start, end) }
        XCTAssertEqual(groups[start.addingTimeInterval(23 * 3600)], [1])
    }
}
