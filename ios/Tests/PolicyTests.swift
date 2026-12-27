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
