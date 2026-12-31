import SwiftUI
import StoreKit

enum Plan: String, CaseIterable, Identifiable {
    case yearly, monthly, lifetime
    var id: String { "com.entaku.ourcalendar.premium." + rawValue }
    var title: String {
        switch self {
        case .yearly: "年額"
        case .monthly: "月額"
        case .lifetime: "買い切り"
        }
    }

    static func allows(_ count: Int, premium: Bool) -> Bool { premium || count <= 1 }
    static func remaining(_ used: Int, premium: Bool) -> Int { premium ? .max : max(0, 5 - used) }
}

@MainActor final class PremiumStore: ObservableObject {
    @Published private(set) var active = Set<String>()
    @Published private(set) var products = [String: Product]()
    @Published private(set) var busy = false
    @Published private(set) var trial = false
    @Published var message: String?
    var premium: Bool { !active.isEmpty }
    private let ids = Set(Plan.allCases.map(\.id))
    private var revision = 0

    func observe() async {
        for await result in Transaction.updates {
            guard case .verified(let transaction) = result, ids.contains(transaction.productID) else { continue }
            await refresh()
            await transaction.finish()
        }
    }

    func refresh() async {
        revision += 1
        let current = revision
        var owned = Set<String>()
        for await result in Transaction.currentEntitlements {
            guard case .verified(let item) = result, ids.contains(item.productID),
                  item.revocationDate == nil, !item.isUpgraded else { continue }
            owned.insert(item.productID)
        }
        if current == revision { active = owned }
    }

    func load() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        message = nil
        trial = false
        products = [:]
        await refresh()
        do {
            let offers = try await Product.products(for: ids)
            products = Dictionary(uniqueKeysWithValues: offers.map { ($0.id, $0) })
            if let info = products[Plan.yearly.id]?.subscription,
               let offer = info.introductoryOffer, offer.paymentMode == .freeTrial,
               offer.period.unit == .week, offer.period.value == 1 {
                trial = await info.isEligibleForIntroOffer
            }
            if products.count != ids.count { message = "取得できない商品があります。時間をおいて再試行してください。" }
        } catch { message = "商品を読み込めませんでした。" }
    }

    func perform(_ plan: Plan?) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        message = nil
        do {
            if let plan {
                await refresh()
                guard !premium, let product = products[plan.id] else { return }
                switch try await product.purchase() {
                case .success(.verified(let transaction)):
                    await refresh()
                    await transaction.finish()
                    if !premium { message = "購入を確認中です。しばらくしてから復元してください。" }
                case .pending: message = "購入の承認待ちです。"
                case .userCancelled: break
                default: message = "購入を確認できませんでした。"
                }
            } else {
                try await AppStore.sync()
                await refresh()
                message = premium ? "購入を復元しました。" : "有効な購入はありません。"
            }
        } catch { message = plan == nil ? "復元できませんでした。" : "購入を完了できませんでした。" }
    }
}

struct PremiumView: View {
    @EnvironmentObject private var store: PremiumStore
    @Environment(\.dismiss) private var dismiss
    @State private var manage = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("複数の共有先へまとめて仕分け", systemImage: "person.2")
                    Label("おすすめの1日5件の上限を解除", systemImage: "sparkles")
                    Label("件名ルールと繰り返し予定の一括仕分け", systemImage: "repeat")
                    Label("未仕分けの予定がある時だけ通知", systemImage: "bell")
                } header: {
                    Text(store.premium ? "プレミアム利用中" : "家族への共有をもっと手軽に")
                        .font(.headline)
                } footer: {
                    Text("共有前に内容を確認できます。受け取る家族に購入は不要です。")
                }
                if store.premium {
                    ForEach(Plan.allCases.filter { store.active.contains($0.id) }) { plan in
                        Label(plan.title + "プラン", systemImage: "checkmark.circle.fill")
                    }
                } else {
                    Section {
                        ForEach(Plan.allCases) { plan in
                            if let product = store.products[plan.id] {
                                Button { Task { await store.perform(plan) } } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack {
                                            Text(plan.title).bold()
                                            if plan == .yearly { Text("おすすめ").font(.caption) }
                                            Spacer()
                                            Text(product.displayPrice).bold()
                                        }
                                        if plan == .yearly && store.trial {
                                            Text("7日間無料で試す · その後は年額" + product.displayPrice)
                                                .font(.footnote)
                                        }
                                    }.padding(.vertical, 6)
                                }.disabled(store.busy)
                            }
                        }
                    } footer: {
                        Text("月額・年額は自動更新です。無料体験を含め、更新の24時間前までに解約すると次回の請求はありません。買い切りは1回のお支払いです。")
                    }
                }
                if store.busy { ProgressView() }
                if let message = store.message { Text(message).font(.footnote) }
                Section {
                    if store.products.count < Plan.allCases.count && !store.premium {
                        Button("商品を再読み込み") { Task { await store.load() } }
                    }
                    Button("購入を復元") { Task { await store.perform(nil) } }
                    Button("サブスクリプションの管理") { manage = true }
                    SwiftUI.Link("利用規約", destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
                    NavigationLink("プライバシー") {
                        ScrollView {
                            Text("予定の読み取りと仕分けは端末内で行います。設定・仕分け履歴・ルールは端末内に保存します。確定した予定は選択したカレンダーに書き込まれ、提供元の設定に従って同期されます。通知は端末内で処理します。購入と復元にはAppleのStoreKitを使用し、予定の内容は課金処理に使用しません。").padding()
                        }.navigationTitle("プライバシー")
                    }
                }.disabled(store.busy)
            }
            .navigationTitle("プレミアム")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("閉じる") { dismiss() } }
            .task { await store.load() }
            .manageSubscriptionsSheet(isPresented: $manage)
        }
    }
}
