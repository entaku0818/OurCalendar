import SwiftUI
import EventKit
import EventKitUI

struct AgendaView: View {
    let store: EKEventStore
    let source: EKCalendar
    let targets: [EKCalendar]
    let onChange: () -> Void

    @Environment(\.calendar) private var calendar
    @Environment(\.scenePhase) private var scenePhase
    @State private var date = Date()
    @State private var week = false
    @State private var showMonth = false
    @State private var query = ""
    @State private var events: [EKEvent] = []
    @State private var editor: EditSession?

    private var calendars: [EKCalendar] { [source] + targets }
    private var days: [Date] {
        let start = calendar.dateInterval(of: week ? .weekOfYear : .day, for: date)?.start ?? date
        return (0..<(week ? 7 : 1)).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    private func load() {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess,
              let start = days.first, let last = days.last,
              let end = calendar.date(byAdding: .day, value: 1, to: last) else {
            events = []
            return
        }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
        events = store.events(matching: predicate)
            .filter { $0.status != .canceled }
            .sorted { $0.compareStartDate(with: $1) == .orderedAscending }
    }

    private func matches(_ day: Date) -> [EKEvent] {
        guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return [] }
        return events.filter { event in
            guard event.startDate < next, event.endDate > day || event.startDate == day else { return false }
            return query.isEmpty || [event.title, event.location, event.calendar.title]
                .contains { $0?.localizedStandardContains(query) == true }
        }
    }

    var body: some View {
        List {
            Section {
                Picker("表示期間", selection: $week) {
                    Text("日").tag(false)
                    Text("週").tag(true)
                }
                .pickerStyle(.segmented)
                DisclosureGroup("月から日付を選択", isExpanded: $showMonth) {
                    DatePicker("表示日", selection: $date, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                }
                HStack {
                    jump(-1)
                    Spacer()
                    DatePicker("表示日", selection: $date, displayedComponents: .date).labelsHidden()
                    Button("今日") { date = .now }
                    Spacer()
                    jump(1)
                }
                .buttonStyle(.borderless)
            } footer: {
                Text("個人予定はタップで編集できます。共有先の予定は閲覧のみです。")
            }
            ForEach(days, id: \.self) { day in
                let items = matches(day)
                Section {
                    if items.isEmpty {
                        Text(query.isEmpty ? "予定はありません" : "一致する予定はありません")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(items, id: \.self) { event in
                        if event.calendar.calendarIdentifier == source.calendarIdentifier && source.allowsContentModifications {
                            Button { editor = EditSession(event: event) } label: {
                                row(event)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("予定を編集")
                        } else {
                            row(event)
                        }
                    }
                } header: {
                    Text(day, format: .dateTime.month().day().weekday())
                }
            }
        }
        .navigationTitle("カレンダー")
        .searchable(text: $query, prompt: "表示期間内の件名・場所・カレンダー")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("個人予定を追加", systemImage: "plus", action: add)
                    .disabled(!source.allowsContentModifications)
            }
        }
        .onChange(of: days, initial: true) { load() }
        .onChange(of: calendars.map(\.calendarIdentifier)) { load() }
        .onChange(of: scenePhase) { if scenePhase == .active { load() } }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged, object: store)) { _ in
            if editor == nil { load() }
        }
        .sheet(item: $editor, onDismiss: load) { session in
            PersonalEventEditor(store: store, event: session.event) { action in
                editor = nil
                if action != .canceled { onChange() }
            }
            .interactiveDismissDisabled()
        }
    }

    private func jump(_ direction: Int) -> some View {
        Button {
            date = calendar.date(byAdding: .day, value: direction * days.count, to: date) ?? date
        } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .frame(width: 44, height: 44)
                .accessibilityLabel(direction < 0 ? "前へ" : "次へ")
        }
    }

    private func row(_ event: EKEvent) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(event.calendar.title)
            } icon: {
                Circle()
                    .fill(event.calendar.cgColor.map { Color(cgColor: $0) } ?? .accentColor)
                    .frame(width: 10, height: 10)
            }
                .foregroundStyle(.secondary)
                .font(.caption)
            Text(event.title ?? "名称未設定").font(.headline)
            if event.isAllDay {
                Text("終日")
            } else if event.endDate > event.startDate {
                Text(event.startDate..<event.endDate, format: .interval.month().day().hour().minute())
            } else {
                Text(event.startDate, style: .time)
            }
            if let location = event.location, !location.isEmpty {
                Text(location).foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func add() {
        let event = EKEvent(eventStore: store)
        event.calendar = source
        event.startDate = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: date) ?? date
        event.endDate = event.startDate.addingTimeInterval(3600)
        editor = EditSession(event: event)
    }
}

private struct EditSession: Identifiable {
    let id = UUID()
    let event: EKEvent
}

private struct PersonalEventEditor: UIViewControllerRepresentable {
    let store: EKEventStore
    let event: EKEvent
    let finish: (EKEventEditViewAction) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish) }

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let controller = EKEventEditViewController()
        controller.eventStore = store
        controller.event = event
        controller.editViewDelegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: EKEventEditViewController, context: Context) {}

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let finish: (EKEventEditViewAction) -> Void
        init(_ finish: @escaping (EKEventEditViewAction) -> Void) { self.finish = finish }

        func eventEditViewController(_ controller: EKEventEditViewController,
                                     didCompleteWith action: EKEventEditViewAction) {
            finish(action)
        }
    }
}
