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
    @State private var scrollRequest = 0
    @State private var date = Date()
    @State private var query = ""
    @State private var events: [EKEvent] = []
    @State private var grouped: [Date: [EKEvent]] = [:]
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editor: EditSession?

    private var calendars: [EKCalendar] { [source] + targets }
    private var interval: DateInterval {
        calendar.dateInterval(of: .weekOfYear, for: date)!
    }

    private var days: [Date] {
        let count = calendar.dateComponents([.day], from: interval.start, to: interval.end).day ?? 1
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: interval.start) }
    }

    private func load() {
        defer { regroup() }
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

    private func regroup() {
        let filtered = events.filter { event in
            query.isEmpty || [event.title, event.location, event.calendar.title]
                .contains { $0?.localizedStandardContains(query) == true }
        }
        grouped = AgendaIndex.group(filtered, in: interval, calendar: calendar) {
            ($0.startDate, $0.endDate)
        }
    }

    private var agendaDays: [Date] {
        if !query.isEmpty { return grouped.keys.sorted() }
        return days
    }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                weekHeader
                agenda
                    .onChange(of: scrollRequest) { scroll(to: date, using: proxy) }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("今週") {
                        query = ""
                        date = .now
                        scrollRequest += 1
                    }
                }
                ToolbarItem(placement: .principal) {
                    Text(interval.start..<(days.last ?? interval.end), format: .interval.year().month().day())
                        .font(.headline).lineLimit(1).minimumScaleFactor(0.65)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("個人予定を追加", systemImage: "plus", action: add)
                        .disabled(!source.allowsContentModifications)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "この週の予定を検索")
        .onChange(of: query) { regroup() }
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

    private func scroll(to date: Date, using proxy: ScrollViewProxy) {
        let day = calendar.startOfDay(for: date)
        withAnimation { proxy.scrollTo(day, anchor: .top) }
    }

    private var weekHeader: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                jump(-1)
                grid.frame(width: max(0, geometry.size.width - 88))
                jump(1)
            }
            .dynamicTypeSize(...DynamicTypeSize.large)
            .frame(height: geometry.size.height)
        }
        .frame(height: 84)
        .overlay(alignment: .bottom) { Divider() }
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { gesture in
            let delta = gesture.translation
            if abs(delta.width) > max(55, abs(delta.height) * 2) {
                move(delta.width < 0 ? 1 : -1)
            }
        })
        .buttonStyle(.plain)
    }

    private var agenda: some View {
        ScrollView {
            VStack(spacing: 0) {
                if !query.isEmpty && grouped.isEmpty {
                    Text("一致する予定はありません").foregroundStyle(.secondary).padding()
                }
                ForEach(agendaDays, id: \.self) { day in
                    daySection(day).id(day)
                }
            }
            .padding(.horizontal)
        }
        .id(interval.start)
    }

    private func daySection(_ day: Date) -> some View {
        let items = grouped[day] ?? []
        let selected = calendar.isDate(day, inSameDayAs: date)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(day, format: .dateTime.month().day().weekday(.wide))
                    .font(.headline)
                    .foregroundStyle(selected ? Color.iris : .primary)
                if calendar.isDateInToday(day) {
                    Text("今日").font(.caption.bold()).foregroundStyle(Color.iris)
                }
                Spacer()
                Text(items.isEmpty ? "予定なし" : "\(items.count)件")
                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            ForEach(items, id: \.self) { event in
                if event.calendar.calendarIdentifier == source.calendarIdentifier && source.allowsContentModifications {
                    Button { editor = EditSession(event: event) } label: {
                        row(event, on: day)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("予定を編集")
                } else {
                    row(event, on: day)
                }
            }
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var grid: some View {
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
            ForEach(0..<7, id: \.self) { index in
                let weekday = (calendar.firstWeekday - 1 + index) % 7
                Text(["日", "月", "火", "水", "木", "金", "土"][weekday])
                    .font(.caption.bold())
                    .foregroundStyle(weekday == 0 ? Color.red : weekday == 6 ? .blue : .secondary)
            }
            ForEach(days, id: \.self) { day in
                dayButton(day)
            }
        }
    }

    private func dayButton(_ day: Date) -> some View {
        let selected = calendar.isDate(day, inSameDayAs: date)
        let today = calendar.isDateInToday(day)
        let items = grouped[day] ?? []
        let ids = Set(items.map { $0.calendar.calendarIdentifier })
        let weekday = calendar.component(.weekday, from: day)
        let ink: Color = weekday == 1 ? .red : weekday == 7 ? .blue : .primary
        return Button {
            query = ""
            date = day
            scrollRequest += 1
        } label: {
            VStack(spacing: 3) {
                Text(String(calendar.component(.day, from: day)))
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
            .background(selected ? Color.iris.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(day, format: .dateTime.month().day().weekday()))
        .accessibilityValue("予定\(items.count)件")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func tint(_ event: EKEvent) -> Color {
        event.calendar.cgColor.map { Color(cgColor: $0) } ?? .iris
    }

    private func move(_ direction: Int) {
        date = calendar.date(byAdding: .weekOfYear, value: direction, to: date) ?? date
    }

    private func jump(_ direction: Int) -> some View {
        Button {
            move(direction)
        } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .frame(width: 44, height: 44)
                .accessibilityLabel(direction < 0 ? "前の週" : "次の週")
        }
    }

    private func row(_ event: EKEvent, on day: Date) -> some View {
        let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                if event.isAllDay {
                    Text("終日")
                } else {
                    if event.startDate < day { Text("前日から") }
                    else { Text(event.startDate, format: .dateTime.hour().minute()) }
                    if event.endDate > event.startDate {
                        Group {
                            if event.endDate > next { Text("翌日へ") }
                            else if event.endDate == next { Text("24:00") }
                            else { Text(event.endDate, format: .dateTime.hour().minute()) }
                        }.font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .font(.subheadline.weight(.medium).monospacedDigit())
            .frame(minWidth: 58, alignment: .leading)
            VStack(alignment: .leading, spacing: 5) {
                Text(event.title ?? "名称未設定").font(.headline)
                Text(event.calendar.title).font(.caption).foregroundStyle(.secondary)
                if let location = event.location, !location.isEmpty {
                    Label(location, systemImage: "mappin").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.leading, 12)
            .overlay(alignment: .leading) { Capsule().fill(tint(event)).frame(width: 4) }
        }
        .padding(.vertical, 5)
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
