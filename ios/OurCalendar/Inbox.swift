import SwiftUI
import EventKit
import UserNotifications
import CryptoKit

private func revision(_ event: EKEvent, mode: String) -> String {
    let fields = CopyFields(mode: mode, title: event.title ?? "", location: event.location)
    return digest(fields.title, fields.location ?? "", String(event.startDate.timeIntervalSince1970),
                  String(event.endDate.timeIntervalSince1970), String(event.isAllDay),
                  event.timeZone?.identifier ?? "")
}

private func fingerprint(_ event: EKEvent) -> String? {
    guard !event.hasRecurrenceRules, !event.hasAttendees, !event.isDetached,
          event.notes?.isEmpty != false, event.url == nil, event.status != .canceled else { return nil }
    return digest(event.calendar.calendarIdentifier, event.calendarItemIdentifier,
                  revision(event, mode: "detail"), String(describing: event.creationDate),
                  String(describing: event.lastModifiedDate?.timeIntervalSince1970), String(event.availability.rawValue),
                  String(describing: event.alarms?.map { [$0.relativeOffset, $0.absoluteDate?.timeIntervalSince1970] }))
}

private func failure(_ reason: String) -> NSError {
    NSError(domain: "DeviceShare", code: 1, userInfo: [NSLocalizedDescriptionKey: reason])
}

struct Entry {
    let eventKey: String
    let id: String
    let target: String
    let original: EKEvent?
    let copy: EKEvent?
    let status: String
    let mode: String

    // Reject stale confirmations, including an original edited while the dialog was open.
    var key: String {
        digest(id, status, mode, original.map { revision($0, mode: "detail") } ?? "",
               copy.flatMap(fingerprint) ?? "")
    }

    var row: [String: String] {
        let event = original ?? copy
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = event?.isAllDay == true ? "M/d(E)" : "M/d(E) HH:mm"
        var time = ""
        if let start = event?.startDate, let end = event?.endDate {
            if event?.isAllDay == true {
                let last = max(start, end.addingTimeInterval(-1))
                time = formatter.string(from: start)
                if !Calendar.current.isDate(start, inSameDayAs: last) {
                    time += "〜" + formatter.string(from: last)
                }
                time += " 終日"
            } else {
                time = formatter.string(from: start)
                if Calendar.current.isDate(start, inSameDayAs: end) { formatter.dateFormat = "HH:mm" }
                time += "〜" + formatter.string(from: end)
            }
        }
        return ["title": event?.title ?? "元の予定を確認できません", "time": time]
    }
}

@MainActor final class Inbox: ObservableObject {
    @Published var premium = false
    @Published var offerPremium = false
    @Published var completed = false
    let store = EKEventStore()
    private lazy var writeStore = EKEventStore()
    let center = UNUserNotificationCenter.current()
    let reminder = "ourcalendar.pending"
    private let history: ShareHistory

    init(historyFile: URL = URL.applicationSupportDirectory.appendingPathComponent("device-share.json")) {
        history = ShareHistory(file: historyFile)
    }

    var settings = Settings()
    @Published var rows: [Entry] = []
    @Published var lists: [EKCalendar] = []
    @Published var error: String?
    @Published var authorized = false

    private struct Prediction { let value: Suggestion? }
    private var predictions: [String: Prediction] = [:]
    private var analysis: Task<Void, Never>?
    @Published var analyzing = false
    @Published var recommended: [[Entry]] = []
    @Published var suggestions: [String: Suggestion] = [:]

    @Published var drafts = DraftBatch()
    var remaining: [[Entry]] {
        let staged = drafts.ids
        return recommended.filter { !staged.contains($0.first?.eventKey ?? "") }
    }

    var pending: [[Entry]] {
        let items = rows.enumerated().compactMap { index, entry -> PendingItem? in
            guard let start = entry.original?.startDate else { return nil }
            return PendingItem(event: entry.eventKey, status: entry.status, start: start, index: index)
        }
        return PendingItem.groups(items, today: Calendar.current.startOfDay(for: Date()))
            .map { indices in indices.map { rows[$0] } }
    }

    func save() throws { try persist(settings) }

    private func persist(_ settings: Settings) throws {
        try history.save(settings)
    }

    func entries(in store: EKEventStore) -> [Entry] {
        let source = settings.source
        guard store.calendar(withIdentifier: source) != nil, !settings.targets.isEmpty else { return [] }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let from = calendar.date(byAdding: .day, value: -7, to: today)!
        let until = calendar.date(byAdding: .day, value: 91, to: today)!
        func events(_ id: String) -> [EKEvent] {
            guard let list = store.calendar(withIdentifier: id) else { return [] }
            return store.events(matching: store.predicateForEvents(withStart: from, end: until, calendars: [list]))
                .filter { $0.status != .canceled }
        }
        let originals = events(source)
        var result: [Entry] = []
        for target in settings.targets {
            guard store.calendar(withIdentifier: target)?.allowsContentModifications == true else { continue }
            let existing = Dictionary(grouping: events(target), by: { $0.startDate! })
            var seen = Set<String>()
            for event in originals {
                let recurring = event.hasRecurrenceRules || event.isDetached
                let occurrence = recurring ? String((event.occurrenceDate ?? event.startDate).timeIntervalSince1970) : ""
                let id = digest(source, target, event.calendarItemIdentifier, occurrence)
                guard seen.insert(id).inserted else { continue }
                let link = settings.links[id]
                let copy = link?.copyID.flatMap { store.calendarItem(withIdentifier: $0) as? EKEvent }
                let duplicate = (existing[event.startDate] ?? []).contains {
                    $0.calendarItemIdentifier != link?.copyID && $0.startDate == event.startDate &&
                    $0.endDate == event.endDate && ($0.title == event.title || $0.title == "予定あり")
                }
                let status = SharePolicy.status(link: link, revision: revision(event, mode: link?.mode ?? "detail"),
                                                copy: copy.flatMap(fingerprint), duplicate: duplicate)
                result.append(Entry(eventKey: digest(source, event.calendarItemIdentifier, occurrence),
                                    id: id, target: target, original: event, copy: copy,
                                    status: settings.creationStatus(id: id, otherwise: status), mode: link?.mode ?? ""))
            }
            for (id, link) in settings.links where link.source == source && link.target == target
                && link.end > from && link.start < until && !seen.contains(id) && link.mode != "private" {
                let copy = link.copyID.flatMap { store.calendarItem(withIdentifier: $0) as? EKEvent }
                let moved = (store.calendarItem(withIdentifier: link.original) as? EKEvent).map {
                    $0.calendar.calendarIdentifier != source || $0.startDate >= until || $0.endDate <= from
                } ?? false
                let status = moved ? "conflict" : SharePolicy.status(
                    link: link, revision: nil, copy: copy.flatMap(fingerprint), duplicate: false)
                result.append(Entry(eventKey: id, id: id, target: target, original: nil, copy: copy,
                                    status: status, mode: link.mode))
            }
        }
        return result
    }

    var source: EKCalendar? { lists.first { $0.calendarIdentifier == settings.source } }
    var targets: [EKCalendar] {
        lists.filter { settings.targets.contains($0.calendarIdentifier) && $0.allowsContentModifications }
    }

    func updateRules(_ rules: [SortRule]) {
        let previous = settings.rules
        settings.rules = rules
        do { try save(); refresh() }
        catch { settings.rules = previous; self.error = error.localizedDescription }
    }

    func stageSeries(_ event: EKEvent, action: String) -> Bool {
        guard premium else { offerPremium = true; return false }
        let count = drafts.items.count
        for group in pending {
            guard let next = group.first?.original, next.hasRecurrenceRules,
                  next.calendarItemIdentifier == event.calendarItemIdentifier,
                  next.startDate >= event.startDate,
                  let item = SortPreview.make(group, inbox: self, action: action) else { continue }
            drafts.stage(item)
        }
        return drafts.items.count > count
    }

    func applyRules() {
        guard premium, let rules = settings.rules else { return }
        for group in pending {
            guard let event = group.first?.original, event.endDate > Date(),
                  let rule = rules.first(where: {
                      $0.matches(event.title ?? "", source: settings.source, targets: Set(group.map(\.target)))
                  }), let preview = SortPreview.make(group, inbox: self, action: rule.action) else { continue }
            drafts.stage(preview)
        }
    }

    private func updateReminder() {
        center.removePendingNotificationRequests(withIdentifiers: [reminder])
        guard authorized, settings.notify else { return }
        let conditional = settings.pendingOnly == true
        if conditional && (!premium || pending.isEmpty) { return }
        let content = UNMutableNotificationContent()
        content.title = "共有し忘れはありませんか？"
        content.body = "予定を開いて仕分けを確認しましょう。"
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: 9), repeats: !conditional)
        center.add(UNNotificationRequest(identifier: reminder, content: content, trigger: trigger)) { error in
            if let error { Task { @MainActor in self.error = error.localizedDescription } }
        }
    }

    func refresh() {
        analysis?.cancel()
        analysis = nil
        analyzing = false
        recommended = []
        suggestions = [:]
        authorized = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        rows = []
        lists = []
        guard authorized else { drafts = DraftBatch(); updateReminder(); return }
        do {
            settings = try history.load()
            lists = store.calendars(for: .event)
            rows = entries(in: store)
            if !drafts.items.isEmpty {
                let count = drafts.items.count
                drafts.reconcile(valid: Set(rows.filter { $0.status == "new" }.map(\.key)))
                if count != drafts.items.count && error == nil {
                    error = "予定や共有先が変わったため、該当する仮仕分けを解除しました。"
                }
            }
            recommend()
            updateReminder()
        } catch {
            self.error = "仕分け履歴を読み込めません。\(error.localizedDescription)"
        }
    }

    func configure(source: String, targets: [String], notify: Bool, pendingOnly: Bool) async {
        guard Plan.allows(targets.count, premium: premium), !pendingOnly || premium else {
            offerPremium = true
            return
        }
        do {
            guard !targets.contains(source), !targets.isEmpty,
                  store.calendar(withIdentifier: source) != nil,
                  targets.allSatisfy({ store.calendar(withIdentifier: $0)?.allowsContentModifications == true })
            else { throw failure("個人用と書き込み可能な共有先を選び直してください。") }
            if notify {
                guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                    throw failure("通知が許可されていません。設定アプリで許可するか通知をオフにしてください。")
                }
            }
            let previous = settings
            settings.source = source
            settings.targets = targets
            settings.notify = notify
            settings.pendingOnly = pendingOnly
            do { try save() } catch { settings = previous; throw error }
            refresh()
        } catch { self.error = error.localizedDescription }
    }

    func apply(key: String, action: String) {
        apply([key: action], batch: false)
    }

    func acknowledgeAbsentCopy(key: String) {
        defer { refresh() }
        writeStore.reset()
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess,
              let entry = entries(in: writeStore).first(where: { $0.key == key && $0.status == "unresolved" })
        else { error = "予定または共有先が変わりました。再確認してください。"; return }
        var next = settings
        next.pendingCreates?.remove(entry.id)
        do { try persist(next); settings = next }
        catch { self.error = error.localizedDescription }
    }

    func commitDrafts() {
        apply(drafts.decisions, batch: true)
    }

    private func apply(_ decisions: [String: String], batch: Bool) {
        guard Plan.allows(settings.targets.count, premium: premium) else {
            error = "無料プランでは設定で共有先を1つに絞ってください。既存のコピーは残ります。"
            return
        }
        defer { refresh() }
        var recorded = 0
        do {
            try history.validate()
            // Re-read from an independent store so the agenda keeps valid EventKit objects.
            let store = writeStore
            store.reset()
            guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
                throw failure("カレンダーへのアクセスを許可してください。")
            }
            let selected = entries(in: store).filter { decisions[$0.key] != nil }
            guard let first = selected.first, selected.count == decisions.count,
                  selected.allSatisfy({ batch ? $0.status == "new" : $0.eventKey == first.eventKey }) else {
                throw failure("予定が変わりました。内容を再確認してください。")
            }
            // Validate the whole batch before the first write, including collisions
            // between two new copies that do not exist in EventKit yet.
            var projections = Set<String>()
            let plan = try selected.map { item -> (Entry, String, EKCalendar) in
                guard let action = decisions[item.key], SharePolicy.allows(action, status: item.status),
                      let calendar = store.calendar(withIdentifier: item.target),
                      calendar.allowsContentModifications, item.target != settings.source else {
                    throw failure("予定または権限が変わりました。内容を再確認してください。")
                }
                if batch, action != "private", let original = item.original {
                    let fields = CopyFields(mode: action, title: original.title ?? "", location: original.location)
                    let signature = digest(item.target, fields.title, String(original.startDate.timeIntervalSince1970),
                                           String(original.endDate.timeIntervalSince1970))
                    guard projections.insert(signature).inserted else {
                        throw failure("同じ日時と件名のコピーが重なります。片方を仕分けから外してください。")
                    }
                }
                return (item, action, calendar)
            }
            for (item, action, calendar) in plan {
                let write: (inout Settings) throws -> Void = { next in
                    try self.reflect(item, action: action, calendar: calendar, store: store, settings: &next)
                }
                if item.copy == nil && (action == "detail" || action == "busy") {
                    settings = try settings.commitCreation(id: item.id, persist: persist, write: write)
                } else {
                    var next = settings
                    try write(&next)
                    try persist(next)
                    settings = next
                }
                recorded += 1
            }
            if batch { drafts = DraftBatch(); completed = true }
        } catch {
            self.error = "仕分け結果を保存した件数は共有先ごとに計\(recorded)件です。未保存の予定も反映済みの場合があります。「変更と履歴」と共有先をご確認ください。\n\(error.localizedDescription)"
        }
    }

    private func reflect(_ item: Entry, action: String, calendar: EKCalendar, store: EKEventStore, settings: inout Settings) throws {
        if let copy = item.copy {
            guard copy.calendar.calendarIdentifier == item.target,
                  let stamp = fingerprint(copy), stamp == settings.links[item.id]?.fingerprint else {
                throw failure("共有先で変更されました。操作を中止しました。")
            }
        }
        if action == "remove" || action == "private", let copy = item.copy {
            try store.remove(copy, span: .thisEvent)
        }
        guard let original = item.original else {
            settings.links.removeValue(forKey: item.id)
            return
        }
        var link = Link(source: settings.source, target: item.target, original: original.calendarItemIdentifier,
                        start: original.startDate, end: original.endDate, mode: action,
                        revision: revision(original, mode: action))
        if action != "private" {
            let fields = CopyFields(mode: action, title: original.title ?? "", location: original.location)
            let copy = item.copy ?? EKEvent(eventStore: store)
            copy.calendar = calendar
            copy.title = fields.title
            copy.structuredLocation = nil
            copy.location = fields.location
            copy.isAllDay = original.isAllDay
            copy.timeZone = original.timeZone
            copy.startDate = original.startDate
            copy.endDate = original.endDate
            try store.save(copy, span: .thisEvent)
            link.copyID = copy.calendarItemIdentifier
            link.fingerprint = fingerprint(copy)
        }
        settings.recordPreference(title: original.title ?? "", target: item.target, action: action)
        if recommended.contains(where: { $0.first?.eventKey == item.eventKey }) {
            var seen = (settings.reviewedToday ?? [:]).filter { Calendar.current.isDateInToday($0.value) }
            seen[item.eventKey] = Date()
            settings.reviewedToday = seen
        }
        settings.links[item.id] = link
    }
}

extension Inbox {
    private func preferenceKey(_ event: EKEvent, target: String) -> String {
        settings.preferenceKey(title: event.title ?? "", target: target)
    }

    private func recommend() {
        let now = Date()
        let calendar = Calendar.current
        let groups = pending
        // Older installs only have per-occurrence links. Reuse decisions still in view
        // without persisting event titles or changing the existing link format.
        var preferences = settings.preferences ?? [:]
        for row in rows.sorted(by: { ($0.original?.startDate ?? .distantPast) > ($1.original?.startDate ?? .distantPast) }) {
            guard ["private", "busy", "detail"].contains(row.status),
                  let event = row.original, !(event.title ?? "").isEmpty else { continue }
            let key = preferenceKey(event, target: row.target)
            if preferences[key] == nil { preferences[key] = row.mode }
        }
        let candidates = groups.compactMap { group -> Candidate? in
            guard let first = group.first, let event = first.original, event.endDate > now else { return nil }
            let prior = group.compactMap { preferences[preferenceKey(event, target: $0.target)] }
            return Candidate(id: first.eventKey,
                series: event.hasRecurrenceRules || event.isDetached ? event.calendarItemIdentifier : nil,
                title: event.title ?? "", start: event.startDate, end: event.endDate,
                allDay: event.isAllDay, previous: prior)
        }
        let pool = Candidate.shortlist(candidates)
        var scores: [String: Suggestion] = [:]
        var uncertain: [(Candidate, Suggestion?, String)] = []
        for item in pool {
            switch item.assess(now: now, calendar: calendar) {
            case .skip: continue
            case .recommend(let suggestion): scores[item.id] = suggestion
            case .uncertain(let fallback):
                scores[item.id] = fallback
                let key = digest(item.id, item.title, String(item.start.timeIntervalSince1970),
                                 String(item.end.timeIntervalSince1970), String(item.allDay), calendar.timeZone.identifier)
                if let cached = predictions[key] {
                    scores[item.id] = cached.value
                } else {
                    uncertain.append((item, fallback, key))
                }
            }
        }
        let consumed = settings.reviewedToday?.filter { calendar.isDate($0.value, inSameDayAs: now) }.count ?? 0
        let remaining = Plan.remaining(consumed, premium: premium)
        func publish(_ ratings: [String: Suggestion]) {
            let index = Dictionary(uniqueKeysWithValues: groups.compactMap { group in
                group.first.map { ($0.eventKey, group) }
            })
            suggestions = ratings
            recommended = Candidate.ranked(pool, suggestions: ratings, limit: remaining).compactMap { index[$0.id] }
        }
        publish(scores)
        guard remaining > 0, !uncertain.isEmpty, LocalClassifier.available else { return }
        if predictions.count > 256 { predictions.removeAll() }
        let batch = uncertain.sorted { ($0.1?.score ?? 0) > ($1.1?.score ?? 0) }.prefix(8)
        analyzing = true
        analysis = Task {
            for (item, fallback, key) in batch {
                do {
                    try Task.checkCancellation()
                    let result = try await LocalClassifier.classify(item, fallback: fallback)
                    try Task.checkCancellation()
                    predictions[key] = Prediction(value: result)
                    scores[item.id] = result
                } catch {
                    if Task.isCancelled { return }
                    break
                }
            }
            guard !Task.isCancelled else { return }
            publish(scores)
            analyzing = false
        }
    }
}
