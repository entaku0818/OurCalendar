@testable import OurCalendar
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

extension AgendaIndexTests {
    func testLastMinuteRemindersStayVisibleWithoutCoveringEarlierEvents() {
        let slots = HourSlot.layout([(1380, 1430), (1439, 1439), (1439, 1440)])
        XCTAssertEqual(slots.map(\.lanes), [3, 3, 3])
        XCTAssertEqual(slots.map(\.lane), [0, 1, 2])
        XCTAssertEqual(slots.last?.start, 1422)
        XCTAssertEqual(slots.last?.end, 1440)
    }

    func testOverlappingHoursAndAdjacentEvents() {
        let slots = HourSlot.layout([(540, 600), (570, 630), (600, 625), (630, 690)])
        XCTAssertEqual(slots.map(\.lane), [0, 1, 0, 0])
        XCTAssertEqual(slots.map(\.lanes), [2, 2, 2, 1])
        XCTAssertEqual(HourSlot.layout([(1435, 1435)]).first?.end, 1440)
    }
}
