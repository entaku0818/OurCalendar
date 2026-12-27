import SwiftUI
import EventKit

@main
struct OurCalendarApp: App {
    @StateObject private var inbox = Inbox()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if !inbox.authorized {
                    ContentUnavailableView {
                        Label("共有する予定を選ぶ", systemImage: "calendar.badge.checkmark")
                    } description: {
                        Text("カレンダーへのフルアクセスが必要です。共有先を選んで確認するまで予定は書き込みません。")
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
                    }
                } else if let source = inbox.source, !inbox.targets.isEmpty {
                    TabView {
                        NavigationStack { QueueView(inbox: inbox) }
                            .tabItem { Label("仕分け", systemImage: "tray") }
                            .badge(inbox.remaining.count)
                        NavigationStack {
                            AgendaView(store: inbox.store, source: source, targets: inbox.targets, onChange: inbox.refresh)
                        }.tabItem { Label("予定", systemImage: "calendar") }
                        NavigationStack { Preferences(inbox: inbox) }
                            .tabItem { Label("設定", systemImage: "gearshape") }
                    }
                } else {
                    NavigationStack { Preferences(inbox: inbox) }
                }
            }
            .tint(.teal)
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

struct Preferences: View {
    @ObservedObject var inbox: Inbox
    @State private var source = ""
    @State private var targets = Set<String>()
    @State private var notify = false
    @State private var saving = false

    var body: some View {
        Form {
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
                    Toggle(list.displayName, isOn: Binding(get: { targets.contains(id) }, set: { active in
                        if active { targets.insert(id) } else { targets.remove(id) }
                    }))
                }
            } header: { Text("共有先・複数選択可") } footer: {
                Text("標準カレンダーで家族などに共有済みのものを選んでください。共有相手は自動判別できません。相手のアプリは不要です。選択解除しても既存のコピーは残ります。")
            }
            Section {
                Toggle("毎朝9時に共有確認を通知", isOn: $notify)
                Button("設定を保存") {
                    saving = true
                    Task {
                        await inbox.configure(source: source, targets: Array(targets), notify: notify)
                        saving = false
                        if inbox.error == nil { inbox.error = "設定を保存しました。" }
                    }
                }.disabled(source.isEmpty || targets.isEmpty || saving)
            } footer: { Text("通知は未仕分けがない日にも届きます。") }
        }
        .navigationTitle("共有の設定")
        .onAppear {
            source = inbox.source?.calendarIdentifier ?? ""
            targets = Set(inbox.targets.map(\.calendarIdentifier))
            notify = inbox.settings.notify
        }
    }
}

private let labels = ["new":"未仕分け", "changed":"元の予定が変更されました", "missing":"元の予定が見つかりません",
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
                ForEach(inbox.rows.filter { ["changed", "missing", "conflict", "duplicate"].contains($0.status) },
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
            Alert(title: Text(labels[choice.action] ?? ""), message: Text(choice.explanation),
                  primaryButton: .default(Text("反映する")) { inbox.apply(key: choice.id, action: choice.action) },
                  secondaryButton: .cancel(Text("戻る")))
        }
    }

    func card(_ entry: Entry) -> some View {
        let row = entry.row
        let name = inbox.targets.first { $0.calendarIdentifier == entry.target }?.displayName ?? ""
        return VStack(alignment: .leading, spacing: 9) {
            Text(name).font(.subheadline.bold()).foregroundStyle(.teal)
            Text(row["title"] ?? "").font(.headline)
            Text(row["time"] ?? "").font(.subheadline)
            Text(labels[entry.status] ?? "").font(.caption.bold()).foregroundStyle(.secondary)
            if ["changed", "missing"].contains(entry.status) {
                Text("現在の共有範囲　" + (labels[entry.mode] ?? ""))
            }
            if ["duplicate", "conflict"].contains(entry.status) {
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
                let name = inbox.targets.first { $0.calendarIdentifier == entry.target }?.displayName ?? ""
                let info: String
                switch action {
                case "detail": info = "件名と場所を共有します。\n" + (entry.original?.location ?? "")
                case "busy": info = "件名を「予定あり」にして日時だけを共有します。"
                default: info = entry.copy == nil ? "この共有先には登録しません。" :
                    "共有先のコピーだけを削除します。元の予定が移動した可能性も確認してください。"
                }
                decision = Decision(id: entry.key, action: action,
                    explanation: [name, row["title"] ?? "", row["time"] ?? "", info].joined(separator: "\n"))
            }.tint(action == "busy" ? .blue : .teal)
        }
    }
}

private struct QueueView: View {
    @ObservedObject var inbox: Inbox
    @State private var reviewing = false
    @GestureState private var offset: CGFloat = 0

    var body: some View {
        let pending = inbox.remaining
        let shown = inbox.drafts.ids.union(pending.compactMap { $0.first?.eventKey })
        let other = inbox.pending.filter { !shown.contains($0.first?.eventKey ?? "") }
        let changes = inbox.rows.filter { ["changed", "missing", "conflict"].contains($0.status) }.count
        ScrollView {
            VStack(spacing: 20) {
                if inbox.targets.count < inbox.settings.targets.count {
                    Text("一部のカレンダーを確認できません。設定をご確認ください。").foregroundStyle(.orange)
                }
                if inbox.analyzing {
                    HStack {
                        ProgressView()
                        Text("端末内AIで候補を確認中").font(.footnote)
                    }
                }
                if let group = pending.first, let entry = group.first {
                    Text("今日のおすすめ　\(pending.count) 件").font(.headline).foregroundStyle(.secondary)
                    eventCard(entry, group: group).id(entry.eventKey)
                    HStack {
                        Button("← 共有しない") { choose(group, "private") }
                            .tint(.secondary).buttonStyle(.bordered)
                        Spacer()
                        Button("共有する →") { choose(group, "detail") }
                            .buttonStyle(.borderedProminent)
                    }
                    Button("時間だけ共有する") { choose(group, "busy") }
                        .buttonStyle(.bordered)
                } else if !inbox.analyzing {
                    ContentUnavailableView("今のおすすめはありません", systemImage: "checkmark.circle",
                        description: Text("その他の予定からも手動で共有できます。"))
                }
                Text("今後7日間を中心に、1日最大5件。出張や宿泊は早めに提案します。")
                    .font(.footnote).foregroundStyle(.secondary)
                Divider()
                NavigationLink {
                    OtherEvents(inbox: inbox)
                } label: {
                    HStack {
                        Label("その他の予定を見る", systemImage: "calendar")
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                }.disabled(other.isEmpty)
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
                }
            }.padding(20)
        }
        .navigationTitle("共有のおすすめ")
        .refreshable { await MainActor.run { inbox.refresh() } }
        .safeAreaInset(edge: .bottom) { DraftBar(inbox: inbox, reviewing: $reviewing) }
        .sheet(isPresented: $reviewing) { BatchReview(inbox: inbox) }
    }

    private func eventCard(_ entry: Entry, group: [Entry]) -> some View {
        let row = entry.row
        return VStack(alignment: .leading, spacing: 16) {
            Label(row["time"] ?? "", systemImage: "calendar")
                .font(.headline).foregroundStyle(.teal)
            Text(row["title"] ?? "").font(.title.bold())
            if let location = entry.original?.location, !location.isEmpty {
                Label(location, systemImage: "mappin.and.ellipse").foregroundStyle(.secondary)
            }
            if let suggestion = inbox.suggestions[entry.eventKey] {
                Label(suggestion.reason, systemImage: "lightbulb")
                    .font(.subheadline).foregroundStyle(.secondary)
                if suggestion.timeOnly {
                    Text("おすすめは「時間だけ共有」").font(.subheadline.bold()).foregroundStyle(.teal)
                }
            }
            Text(abs(offset) < 40 ? "左右にフリックして選択" : offset > 0 ? "共有する" : "共有しない")
                .font(.subheadline).foregroundStyle(.secondary).padding(.top, 20)
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 250, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 24))
        .shadow(color: .black.opacity(0.10), radius: 14, y: 5)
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
        inbox.drafts.stage(item)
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
                Destination(id: item.key, name: inbox.targets.first { $0.calendarIdentifier == item.target }?.displayName ?? "不明", action: action)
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

private struct BatchReview: View {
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
                            Text(item.title).font(.headline)
                            Text(item.time)
                            if !item.location.isEmpty { Text(item.location).foregroundStyle(.secondary) }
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
                Button("\(inbox.drafts.items.count)件をまとめて確定") {
                    dismiss()
                    inbox.commitDrafts()
                }
                .disabled(inbox.drafts.items.isEmpty)
                .frame(maxWidth: .infinity).buttonStyle(.borderedProminent)
            }
            .navigationTitle("仕分けの最終確認")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("戻る") { dismiss() } } }
            .onChange(of: inbox.drafts.items.count) { if inbox.drafts.items.isEmpty { dismiss() } }
        }
    }
}
