#if targetEnvironment(simulator)
@testable import OurCalendar
import EventKit
import SwiftUI
import XCTest

final class AgendaRenderTests: XCTestCase {
    @MainActor func testWeekWithLocalEvents() async throws {
        try XCTSkipUnless(EKEventStore.authorizationStatus(for: .event) == .fullAccess,
                          "Requires a simulator with calendar permission.")
        let store = EKEventStore()
        let local = try XCTUnwrap(store.sources.first { $0.sourceType == .local })
        func makeList(_ title: String, color: UIColor) throws -> EKCalendar {
            let list = EKCalendar(for: .event, eventStore: store)
            list.title = title
            list.source = local
            list.cgColor = color.cgColor
            try store.saveCalendar(list, commit: true)
            return list
        }
        let source = try makeList("個人", color: .systemIndigo)
        defer { try? store.removeCalendar(source, commit: true) }
        let family = try makeList("家族", color: .systemOrange)
        defer { try? store.removeCalendar(family, commit: true) }
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 1
        let week = try XCTUnwrap(cal.dateInterval(of: .weekOfYear, for: .now)).start
        func add(_ list: EKCalendar, _ title: String, _ day: Int, _ hour: Int, _ minutes: Int) throws {
            let item = EKEvent(eventStore: store)
            item.calendar = list
            item.title = title
            item.isAllDay = minutes == 1440
            let date = try XCTUnwrap(cal.date(byAdding: .day, value: day, to: week))
            item.startDate = cal.date(bySettingHour: hour, minute: 0, second: 0, of: date)
            item.endDate = item.isAllDay ? cal.date(byAdding: .day, value: 1, to: date)?.addingTimeInterval(-1) :
                item.startDate.addingTimeInterval(Double(minutes * 60))
            try store.save(item, span: .thisEvent)
        }
        try add(family, "帰省", 0, 0, 1440)
        try add(source, "出張", 4, 0, 1440)
        try add(family, "公園", 0, 10, 90)
        try add(source, "定例", 1, 9, 60)
        try add(family, "お迎え", 1, 16, 45)
        try add(source, "打合せ", 2, 11, 90)
        try add(family, "面談", 2, 12, 60)
        try add(family, "授業参観", 3, 10, 90)
        try add(source, "美容院", 3, 14, 90)
        try add(family, "習い事", 4, 15, 60)
        try add(source, "ランチ", 5, 12, 60)
        try add(family, "サッカー", 6, 9, 120)
        try add(family, "買い物", 6, 14, 60)
        let range = try XCTUnwrap(cal.dateInterval(of: .weekOfYear, for: week))
        let predicate = store.predicateForEvents(withStart: range.start, end: range.end, calendars: [source, family])
        let allDay = store.events(matching: predicate).filter(\.isAllDay)
        let grouped = AgendaIndex.group(allDay, in: range, calendar: cal) { ($0.startDate, $0.endDate) }
        XCTAssertEqual(grouped.values.flatMap { $0 }.count, 2)
        XCTAssertEqual(grouped[week]?.first?.title, "帰省")
        XCTAssertEqual(grouped[try XCTUnwrap(cal.date(byAdding: .day, value: 4, to: week))]?.first?.title, "出張")
        let root = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap {
            ($0 as? UIWindowScene)?.keyWindow?.rootViewController
        }.first)
        let view = NavigationStack {
            AgendaView(store: store, source: source, targets: [family], onChange: {})
        }.environment(\.calendar, cal).environment(\.locale, Locale(identifier: "ja_JP")).tint(Color.iris)
        let screen = UIHostingController(rootView: view)
        screen.modalPresentationStyle = .fullScreen
        root.present(screen, animated: false)
        defer { screen.dismiss(animated: false) }
        try await Task.sleep(for: .seconds(1))
        let window = try XCTUnwrap(screen.view.window)
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "Week"
        attachment.lifetime = .keepAlways
        self.add(attachment)
    }
}
#endif
