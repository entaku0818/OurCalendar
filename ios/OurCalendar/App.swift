import SwiftUI
import EventKit

@main
struct OurCalendarApp: App {
    private let runningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    @StateObject private var purchases = PremiumStore()
    @StateObject private var inbox = Inbox()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if !inbox.authorized {
                    ContentUnavailableView {
                        CalendarSky(hour: 9).frame(height: 145).clipShape(RoundedRectangle(cornerRadius: 24))
                        Text("家族に伝える予定を選ぼう").font(.title2.bold())
                    } description: {
                        Text("カレンダーへのフルアクセスを許可すると、共有の候補が表示されます。最後に確定するまで予定は書き込みません。")
                    } actions: {
                        Button("カレンダーへのアクセスを許可") {
                            Task {
                                do {
                                    if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
                                        _ = try await inbox.store.requestFullAccessToEvents()
                                    } else if let url = URL(string: UIApplication.openSettingsURLString) {
                                        await UIApplication.shared.open(url)
                                    }
                                    inbox.refresh()
                                } catch { inbox.error = error.localizedDescription }
                            }
                        }.buttonStyle(.borderedProminent)
                        Button("購入の復元・管理") { inbox.offerPremium = true }
                    }
                } else if let source = inbox.source, !inbox.targets.isEmpty {
                    TabView {
                        NavigationStack { QueueView(inbox: inbox) }
                            .tabItem { Label("仕分け", systemImage: "tray") }
                            .badge(inbox.remaining.count)
                        NavigationStack {
                            AgendaView(store: inbox.store, source: source, targets: inbox.targets, onChange: inbox.refresh)
                        }.tabItem { Label("カレンダー", systemImage: "calendar") }
                        NavigationStack { Preferences(inbox: inbox) }
                            .tabItem { Label("設定", systemImage: "gearshape") }
                    }
                } else {
                    NavigationStack { Preferences(inbox: inbox) }
                }
            }
            .sheet(isPresented: $inbox.offerPremium) { PremiumView().environmentObject(purchases) }
            .task { if !runningTests { await purchases.observe() } }
            .task(id: phase) {
                guard !runningTests, phase == .active else { return }
                await purchases.refresh()
            }
            .onChange(of: purchases.premium) {
                inbox.premium = purchases.premium
                inbox.refresh()
            }
            .tint(Color.iris)
            .environment(\.locale, Locale(identifier: "ja_JP"))
            .onChange(of: phase, initial: true) { _, value in
                if value == .active { inbox.refresh() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged).receive(on: RunLoop.main)) { _ in
                if phase == .active { inbox.refresh() }
            }
            .alert("お知らせ", isPresented: Binding(get: { inbox.error != nil }, set: { if !$0 { inbox.error = nil } })) {
                Button("閉じる") { inbox.error = nil }
            } message: { Text(inbox.error ?? "") }
        }
    }
}

extension EKCalendar {
    var displayName: String { "\(title)（\(source?.title ?? "")）· \(calendarIdentifier.suffix(4))" }
}

extension Inbox {
    func destinationName(_ id: String) -> String {
        guard let list = targets.first(where: { $0.calendarIdentifier == id }) else { return "不明" }
        let ambiguous = lists.contains { $0.calendarIdentifier != id && $0.title == list.title }
        return ambiguous ? list.displayName : list.title
    }
}

struct Preferences: View {
    @ObservedObject var inbox: Inbox
    @State private var source = ""
    @State private var targets = Set<String>()
    @State private var notify = false
    @State private var saving = false
    @State private var pendingOnly = false
    @State private var keyword = ""
    @State private var mode = "busy"

    var body: some View {
        Form {
            Section {
                Button { inbox.offerPremium = true } label: {
                    Label(inbox.premium ? "プレミアム利用中・購入管理" : "プレミアムを見る・購入を復元", systemImage: "crown")
                }
                Label(inbox.premium ? "おすすめの件数制限はありません。" : "おすすめは1日5件まで。手動の仕分けは無制限です。", systemImage: "sparkles")
                    .font(.subheadline)
            } header: { Text("共有のおすすめ") }
            Section("読み込むカレンダー") {
                Picker("個人用", selection: $source) {
                    Text("選択してください").tag("")
                    ForEach(inbox.lists, id: \.calendarIdentifier) { list in
                        Text(list.displayName).tag(list.calendarIdentifier)
                    }
                }.onChange(of: source) { _, id in targets.remove(id) }
            }
            Section {
                ForEach(inbox.lists.filter { $0.allowsContentModifications && $0.calendarIdentifier != source },
                        id: \.calendarIdentifier) { list in
                    let id = list.calendarIdentifier
                    Toggle(isOn: Binding(get: { targets.contains(id) }, set: { active in
                        if active && !targets.isEmpty && !inbox.premium { inbox.offerPremium = true }
                        else if active { targets.insert(id) } else { targets.remove(id) }
                    })) {
                        HStack(spacing: 12) {
                            Circle().fill(list.cgColor.map { Color(cgColor: $0) } ?? .iris).frame(width: 11, height: 11)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(list.title).font(.body.weight(.medium))
                                Text("\(list.source?.title ?? "") · \(id.suffix(4))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: { Text(inbox.premium ? "共有先・複数選択可" : "共有先・無料は1つまで") } footer: {
                Text("標準カレンダーで家族などに共有済みのものを選んでください。共有相手は自動判別できません。相手のアプリは不要です。選択解除しても既存のコピーは残ります。")
            }
            Section {
                Toggle(isOn: $notify) {
                    Label("毎朝9時に通知", systemImage: "bell")
                }
                if notify {
                    Toggle("未仕分けがある時だけ", isOn: Binding(get: { pendingOnly }, set: {
                        if $0 && !inbox.premium { inbox.offerPremium = true } else { pendingOnly = $0 }
                    }))
                }
            } footer: { Text(pendingOnly && notify ? "最終更新時に未仕分けがあれば次の朝9時に1回通知します。" : "毎朝の通知は未仕分けがない日にも届きます。") }
            Section("仕分けルール") {
                if inbox.premium {
                    TextField("件名に含む言葉（例：出張）", text: $keyword)
                    Picker("共有範囲", selection: $mode) {
                        Text("時間だけ").tag("busy")
                        Text("詳細").tag("detail")
                        Text("共有しない").tag("private")
                    }
                    Button("ルールを追加") {
                        let rule = SortRule(id: UUID(), keyword: keyword.trimmingCharacters(in: .whitespacesAndNewlines),
                                            action: mode, source: source, targets: targets)
                        inbox.updateRules((inbox.settings.rules ?? []) + [rule])
                        keyword = ""
                    }.disabled(keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                               targets.isEmpty || Set(inbox.settings.targets) != targets || source != inbox.settings.source)
                    Text("先に共有先を保存してください。仕分け画面でルールを適用すると、同じ共有先の予定に上から最初に一致したルールを使います。").font(.caption)
                } else {
                    Button("ルールでまとめて仕分け") { inbox.offerPremium = true }
                }
                ForEach(inbox.settings.rules ?? []) { rule in
                    HStack {
                        Text(rule.keyword + " → " + (labels[rule.action] ?? ""))
                        if rule.targets != targets || rule.source != source { Text("停止中").font(.caption) }
                        Spacer()
                        Button("削除", role: .destructive) {
                            inbox.updateRules((inbox.settings.rules ?? []).filter { $0.id != rule.id })
                        }
                    }
                }
            }
            Section {
                Button {
                    saving = true
                    Task {
                        await inbox.configure(source: source, targets: Array(targets), notify: notify, pendingOnly: notify && pendingOnly)
                        saving = false
                        if inbox.error == nil && !inbox.offerPremium { inbox.error = "設定を保存しました。" }
                    }
                } label: {
                    Text(saving ? "保存中…" : "設定を保存").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(source.isEmpty || targets.isEmpty || saving)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
        }
        .navigationTitle("共有の設定")
        .onAppear {
            source = inbox.source?.calendarIdentifier ?? ""
            targets = Set(inbox.targets.map(\.calendarIdentifier))
            notify = inbox.settings.notify
            pendingOnly = inbox.settings.pendingOnly == true
        }
    }
}

private let labels = ["unresolved":"共有結果が未確認です", "new":"未仕分け", "changed":"元の予定が変更されました", "missing":"元の予定が見つかりません",
                      "duplicate":"同じ予定の候補あり", "conflict":"共有先の確認が必要", "private":"非公開",
                      "busy":"時間のみ", "detail":"詳細", "remove":"コピーを削除"]

private struct Decision: Identifiable {
    let id: String
    let action: String
    let explanation: String
}

private struct HistoryView: View {
    @ObservedObject var inbox: Inbox
    @State private var decision: Decision?

    var body: some View {
        List {
            Section("変更・削除の確認") {
                ForEach(inbox.rows.filter { ["changed", "missing", "conflict", "duplicate", "unresolved"].contains($0.status) },
                        id: \.id) { card($0) }
            }
            Section("仕分け済み") {
                ForEach(inbox.rows.filter { ["private", "detail", "busy"].contains($0.status) },
                        id: \.id) { card($0) }
            }
        }
        .navigationTitle("変更と履歴")
        .refreshable { await MainActor.run { inbox.refresh() } }
        .alert(item: $decision) { choice in
            if choice.action == "acknowledge" {
                return Alert(title: Text("共有先にコピーがないことを確認しましたか？"),
                             message: Text(choice.explanation),
                             primaryButton: .default(Text("仕分けに戻す")) { inbox.acknowledgeAbsentCopy(key: choice.id) },
                             secondaryButton: .cancel(Text("戻る")))
            }
            return Alert(title: Text(labels[choice.action] ?? ""), message: Text(choice.explanation),
                  primaryButton: .default(Text("反映する")) { inbox.apply(key: choice.id, action: choice.action) },
                  secondaryButton: .cancel(Text("戻る")))
        }
    }

    func card(_ entry: Entry) -> some View {
        let row = entry.row
        let name = inbox.destinationName(entry.target)
        return VStack(alignment: .leading, spacing: 9) {
            Text(name).font(.subheadline.bold()).foregroundStyle(Color.iris)
            Text(row["title"] ?? "").font(.headline)
            Text(row["time"] ?? "").font(.subheadline)
            Text(labels[entry.status] ?? "").font(.caption.bold()).foregroundStyle(.secondary)
            if ["changed", "missing"].contains(entry.status) {
                Text("現在の共有範囲　" + (labels[entry.mode] ?? ""))
            }
            if entry.status == "unresolved" {
                Text("前回の共有が中断されました。同期後に標準カレンダーで同じ予定や「予定あり」がないか確認してください。").font(.footnote)
                Button("コピーが見つからない場合") {
                    decision = Decision(id: entry.key, action: "acknowledge",
                                        explanation: name + "\n" + (row["time"] ?? "") + "\nこの操作では予定を登録・削除しません。")
                }
            } else if ["duplicate", "conflict"].contains(entry.status) {
                Text("上書きを防ぐため操作を停止しました。標準カレンダーで確認してください。").font(.footnote)
            } else {
                HStack {
                    choices(entry, actions: ["detail", "busy", "private", "remove"])
                        .buttonStyle(.bordered)
                }
            }
        }
        .padding(.vertical, 6)
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            choices(entry, actions: SharePolicy.swipe(right: true, status: entry.status))
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            choices(entry, actions: SharePolicy.swipe(right: false, status: entry.status)).tint(.indigo)
        }
    }

    private func choices(_ entry: Entry, actions: [String]) -> some View {
        ForEach(actions.filter {
            SharePolicy.allows($0, status: entry.status) && $0 != entry.status
        }, id: \.self) { action in
            Button(labels[action] ?? "") {
                let row = entry.row
                let name = inbox.destinationName(entry.target)
                let info: String
                switch action {
                case "detail": info = "件名と場所を共有します。\n" + (entry.original?.location ?? "")
                case "busy": info = "件名を「予定あり」にして日時だけを共有します。"
                default: info = entry.copy == nil ? "この共有先には登録しません。" :
                    "共有先のコピーだけを削除します。元の予定が移動した可能性も確認してください。"
                }
                decision = Decision(id: entry.key, action: action,
                    explanation: [name, row["title"] ?? "", row["time"] ?? "", info].joined(separator: "\n"))
            }.tint(action == "busy" ? .blue : .iris)
        }
    }
}

struct QueueView: View {
    @ObservedObject var inbox: Inbox
    @State private var reviewing = false
    @GestureState private var offset: CGFloat = 0

    var body: some View {
        let pending = inbox.remaining
        let shown = inbox.drafts.ids.union(pending.compactMap { $0.first?.eventKey })
        let other = inbox.pending.filter { !shown.contains($0.first?.eventKey ?? "") }
        let changes = inbox.rows.filter { ["changed", "missing", "conflict", "duplicate", "unresolved"].contains($0.status) }.count
        ScrollView {
            VStack(spacing: 20) {
                if inbox.targets.count < inbox.settings.targets.count {
                    Text("一部のカレンダーを確認できません。設定をご確認ください。").foregroundStyle(.orange)
                }
                if !inbox.premium && inbox.settings.targets.count > 1 {
                    Button("共有先を1つに絞るか、プレミアムを利用してください") { inbox.offerPremium = true }
                }
                if inbox.premium && !(inbox.settings.rules ?? []).isEmpty {
                    Button("ルールでまとめて仮仕分け") {
                        let before = inbox.drafts.items.count
                        inbox.applyRules()
                        if inbox.drafts.items.count > before { reviewing = true }
                        else { inbox.error = "対象の予定がありません。" }
                    }
                } else if !inbox.premium && inbox.completed {
                    Button("次回からルールでまとめて仕分け") { inbox.offerPremium = true }
                }
                if inbox.analyzing {
                    HStack {
                        ProgressView()
                        Text("端末内AIで候補を確認中").font(.footnote)
                    }
                }
                if let group = pending.first, let entry = group.first {
                    HStack {
                        Label("今日のおすすめ", systemImage: "sparkles")
                            .font(.subheadline.bold()).foregroundStyle(Color.iris)
                        Spacer()
                        Text("残り \(pending.count) 件").font(.subheadline.bold())
                    }
                    eventCard(entry, group: group).id(entry.eventKey)
                    Decisions { choose(group, $0) }
                    if let event = entry.original, event.hasRecurrenceRules {
                        seriesMenu(event)
                    }
                    Text("左右にフリックして、最後にまとめて確認")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if !inbox.analyzing {
                    VStack(spacing: 14) {
                        CalendarSky(hour: Calendar.current.component(.hour, from: Date())).frame(height: 138)
                            .overlay { Image(systemName: "checkmark.circle.fill").font(.system(size: 52))
                                .symbolRenderingMode(.palette).foregroundStyle(Color.irisButton, .white) }
                        Text(inbox.drafts.items.isEmpty ? "今のおすすめはありません" : "仕分けが終わりました")
                            .font(.title3.bold()).padding(.top, 8)
                        Text(inbox.drafts.items.isEmpty ? "新しい予定が入ったら、また確認しましょう。" : "内容を確認して、仕分けを確定してください。")
                            .font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 26)
                    }
                    .frame(maxWidth: .infinity)
                    .background(Color.paper, in: RoundedRectangle(cornerRadius: 26))
                    .clipShape(RoundedRectangle(cornerRadius: 26))
                }
                VStack(spacing: 0) {
                    NavigationLink {
                        OtherEvents(inbox: inbox)
                    } label: {
                        HStack {
                            Label("その他の予定を見る", systemImage: "calendar")
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                    }.padding(17).disabled(other.isEmpty).opacity(other.isEmpty ? 0.5 : 1)
                    Divider()
                    NavigationLink {
                        HistoryView(inbox: inbox)
                    } label: {
                        HStack {
                            Label("変更と履歴", systemImage: "clock.arrow.circlepath")
                            Spacer()
                            if changes > 0 { Text("要確認 \(changes) 件") }
                            Image(systemName: "chevron.right")
                        }
                    }.padding(17)
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .background(Color.paper, in: RoundedRectangle(cornerRadius: 20))
            }.frame(maxWidth: 640).padding(20).frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("予定の仕分け")
        .refreshable { await MainActor.run { inbox.refresh() } }
        .safeAreaInset(edge: .bottom) { DraftBar(inbox: inbox, reviewing: $reviewing) }
        .sheet(isPresented: $reviewing) { BatchReview(inbox: inbox) }
    }

    private func seriesMenu(_ event: EKEvent) -> some View {
        Menu("以降の繰り返しもまとめて仕分け") {
            ForEach(["detail", "busy", "private"], id: \.self) { action in
                Button(labels[action] ?? "") {
                    if inbox.stageSeries(event, action: action) { reviewing = true }
                }
            }
        }
    }

    private func eventCard(_ entry: Entry, group: [Entry]) -> some View {
        let event = entry.original
        return PlanCard(start: event?.startDate ?? .now, end: event?.endDate ?? .now,
                        allDay: event?.isAllDay ?? false, title: event?.title ?? "",
                        location: event?.location ?? "", suggestion: inbox.suggestions[entry.eventKey])
        .overlay {
            if abs(offset) >= 55 {
                Text(offset > 0 ? "共有する" : "共有しない").font(.headline)
                    .foregroundStyle(.white).padding().background(Color.irisButton, in: Capsule())
            }
        }
        .contentShape(Rectangle())
        .rotationEffect(.degrees(Double(offset) / 28))
        .offset(x: offset)
        .simultaneousGesture(DragGesture(minimumDistance: 16)
            .updating($offset) { drag, value, _ in
                if abs(drag.translation.width) > abs(drag.translation.height) { value = drag.translation.width }
            }
            .onEnded { drag in
                let dx = drag.translation.width
                guard abs(dx) >= 55, abs(dx) > abs(drag.translation.height) else { return }
                choose(group, dx > 0 ? "detail" : "private")
            })
    }

    private func choose(_ group: [Entry], _ action: String) {
        guard let item = SortPreview.make(group, inbox: inbox, action: action) else { return }
        withAnimation(.snappy(duration: 0.24)) { inbox.drafts.stage(item) }
        if inbox.remaining.isEmpty { reviewing = true }
    }
}

extension SortPreview {
    @MainActor static func make(_ group: [Entry], inbox: Inbox, action: String) -> SortPreview? {
        guard let first = group.first else { return nil }
        let row = first.row
        return SortPreview(id: first.eventKey, title: row["title"] ?? "", time: row["time"] ?? "",
            location: first.original?.location ?? "",
            destinations: group.map { item in
                Destination(id: item.key, name: inbox.destinationName(item.target), action: action)
            })
    }
}

private struct OtherEvents: View {
    @ObservedObject var inbox: Inbox
    @State private var search = ""
    @State private var reviewing = false

    var body: some View {
        let shown = inbox.drafts.ids.union(inbox.recommended.compactMap { $0.first?.eventKey })
        let groups = inbox.pending.filter { group in
            guard let item = group.first, !shown.contains(item.eventKey) else { return false }
            return search.isEmpty || (item.original?.title ?? "").localizedStandardContains(search)
        }
        List {
            Section("未仕分けの予定 · 過去7日〜90日先") {
                ForEach(groups, id: \.first?.eventKey) { group in
                    if let first = group.first {
                        let row = first.row
                        Menu {
                            if let event = first.original, event.hasRecurrenceRules {
                                Menu("以降の繰り返しもまとめて仕分け") {
                                    ForEach(["detail", "busy", "private"], id: \.self) { action in
                                        Button(labels[action] ?? "") {
                                            if inbox.stageSeries(event, action: action) { reviewing = true }
                                        }
                                    }
                                }
                            }
                            ForEach(["detail", "busy", "private"], id: \.self) { action in
                                Button(labels[action] ?? "") {
                                    if let item = SortPreview.make(group, inbox: inbox, action: action) {
                                        inbox.drafts.stage(item)
                                    }
                                }
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(row["title"] ?? "").foregroundStyle(.primary)
                                Text(row["time"] ?? "").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("その他の予定")
        .searchable(text: $search, prompt: "件名で検索")
        .safeAreaInset(edge: .bottom) { DraftBar(inbox: inbox, reviewing: $reviewing) }
        .sheet(isPresented: $reviewing) { BatchReview(inbox: inbox) }
    }
}

private struct DraftBar: View {
    @ObservedObject var inbox: Inbox
    @Binding var reviewing: Bool

    var body: some View {
        if !inbox.drafts.items.isEmpty {
            HStack {
                Button("1件戻す", systemImage: "arrow.uturn.backward") { inbox.drafts.undo() }
                Spacer()
                Button("\(inbox.drafts.items.count)件を確認") { reviewing = true }
                    .buttonStyle(.borderedProminent)
            }.padding().background(.regularMaterial)
        }
    }
}

struct BatchReview: View {
    @ObservedObject var inbox: Inbox
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("「詳細」は件名・場所・日時、「時間だけ」は「予定あり」と日時を共有します。共有しない予定は登録されません。")
                        .font(.footnote)
                }
                ForEach($inbox.drafts.items) { $item in
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(item.time, systemImage: "calendar").foregroundStyle(Color.iris).font(.subheadline.bold())
                            Text(item.title).font(.title3.bold())
                            if !item.location.isEmpty { Label(item.location, systemImage: "mappin.and.ellipse").foregroundStyle(.secondary).font(.subheadline) }
                        }
                        ForEach($item.destinations) { $destination in
                            VStack(alignment: .leading) {
                                Text(destination.name).font(.subheadline)
                                Picker("共有範囲", selection: $destination.action) {
                                    Text("詳細").tag("detail")
                                    Text("時間だけ").tag("busy")
                                    Text("共有しない").tag("private")
                                }.pickerStyle(.segmented)
                            }
                        }
                        Button("仕分けから外す") {
                            let id = item.id
                            inbox.drafts.items.removeAll { $0.id == id }
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button("\(inbox.drafts.items.count)件をまとめて確定") {
                    dismiss()
                    inbox.commitDrafts()
                }
                .disabled(inbox.drafts.items.isEmpty)
                .buttonStyle(.borderedProminent).controlSize(.large)
                .frame(maxWidth: .infinity).padding().background(.regularMaterial)
            }
            .navigationTitle("仕分けの確認（\(inbox.drafts.items.count)件）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("戻る") { dismiss() } } }
            .onChange(of: inbox.drafts.items.count) { if inbox.drafts.items.isEmpty { dismiss() } }
        }
    }
}
