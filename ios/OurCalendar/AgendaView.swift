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
    @State private var focusedEvent: EKEvent?
    @State private var details = false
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

    var body: some View {
        VStack(spacing: 0) {
            weekHeader
            if query.isEmpty {
                if grouped.values.joined().contains(where: { $0.isAllDay }) { allDay }
                timeline.simultaneousGesture(weekSwipe)
            } else {
                ScrollView {
                    if grouped.isEmpty { Text("一致する予定はありません").padding() }
                    ForEach(grouped.keys.sorted(), id: \.self) { day in daySection(day) }
                }.padding(.horizontal)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("今週") {
                    query = ""
                    date = .now
                }
            }
            ToolbarItem(placement: .principal) {
                HStack(spacing: 0) {
                    jump(-1)
                    VStack(spacing: 1) {
                        Text(weekYear)
                            .font(.caption2).foregroundStyle(.secondary)
                        Text(weekTitle).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    jump(1)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("個人予定を追加", systemImage: "plus", action: add)
                    .disabled(!source.allowsContentModifications)
            }
        }
        .sheet(isPresented: $details) {
            ScrollViewReader { proxy in
                ScrollView { daySection(calendar.startOfDay(for: date)).padding() }
                    .onAppear {
                        if let focusedEvent { proxy.scrollTo(focusedEvent, anchor: .center) }
                    }
            }
                .onDisappear { focusedEvent = nil }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .sheet(item: $editor, onDismiss: load) { session in editView(session) }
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
        .sheet(item: Binding(get: { details ? nil : editor }, set: { editor = $0 }), onDismiss: load) { session in
            editView(session)
        }
    }

    private func editView(_ session: EditSession) -> some View {
        PersonalEventEditor(store: store, event: session.event) { action in
            editor = nil
            if action != .canceled { onChange() }
        }
        .interactiveDismissDisabled()
    }

    private var weekYear: String {
        let first = calendar.component(.year, from: interval.start)
        let last = calendar.component(.year, from: days.last ?? interval.start)
        return first == last ? "\(first)年" : "\(first) – \(last)年"
    }

    private var weekTitle: String {
        func label(_ day: Date) -> String {
            "\(calendar.component(.month, from: day))/\(calendar.component(.day, from: day))"
        }
        return label(interval.start) + " – " + label(days.last ?? interval.end)
    }

    private let gutter: CGFloat = 40
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var hour: CGFloat { sizeClass == .regular ? 78 : 60 }

    private func minute(_ time: Date) -> Int {
        calendar.component(.hour, from: time) * 60 + calendar.component(.minute, from: time)
    }

    private func open(_ day: Date, event: EKEvent? = nil) {
        focusedEvent = event
        date = day
        details = true
    }

    private var allDay: some View {
        HStack(spacing: 0) {
            Text("終日").font(.caption2).frame(width: gutter)
            ForEach(days, id: \.self) { day in
                let items = (grouped[day] ?? []).filter(\.isAllDay)
                Button { open(day) } label: {
                    VStack {
                        if let event = items.first {
                            Text(event.title ?? "終日").lineLimit(1)
                                .padding(2).background(tint(event).opacity(0.22), in: RoundedRectangle(cornerRadius: 4))
                            if items.count > 1 { Text("+\(items.count - 1)") }
                        }
                    }.frame(maxWidth: .infinity)
                }
            }
        }.font(.caption2).buttonStyle(.plain).padding(.vertical, 4)
    }

    private var timeline: some View {
        ScrollViewReader { proxy in
            ScrollView {
                ZStack(alignment: .topLeading) {
                    VStack(spacing: 0) {
                        ForEach(0..<24, id: \.self) { h in
                            HStack(alignment: .top, spacing: 0) {
                                Text(String(format: "%02d:00", h)).font(.system(size: 10).monospacedDigit())
                                    .foregroundStyle(.secondary).frame(width: gutter).offset(y: -6)
                                Rectangle().fill(Color.secondary.opacity(0.2)).frame(height: 1)
                            }.frame(height: hour, alignment: .top).id(h)
                        }
                    }
                    HStack(spacing: 0) {
                        ForEach(days, id: \.self) { day in column(day) }
                    }.padding(.leading, gutter).frame(height: hour * 24)
                }.padding(.vertical, 10)
            }.onAppear { proxy.scrollTo(8, anchor: UnitPoint(x: 0, y: 0.025)) }
        }
    }

    private func column(_ day: Date) -> some View {
        let items = (grouped[day] ?? []).filter { !$0.isAllDay }
        let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day
        let slots = HourSlot.layout(items.map {
            ($0.startDate < day ? 0 : minute($0.startDate), $0.endDate >= next ? 1440 : minute($0.endDate))
        })
        return GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle()).onTapGesture { open(day) }
                ForEach(slots) { slot in
                    let event = items[slot.id]
                    let width = geo.size.width / CGFloat(slot.lanes)
                    Button { open(day, event: event) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            if width >= 39 && slot.end - slot.start >= 38 {
                                Text(String(format: "%d:%02d", slot.start / 60, slot.start % 60))
                                    .font(.system(size: width >= 80 ? 13 : 10, weight: .semibold).monospacedDigit())
                                    .lineLimit(1).minimumScaleFactor(0.8)
                            }
                            Text(event.title ?? "予定")
                                .font(.system(size: width >= 80 ? 15 : 11, weight: .medium))
                                .multilineTextAlignment(.leading)
                        }
                            .padding(.leading, 4).padding(.trailing, 1).padding(.vertical, 2)
                            .frame(width: max(1, width - 2), height: max(1, CGFloat(slot.end - slot.start) * hour / 60 - 1), alignment: .topLeading)
                            .background(tint(event).opacity(0.23))
                            .overlay(alignment: .leading) { Rectangle().fill(tint(event)).frame(width: 2) }
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }.buttonStyle(.plain)
                    .accessibilityLabel(Text(event.title ?? "予定"))
                    .accessibilityValue(Text(event.startDate..<max(event.endDate, event.startDate), format: .interval.hour().minute()))
                    .offset(x: width * CGFloat(slot.lane) + 1, y: CGFloat(slot.start) * hour / 60)
                }
                if calendar.isDateInToday(day) {
                    TimelineView(.everyMinute) { context in
                        Rectangle().fill(.red).frame(height: 1.5)
                            .offset(y: CGFloat(minute(context.date)) * hour / 60)
                    }.allowsHitTesting(false)
                }
            }
        }
        .background(calendar.isDateInToday(day) ? Color.iris.opacity(0.05) : .clear)
        .overlay(alignment: .leading) { Divider() }
    }

    private var weekHeader: some View {
        grid.padding(.leading, gutter).padding(.vertical, 6)
        .dynamicTypeSize(...DynamicTypeSize.large)
        .overlay(alignment: .bottom) { Divider() }
        .contentShape(Rectangle())
        .simultaneousGesture(weekSwipe)
        .buttonStyle(.plain)
    }

    private var weekSwipe: some Gesture {
        DragGesture(minimumDistance: 30).onEnded { gesture in
            let delta = gesture.translation
            if abs(delta.width) > max(55, abs(delta.height) * 2) {
                move(delta.width < 0 ? 1 : -1)
            }
        }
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
                Group {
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
                .background {
                    if details && event === focusedEvent {
                        RoundedRectangle(cornerRadius: 12).fill(Color.iris.opacity(0.12)).padding(-4)
                    }
                }
                .id(event)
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
        let colors = items.reduce(into: [EKCalendar]()) { result, event in
            if !result.contains(event.calendar) { result.append(event.calendar) }
        }
        let weekday = calendar.component(.weekday, from: day)
        let ink: Color = weekday == 1 ? .red : weekday == 7 ? .blue : .primary
        return Button {
            query = ""
            open(day)
        } label: {
            VStack(spacing: 3) {
                Text(String(calendar.component(.day, from: day)))
                    .font(.body.weight(selected || today ? .bold : .regular))
                    .foregroundStyle(selected ? Color.white : today ? .iris : ink)
                    .frame(minWidth: 32, minHeight: 32)
                    .background(selected ? Color.irisButton : .clear, in: Circle())
                    .overlay { if today { Circle().stroke(Color.iris, lineWidth: 1.5) } }
                HStack(spacing: 2) {
                    ForEach(colors.prefix(4), id: \.calendarIdentifier) { cal in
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
