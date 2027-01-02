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

extension AgendaIndexTests {
    func testTokyoWeekAcrossNewYear() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28)))
        let days = try (0...7).map { try XCTUnwrap(calendar.date(byAdding: .day, value: $0, to: start)) }
        let spans = [
            (start.addingTimeInterval(-3600), days[7].addingTimeInterval(3600)),
            (days[4].addingTimeInterval(-1800), days[4].addingTimeInterval(1800)),
            (days[3], days[4]),
            (days[4], days[4]),
            (days[7], days[7].addingTimeInterval(3600))
        ]
        let groups = AgendaIndex.group(Array(spans.indices), in: DateInterval(start: start, end: days[7]),
                                       calendar: calendar) { spans[$0] }
        XCTAssertEqual(groups.count, 7)
        for day in 0..<7 {
            let expected = day == 3 ? [0, 1, 2] : day == 4 ? [0, 1, 3] : [0]
            XCTAssertEqual(groups[days[day]], expected, "day \(day)")
        }
    }

    func testFallBackKeepsBothRepeatedHoursOnSunday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 1)))
        let next = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: start))
        XCTAssertEqual(next.timeIntervalSince(start), 25 * 3600)
        let groups = AgendaIndex.group([90, 150, 1470, 1500], in: DateInterval(start: start, end: next),
                                       calendar: calendar) { minute in
            let time = start.addingTimeInterval(Double(minute * 60))
            return (time, time.addingTimeInterval(60))
        }
        XCTAssertEqual(groups, [start: [90, 150, 1470]])
    }

    func testDenseTimelineHasNoCollisionsWithinEachLane() {
        var spans = [(Int, Int)]()
        for i in 0..<180 {
            let start = (i * 79) % 1440
            spans.append((start, min(1440, start + (i % 7) * 15)))
        }
        let slots = HourSlot.layout(spans)
        XCTAssertEqual(slots.map(\.id).sorted(), Array(spans.indices))
        for (index, slot) in slots.enumerated() {
            XCTAssertTrue((0..<slot.lanes).contains(slot.lane))
            XCTAssertGreaterThanOrEqual(slot.end - slot.start, 18)
            XCTAssertLessThanOrEqual(slot.end, 1440)
            for other in slots.dropFirst(index + 1).prefix(while: { $0.start < slot.end }) {
                XCTAssertNotEqual(slot.lane, other.lane)
                XCTAssertEqual(slot.lanes, other.lanes)
            }
        }
    }
}
