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
    @State private var grouped: [Date: [EKEvent]] = [:]
    @AppStorage("compactMonth") private var compact = false
    @Environment(\.dynamicTypeSize) private var typeSize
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
        return period == .weekOfYear ? days : [calendar.startOfDay(for: date)]
    }

    var body: some View {
        List {
            VStack(spacing: 10) {
                HStack {
                    Text(date, format: .dateTime.year().month(.wide))
                        .font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.65)
                    Spacer()
                    jump(-1)
                    jump(1)
                }
                if period != .day { grid }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { gesture in
                let delta = gesture.translation
                if abs(delta.width) > max(55, abs(delta.height) * 2) {
                    move(delta.width < 0 ? 1 : -1)
                }
            })
            .overlay(alignment: .bottom) {
                Rectangle().fill(.quaternary).frame(height: 1).offset(y: 6)
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 10, trailing: 12))
            .listRowSeparator(.hidden)
            if !query.isEmpty && grouped.isEmpty {
                Text("一致する予定はありません").foregroundStyle(.secondary)
            }
            ForEach(agendaDays, id: \.self) { day in
                let items = grouped[day] ?? []
                Section {
                    if items.isEmpty {
                        Text("予定はありません")
                            .foregroundStyle(.secondary)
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
                } header: {
                    HStack {
                        Text(day, format: .dateTime.month().day().weekday(.wide))
                            .font(.headline).foregroundStyle(.primary)
                        Spacer()
                        Text("\(items.count)件").font(.subheadline.monospacedDigit())
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationBarTitleDisplayMode(.inline)

        .searchable(text: $query, prompt: "表示期間内の件名・場所・カレンダー")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("今日") { date = .now }
            }
            ToolbarItem(placement: .principal) {
                Picker("表示期間", selection: $period) {
                    Text("月").tag(Calendar.Component.month)
                    Text("週").tag(Calendar.Component.weekOfYear)
                    Text("日").tag(Calendar.Component.day)
                }
                .pickerStyle(.segmented).frame(width: 126)
            }
            if period == .month {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(compact ? "予定名を表示" : "コンパクト表示",
                           systemImage: compact ? "list.bullet.rectangle" : "square.grid.3x3") {
                        compact.toggle()
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("個人予定を追加", systemImage: "plus", action: add)
                    .disabled(!source.allowsContentModifications)
            }
        }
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

    private var grid: some View {
        let offset = (calendar.component(.weekday, from: interval.start) - calendar.firstWeekday + 7) % 7
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
            ForEach(0..<7, id: \.self) { index in
                let weekday = (calendar.firstWeekday - 1 + index) % 7
                Text(["日", "月", "火", "水", "木", "金", "土"][weekday])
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
        let detailed = period == .month && !compact && !typeSize.isAccessibilitySize
        let selected = calendar.isDate(day, inSameDayAs: date)
        let today = calendar.isDateInToday(day)
        let items = grouped[day] ?? []
        let ids = Set(items.map { $0.calendar.calendarIdentifier })
        let weekday = calendar.component(.weekday, from: day)
        let ink: Color = weekday == 1 ? .red : weekday == 7 ? .blue : .primary
        return Button {
            query = ""
            date = day
            if period == .weekOfYear { period = .day }
        } label: {
            VStack(spacing: 3) {
                Text(String(calendar.component(.day, from: day)))
                    .font(.body.weight(selected || today ? .bold : .regular))
                    .foregroundStyle(selected ? Color.white : today ? .iris : ink)
                    .frame(minWidth: 32, minHeight: 32)
                    .background(selected ? Color.irisButton : .clear, in: Circle())
                    .overlay { if today { Circle().stroke(Color.iris, lineWidth: 1.5) } }
                if detailed {
                    VStack(spacing: 2) {
                        if let first = items.first { chip(first) }
                        if items.count == 2 {
                            chip(items[1])
                        } else if items.count > 2 {
                            Text("+\(items.count - 1)").font(.caption2.bold()).foregroundStyle(.secondary)
                        }
                    }
                    .frame(height: 32, alignment: .top)
                } else {
                    HStack(spacing: 2) {
                        ForEach(calendars.filter { ids.contains($0.calendarIdentifier) }.prefix(4), id: \.calendarIdentifier) { cal in
                            Circle().fill(cal.cgColor.map { Color(cgColor: $0) } ?? .iris)
                                .frame(width: 5, height: 5)
                        }
                    }.frame(height: 5)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(selected ? Color.iris.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 9))
            .overlay(alignment: .top) { if detailed { Rectangle().fill(.quaternary).frame(height: 1) } }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(day, format: .dateTime.month().day().weekday()))
        .accessibilityValue("予定\(items.count)件")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func tint(_ event: EKEvent) -> Color {
        event.calendar.cgColor.map { Color(cgColor: $0) } ?? .iris
    }

    private func chip(_ event: EKEvent) -> some View {
        Text(event.title ?? "名称未設定")
            .font(.system(size: 11, weight: .medium))
            .lineLimit(1).truncationMode(.tail)
            .padding(.leading, 4)
            .frame(maxWidth: .infinity, minHeight: 15, alignment: .leading)
            .background(tint(event).opacity(0.18))
            .overlay(alignment: .leading) { Rectangle().fill(tint(event)).frame(width: 2) }
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .padding(.horizontal, 1)
    }

    private func move(_ direction: Int) {
        date = calendar.date(byAdding: period, value: direction, to: date) ?? date
    }

    private func jump(_ direction: Int) -> some View {
        Button {
            move(direction)
        } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .frame(width: 44, height: 44)
                .accessibilityLabel(direction < 0 ? "前へ" : "次へ")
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
