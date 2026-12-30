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
    @State private var period: Calendar.Component = .month
    @State private var query = ""
    @State private var events: [EKEvent] = []
    @State private var editor: EditSession?

    private var calendars: [EKCalendar] { [source] + targets }
    private var interval: DateInterval {
        calendar.dateInterval(of: period, for: date)!
    }

    private var days: [Date] {
        let count = calendar.dateComponents([.day], from: interval.start, to: interval.end).day ?? 1
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: interval.start) }
    }

    private func load() {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            events = []
            return
        }
        let start = interval.start
        let end = interval.end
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

    private var agendaDays: [Date] {
        if !query.isEmpty { return days.filter { !matches($0).isEmpty } }
        return period == .weekOfYear ? days : [calendar.startOfDay(for: date)]
    }

    var body: some View {
        List {
            VStack(spacing: 10) {
                HStack {
                    Text(date, format: .dateTime.year().month(.wide))
                        .font(.title2.bold())
                    Spacer()
                    jump(-1)
                    Button("今日") { date = .now }
                        .font(.subheadline.bold())
                        .frame(minWidth: 44, minHeight: 44)
                        .background(Color.iris.opacity(0.1), in: Capsule())
                    jump(1)
                }
                Picker("表示期間", selection: $period) {
                    Text("月").tag(Calendar.Component.month)
                    Text("週").tag(Calendar.Component.weekOfYear)
                    Text("日").tag(Calendar.Component.day)
                }
                .pickerStyle(.segmented)
                if period != .day { grid }
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 10, trailing: 12))
            .listRowSeparator(.hidden)
            if !query.isEmpty && !days.contains(where: { !matches($0).isEmpty }) {
                Text("一致する予定はありません").foregroundStyle(.secondary)
            }
            ForEach(agendaDays, id: \.self) { day in
                let items = matches(day)
                Section {
                    if items.isEmpty {
                        Text("予定はありません")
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
                    Text(day, format: .dateTime.month().day().weekday(.wide))
                        .font(.headline).foregroundStyle(.primary)
                }
            }
        }
        .listStyle(.plain)
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle("カレンダー")
        .searchable(text: $query, prompt: "表示期間内の件名・場所・カレンダー")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("個人予定を追加", systemImage: "plus", action: add)
                    .disabled(!source.allowsContentModifications)
            }
        }
        .onChange(of: interval, initial: true) { load() }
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

    private var grid: some View {
        let offset = (calendar.component(.weekday, from: interval.start) - calendar.firstWeekday + 7) % 7
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
            ForEach(0..<7, id: \.self) { index in
                let weekday = (calendar.firstWeekday - 1 + index) % 7
                Text(calendar.veryShortStandaloneWeekdaySymbols[weekday])
                    .font(.caption.bold())
                    .foregroundStyle(weekday == 0 ? Color.red : weekday == 6 ? .blue : .secondary)
            }
            ForEach(0..<offset, id: \.self) { _ in Color.clear.frame(height: 1) }
            ForEach(days, id: \.self) { day in
                dayButton(day)
            }
        }
    }

    private func dayButton(_ day: Date) -> some View {
        let selected = calendar.isDate(day, inSameDayAs: date)
        let today = calendar.isDateInToday(day)
        let items = matches(day)
        let ids = Set(items.map { $0.calendar.calendarIdentifier })
        let weekday = calendar.component(.weekday, from: day)
        let ink: Color = weekday == 1 ? .red : weekday == 7 ? .blue : .primary
        return Button {
            query = ""
            date = day
            if period == .weekOfYear { period = .day }
        } label: {
            VStack(spacing: 3) {
                Text(day, format: .dateTime.day())
                    .font(.body.weight(selected || today ? .bold : .regular))
                    .foregroundStyle(selected ? Color.white : today ? .iris : ink)
                    .frame(minWidth: 32, minHeight: 32)
                    .background(selected ? Color.irisButton : .clear, in: Circle())
                    .overlay { if today { Circle().stroke(Color.iris, lineWidth: 1.5) } }
                HStack(spacing: 2) {
                    ForEach(calendars.filter { ids.contains($0.calendarIdentifier) }.prefix(4), id: \.calendarIdentifier) { cal in
                        Circle().fill(cal.cgColor.map { Color(cgColor: $0) } ?? .iris)
                            .frame(width: 5, height: 5)
                    }
                }.frame(height: 5)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(day, format: .dateTime.month().day().weekday()))
        .accessibilityValue("予定\(items.count)件")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func jump(_ direction: Int) -> some View {
        Button {
            date = calendar.date(byAdding: period, value: direction, to: date) ?? date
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
