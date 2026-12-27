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
                            .badge(inbox.rows.filter { $0.status == "new" }.count)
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

struct QueueView: View {
    @ObservedObject var inbox: Inbox
    @State private var decision: Decision?
    @State private var all = false
    @State private var group = ""

    var visible: [Entry] {
        inbox.rows.filter { (group.isEmpty || group == $0.target) && (all || !["private","busy","detail"].contains($0.status)) }
    }

    var body: some View {
        List {
            Section {
                Picker("共有先", selection: $group) {
                    Text("すべて").tag("")
                    ForEach(inbox.targets, id: \.calendarIdentifier) { Text($0.displayName).tag($0.calendarIdentifier) }
                }
                Picker("表示", selection: $all) {
                    Text("要確認").tag(false)
                    Text("仕分け済みも表示").tag(true)
                }.pickerStyle(.segmented)
            } footer: { Text("右にスワイプで詳細・時間のみ、左で非公開。過去7日〜90日先。繰り返し予定は1回ずつ仕分けます。") }
            if inbox.targets.count < inbox.settings.targets.count {
                Text("利用できない共有先があります。設定をご確認ください。").foregroundStyle(.orange)
            }
            if visible.isEmpty {
                ContentUnavailableView("対象の予定はありません", systemImage: "checkmark.circle")
            }
            ForEach(visible, id: \.id) { item in
                card(item)
            }
        }
        .navigationTitle("予定の仕分け")
        .onChange(of: inbox.settings.targets) { if !inbox.settings.targets.contains(group) { group = "" } }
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
