@testable import OurCalendar
import XCTest

final class PolicyTests: XCTestCase {
    func status(_ revision: String?, _ copy: String?, duplicate: Bool = false, mode: String = "detail") -> String {
        let link = Link(source: "me", target: "family", original: "1", start: .now, end: .now,
                        mode: mode, revision: "before", copyID: "2", fingerprint: "ours")
        return SharePolicy.status(link: link, revision: revision, copy: copy, duplicate: duplicate)
    }

    func testSwipeChoices() {
        XCTAssertEqual(SharePolicy.swipe(right: true, status: "new"), ["detail", "busy"])
        XCTAssertEqual(SharePolicy.swipe(right: false, status: "new"), ["private"])
        for state in ["missing", "duplicate", "conflict"] {
            for right in [false, true] {
                XCTAssertTrue(SharePolicy.swipe(right: right, status: state).isEmpty)
            }
        }
    }

    func testPrivacy() {
        let busy = CopyFields(mode: "busy", title: "秘密", location: "自宅")
        XCTAssertEqual(busy.title, "予定あり")
        XCTAssertNil(busy.location)
        XCTAssertEqual(status("after", nil, mode: "private"), "private")
    }

    func testForeignChangesBlockDeletion() {
        for stamp: String? in [nil, "edited"] {
            XCTAssertEqual(status(nil, stamp), "conflict")
            XCTAssertEqual(status("after", stamp), "conflict")
        }
        XCTAssertFalse(SharePolicy.allows("private", status: "conflict"))
        XCTAssertFalse(SharePolicy.allows("remove", status: "conflict"))
    }

    func testMissingNeedsExplicitRemoval() {
        XCTAssertEqual(status(nil, "ours"), "missing")
        XCTAssertTrue(SharePolicy.allows("remove", status: "missing"))
        XCTAssertFalse(SharePolicy.allows("detail", status: "missing"))
        XCTAssertFalse(SharePolicy.allows("remove", status: "new"))
    }

    func testDuplicate() {
        XCTAssertEqual(SharePolicy.status(link: nil, revision: "a", copy: nil, duplicate: true), "duplicate")
        XCTAssertEqual(status("after", "ours", duplicate: true), "duplicate")
        XCTAssertFalse(SharePolicy.allows("busy", status: "duplicate"))
    }

    func testUpdate() {
        XCTAssertEqual(status("before", "ours"), "detail")
        XCTAssertEqual(status("after", "ours"), "changed")
        XCTAssertTrue(SharePolicy.allows("busy", status: "changed"))
        XCTAssertEqual(SharePolicy.status(link: nil, revision: "a", copy: nil, duplicate: false), "new")
    }
}

extension PolicyTests {
    func testOnlyNewDestinationsGroupedByOccurrence() {
        let today = Date(timeIntervalSince1970: 100)
        let states = ["new", "busy", "detail", "private", "missing", "duplicate", "conflict", "changed", "new"]
        var items = states.enumerated().map { index, status in
            PendingItem(event: "a", status: status, start: today, index: index)
        }
        items.append(PendingItem(event: "past", status: "new", start: today.addingTimeInterval(-1), index: 9))
        items.append(PendingItem(event: "next", status: "new", start: today.addingTimeInterval(1), index: 10))
        XCTAssertEqual(PendingItem.groups(items, today: today), [[0, 8], [10], [9]])
        XCTAssertTrue(PendingItem.groups(items.filter { $0.status != "new" }, today: today).isEmpty)
    }
}

final class RecommendationTests: XCTestCase {
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }
    private let monday = Date(timeIntervalSince1970: 4 * 86400)
    private func event(_ title: String, day: Int = 0, hour: Int = 10, series: String? = nil,
                       previous: [String] = []) -> Candidate {
        let start = monday.addingTimeInterval(Double(day * 86400 + hour * 3600))
        return Candidate(id: "\(title)-\(day)", series: series, title: title, start: start,
                         end: start.addingTimeInterval(3600), allDay: false, previous: previous)
    }

    func testRoutineAndRange() {
        for item in [event("朝会"), event("1on1"), event("飲み会", day: -1), event("観戦", day: 7)] {
            XCTAssertEqual(item.assess(now: monday, calendar: calendar), .skip)
        }
        guard case .recommend = event("大阪出張", day: 60).assess(now: monday, calendar: calendar)
        else { return XCTFail("出張は先でも提案") }
    }

    func testFeedbackAndPrivacy() {
        XCTAssertEqual(event("観戦", previous: ["private"]).assess(now: monday, calendar: calendar), .skip)
        for item in [event("歯科"), event("ABC", previous: ["busy"])] {
            guard case .recommend(let result) = item.assess(now: monday, calendar: calendar)
            else { return XCTFail("提案が必要") }
            XCTAssertTrue(result.timeOnly)
        }
    }

    func testWeekendAndEveningFallback() {
        for item in [event("A", day: 5), event("B", hour: 19)] {
            guard case .uncertain(.some) = item.assess(now: monday, calendar: calendar)
            else { return XCTFail("AI未対応時も候補に残す") }
        }
    }

    func testLimitAndRecurrence() {
        let items = (0..<313).map { event("朝会", day: $0, series: "daily") }
        XCTAssertEqual(Candidate.shortlist(items).count, 1)
        let scores = Dictionary(uniqueKeysWithValues: items.map { ($0.id, Suggestion(score: 50, reason: "")) })
        XCTAssertEqual(Candidate.ranked(items, suggestions: scores, limit: 5).count, 5)
        XCTAssertEqual(Candidate.ranked(items, suggestions: scores, limit: 0).count, 0)
    }
}

final class DraftTests: XCTestCase {
    private func item(_ id: String) -> SortPreview {
        SortPreview(id: id, title: "予定", time: "明日", location: "", destinations: [
            .init(id: id + "a", name: "家族", action: "detail"),
            .init(id: id + "b", name: "友人", action: "busy")
        ])
    }

    func testBatchRetainsEditsAndUndoesOnlyLastEvent() {
        var batch = DraftBatch()
        batch.stage(item("1"))
        batch.stage(item("1"))
        batch.stage(item("2"))
        XCTAssertEqual(batch.items.count, 2)
        batch.items[0].destinations[1].action = "private"
        XCTAssertEqual(batch.decisions.count, 4)
        batch.undo()
        XCTAssertEqual(batch.decisions, ["1a": "detail", "1b": "private"])
    }

    func testChangedDestinationInvalidatesOnlyAffectedEvent() {
        var batch = DraftBatch()
        batch.stage(item("1"))
        batch.stage(item("2"))
        batch.reconcile(valid: ["1a", "2a", "2b"])
        XCTAssertEqual(batch.ids, ["2"])
        XCTAssertEqual(batch.decisions, ["2a": "detail", "2b": "busy"])
    }
}

final class PreferenceSaveTests: XCTestCase {
    func testBatchSavesWithoutOverlappingAccess() throws {
        final class Owner { var settings = Settings() }
        let owner = Owner()
        owner.settings.source = "personal"
        owner.settings.recordPreference(title: " Dinner ", target: "family", action: "detail")
        owner.settings.recordPreference(title: "Dinner", target: "friends", action: "busy")
        owner.settings.recordPreference(title: "dinner", target: "family", action: "private")
        owner.settings.recordPreference(title: " ", target: "family", action: "busy")
        let saved = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(owner.settings))
        XCTAssertEqual(saved.preferences?.count, 2)
        XCTAssertEqual(saved.preferences?[digest("personal", "family", "dinner")], "private")
        XCTAssertEqual(saved.preferences?[digest("personal", "friends", "dinner")], "busy")
    }
}

final class ShareJournalTests: XCTestCase {
    enum Fault: Error { case storage }

    private func record(_ id: String, in settings: inout Settings) {
        settings.links[id] = Link(source: "me", target: "family", original: id, start: .now,
                                  end: .now, mode: "busy", revision: "r", copyID: "copy-" + id, fingerprint: "stamp")
    }

    func testWriteCannotStartWithoutDurableMarker() {
        XCTAssertThrowsError(try Settings().commitCreation(id: "a", persist: { _ in throw Fault.storage }) { _ in
            XCTFail("EventKit must not be called")
        })
    }

    func testPartialBatchSurvivesRestartAndDelayedSync() throws {
        var file = Data()
        var writes = [String]()
        let encode: (Settings) throws -> Void = { file = try JSONEncoder().encode($0) }
        let first = try Settings().commitCreation(id: "a", persist: encode) { state in
            writes.append("a")
            record("a", in: &state)
        }
        XCTAssertThrowsError(try first.commitCreation(id: "b", persist: { state in
            if state.links["b"] != nil { throw Fault.storage }
            try encode(state)
        }) { state in
            writes.append("b")
            record("b", in: &state)
        })
        let restored = try JSONDecoder().decode(Settings.self, from: file)
        XCTAssertEqual(restored.links["a"]?.copyID, "copy-a")
        XCTAssertEqual(restored.creationStatus(id: "b", otherwise: "new"), "unresolved")
        XCTAssertEqual(restored.creationStatus(id: "b", otherwise: "duplicate"), "duplicate")
        XCTAssertEqual(restored.creationStatus(id: "c", otherwise: "new"), "new")
        for id in ["a", "b"] {
            XCTAssertThrowsError(try restored.commitCreation(id: id, persist: encode) { _ in writes.append(id) })
        }
        XCTAssertEqual(writes, ["a", "b"])
        XCTAssertTrue(SharePolicy.swipe(right: true, status: "unresolved").isEmpty)
        XCTAssertFalse(SharePolicy.allows("private", status: "unresolved"))
    }

    func testUncertainEventKitResultKeepsMarker() {
        var disk = Settings()
        XCTAssertThrowsError(try Settings().commitCreation(id: "a", persist: { disk = $0 }) { _ in throw Fault.storage })
        XCTAssertEqual(disk.pendingCreates, ["a"])
        XCTAssertThrowsError(try Settings().commitCreation(id: "b", persist: { disk = $0 }) { _ in })
        XCTAssertEqual(disk.pendingCreates, ["b"])
    }
}

final class ShareHistoryTests: XCTestCase {
    func testStaleOrUnreadableHistoryCannotBeOverwritten() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let history = ShareHistory(file: file)
        XCTAssertThrowsError(try history.save(Settings()))
        var settings = try history.load()
        try history.save(settings)
        let second = ShareHistory(file: file)
        _ = try second.load()
        settings.pendingCreates = ["pending"]
        try history.save(settings)
        XCTAssertThrowsError(try second.save(Settings()))
        XCTAssertEqual(try second.load().pendingCreates, ["pending"])
        let corrupt = Data("{".utf8)
        try corrupt.write(to: file)
        XCTAssertThrowsError(try history.load())
        XCTAssertThrowsError(try history.save(Settings()))
        XCTAssertEqual(try Data(contentsOf: file), corrupt)
    }
}

#if targetEnvironment(simulator)
import EventKit

final class EventKitSharingTests: XCTestCase {
    @MainActor func testBatchPrivacyAndRetry() throws {
        try XCTSkipUnless(EKEventStore.authorizationStatus(for: .event) == .fullAccess,
                          "Requires a simulator with calendar permission.")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let inbox = Inbox(historyFile: file)
        let store = inbox.store
        let local = try XCTUnwrap(store.sources.first { $0.sourceType == .local })
        func makeCalendar() throws -> EKCalendar {
            let list = EKCalendar(for: .event, eventStore: store)
            list.title = "QA-" + UUID().uuidString
            list.source = local
            try store.saveCalendar(list, commit: true)
            return list
        }
        let source = try makeCalendar()
        defer { try? store.removeCalendar(source, commit: true) }
        let target = try makeCalendar()
        defer { try? store.removeCalendar(target, commit: true) }
        let start = Calendar.current.startOfDay(for: Date()).addingTimeInterval(120000)
        let actions = ["detail", "busy", "private"]
        for (index, title) in actions.enumerated() {
            let event = EKEvent(eventStore: store)
            event.calendar = source
            event.title = title
            event.location = "Test location"
            event.notes = "Private notes"
            event.startDate = start.addingTimeInterval(Double(index) * 3600)
            event.endDate = event.startDate.addingTimeInterval(1800)
            try store.save(event, span: .thisEvent)
        }
        inbox.refresh()
        inbox.settings.source = source.calendarIdentifier
        inbox.settings.targets = [target.calendarIdentifier]
        try inbox.save()
        inbox.refresh()
        XCTAssertEqual(inbox.rows.count, 3)
        for row in inbox.rows {
            let action = try XCTUnwrap(row.original?.title)
            inbox.drafts.stage(try XCTUnwrap(SortPreview.make([row], inbox: inbox, action: action)))
        }
        let draft = inbox.drafts
        let fresh = EKEventStore()
        func copies() throws -> [EKEvent] {
            fresh.reset()
            let list = try XCTUnwrap(fresh.calendar(withIdentifier: target.calendarIdentifier))
            return fresh.events(matching: fresh.predicateForEvents(withStart: start, end: start.addingTimeInterval(14400), calendars: [list]))
        }
        XCTAssertTrue(try copies().isEmpty)
        inbox.commitDrafts()
        XCTAssertNil(inbox.error)
        XCTAssertTrue(inbox.completed)
        let events = try copies()
        XCTAssertEqual(events.count, 2)
        XCTAssertTrue(events.allSatisfy { $0.notes?.isEmpty != false })
        XCTAssertEqual(events.first { $0.title == "detail" }?.location, "Test location")
        XCTAssertNil(try XCTUnwrap(events.first { $0.title == "予定あり" }).location)
        let restarted = Inbox(historyFile: file)
        restarted.refresh()
        XCTAssertEqual(Set(restarted.rows.map(\.status)), Set(actions))
        restarted.drafts = draft
        restarted.commitDrafts()
        XCTAssertNotNil(restarted.error)
        XCTAssertEqual(try copies().count, 2)

        // A family member edits the shared copy while the confirmation is open.
        let shared = try XCTUnwrap(restarted.rows.first { $0.status == "detail" })
        let staleKey = shared.key
        let external = fresh
        let copyID = try XCTUnwrap(shared.copy?.calendarItemIdentifier)
        let edited = try XCTUnwrap(external.calendarItem(withIdentifier: copyID) as? EKEvent)
        edited.title = "Edited by family"
        try external.save(edited, span: .thisEvent)
        restarted.error = nil
        restarted.apply(key: staleKey, action: "private")
        XCTAssertNotNil(restarted.error)
        XCTAssertTrue(try copies().contains { $0.title == "Edited by family" })
        XCTAssertEqual(try copies().count, 2)
        let afterEdit = restarted
        afterEdit.store.reset()
        afterEdit.refresh()
        XCTAssertEqual(afterEdit.rows.first { $0.id == shared.id }?.status, "conflict")

        // Reconstruct a crash after EventKit committed but before JSON was finalized.
        let busy = try XCTUnwrap(afterEdit.rows.first { $0.status == "busy" })
        afterEdit.settings.links.removeValue(forKey: busy.id)
        afterEdit.settings.pendingCreates = [busy.id]
        try afterEdit.save()
        let recovered = restarted
        recovered.refresh()
        let duplicate = try XCTUnwrap(recovered.rows.first { $0.id == busy.id })
        XCTAssertEqual(duplicate.status, "duplicate")
        recovered.acknowledgeAbsentCopy(key: duplicate.key)
        XCTAssertTrue(recovered.settings.pendingCreates?.contains(busy.id) == true)
        recovered.apply(key: duplicate.key, action: "busy")
        XCTAssertEqual(try copies().count, 2)
    }
}
#endif
