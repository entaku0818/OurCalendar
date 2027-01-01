#if targetEnvironment(simulator)
@testable import OurCalendar
import EventKit
import SwiftUI
import XCTest

private struct ScreenshotTabs<Content: View>: View {
    let selection: Int
    @ViewBuilder var content: () -> Content
    var body: some View {
        TabView(selection: .constant(selection), content: content)
    }
}

final class AgendaRenderTests: XCTestCase {
    @MainActor func testWeekWithLocalEvents() async throws {
        try XCTSkipUnless(EKEventStore.authorizationStatus(for: .event) == .fullAccess,
                          "Requires a simulator with calendar permission.")
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let inbox = Inbox(historyFile: file)
        let store = inbox.store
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
        let nextDay = cal.component(.weekday, from: Date())
        try add(source, "保護者会", nextDay, 14, 90)
        try add(source, "歯科検診", nextDay + 1, 10, 60)
        try add(source, "チームの会食", nextDay + 2, 19, 120)
        inbox.refresh()
        inbox.settings.source = source.calendarIdentifier
        inbox.settings.targets = [family.calendarIdentifier]
        try inbox.save()
        inbox.refresh()
        func tabs(_ index: Int) -> some View {
            ScreenshotTabs(selection: index) {
                NavigationStack { QueueView(inbox: inbox) }
                    .tabItem { Label("仕分け", systemImage: "tray") }
                    .badge(inbox.remaining.count).tag(0)
                NavigationStack { AgendaView(store: store, source: source, targets: [family], onChange: inbox.refresh) }
                    .tabItem { Label("カレンダー", systemImage: "calendar") }.tag(1)
                NavigationStack { Preferences(inbox: inbox) }
                    .tabItem { Label("設定", systemImage: "gearshape") }.tag(2)
            }
        }
        func host<V: View>(_ view: V) -> UIViewController {
            UIHostingController(rootView: view.environment(\.calendar, cal)
                .environment(\.locale, Locale(identifier: "ja_JP")).tint(Color.iris))
        }
        func capture(_ screen: UIViewController, _ name: String) async throws {
            try await Task.sleep(for: .seconds(1))
            let window = try XCTUnwrap(screen.view.window)
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            self.add(attachment)
        }
        let weekScreen = host(tabs(1))
        weekScreen.modalPresentationStyle = .fullScreen
        root.present(weekScreen, animated: false)
        try await capture(weekScreen, "Week")
        weekScreen.dismiss(animated: false)
        await Task.yield()
        let screen = host(tabs(0))
        screen.modalPresentationStyle = .fullScreen
        root.present(screen, animated: false)
        defer { screen.dismiss(animated: false) }
        try await capture(screen, "Queue")
        for (title, action) in [("保護者会", "detail"), ("歯科検診", "busy"), ("チームの会食", "private")] {
            let entry = try XCTUnwrap(inbox.rows.first { $0.original?.title == title })
            inbox.drafts.stage(try XCTUnwrap(SortPreview.make([entry], inbox: inbox, action: action)))
        }
        screen.present(host(BatchReview(inbox: inbox)), animated: false)
        try await capture(screen, "Review")
    }
}
#endif
