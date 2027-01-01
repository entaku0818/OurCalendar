import SwiftUI
import StoreKit
import RevenueCat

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

    static func isSevenDayTrial(unit: StoreKit.Product.SubscriptionPeriod.Unit, value: Int, count: Int) -> Bool {
        guard count == 1 else { return false }
        return (unit == .day && value == 7) || (unit == .week && value == 1)
    }

    static func access(_ identifier: String?) -> Set<String> {
        guard let identifier, allCases.contains(where: { $0.id == identifier }) else { return [] }
        return [identifier]
    }

    static func accepts(_ package: String, product: String) -> Bool {
        switch package {
        case "$rc_annual": product == yearly.id
        case "$rc_monthly": product == monthly.id
        case "$rc_lifetime": product == lifetime.id
        default: false
        }
    }

    static func allows(_ count: Int, premium: Bool) -> Bool { premium || count <= 1 }
    static func remaining(_ used: Int, premium: Bool) -> Int { premium ? .max : max(0, 5 - used) }
}

@MainActor final class PremiumStore: ObservableObject {
    @Published private(set) var active = Set<String>()
    @Published private(set) var products = [String: StoreKit.Product]()
    @Published private(set) var busy = false
    @Published private(set) var trial = false
    @Published var message: String?
    var premium: Bool { !active.isEmpty }
    private let ids = Set(Plan.allCases.map(\.id))
    private var revision = 0

    private var packages = [String: RevenueCat.Package]()
    private let local: Bool

    init() {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        local = environment["LOCAL_STOREKIT"] == "1" || environment["XCTestConfigurationFilePath"] != nil
        #else
        local = false
        #endif
        if !local && !Purchases.isConfigured {
            // Public iOS SDK key, scoped to the OurCalendar App Store app.
            Purchases.configure(withAPIKey: "appl_NZucipieCJhUKkOTzFmVXoQpfLz")
        }
    }

    private func receive(_ info: CustomerInfo) {
        revision += 1
        active = Plan.access(info.entitlements.active["premium"]?.productIdentifier)
    }

    func observe() async {
        if !local {
            for await info in Purchases.shared.customerInfoStream { receive(info) }
            return
        }
        for await result in StoreKit.Transaction.updates {
            guard case .verified(let transaction) = result, ids.contains(transaction.productID) else { continue }
            await refresh()
            await transaction.finish()
        }
    }

    func refresh() async {
        revision += 1
        let current = revision
        if !local {
            do {
                let info = try await Purchases.shared.customerInfo()
                if revision == current { receive(info) }
            } catch {
                if revision == current { message = "購入状態を確認できませんでした。再度お試しください。" }
            }
            return
        }
        var owned = Set<String>()
        for await result in StoreKit.Transaction.currentEntitlements {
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
            if local {
                let offers = try await StoreKit.Product.products(for: ids)
                products = Dictionary(uniqueKeysWithValues: offers.map { ($0.id, $0) })
            } else {
                packages = [:]
                let offering = try await Purchases.shared.offerings().current
                for package in offering?.availablePackages ?? [] {
                    guard let product = package.storeProduct.sk2Product,
                          Plan.accepts(package.identifier, product: product.id) else { continue }
                    products[product.id] = product
                    packages[product.id] = package
                }
            }
            if let info = products[Plan.yearly.id]?.subscription,
               let offer = info.introductoryOffer, offer.paymentMode == .freeTrial,
               Plan.isSevenDayTrial(unit: offer.period.unit, value: offer.period.value, count: offer.periodCount) {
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
                if !local {
                    guard let package = packages[plan.id] else { return }
                    let result = try await Purchases.shared.purchase(package: package)
                    guard !result.userCancelled else { return }
                    receive(result.customerInfo)
                    if !premium { message = "購入状態を確認中です。購入を復元してください。" }
                    return
                }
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
                if local {
                    try await AppStore.sync()
                    await refresh()
                } else {
                    receive(try await Purchases.shared.restorePurchases())
                }
                message = premium ? "購入を復元しました。" : "有効な購入はありません。"
            }
        } catch RevenueCat.ErrorCode.paymentPendingError {
            message = "購入の承認待ちです。"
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
                    SwiftUI.Link("プライバシーポリシー", destination: URL(string: "https://entaku-ourcalendar.web.app/privacy.html")!)
                    SwiftUI.Link("サポート・お問い合わせ", destination: URL(string: "https://entaku-ourcalendar.web.app/")!)
                    NavigationLink("データの取り扱いについて") {
                        ScrollView {
                            Text("予定の読み取りと仕分けは端末内で行います。設定・仕分け履歴・ルールは端末内に保存します。確定した予定は選択したカレンダーに書き込まれ、提供元の設定に従って同期されます。通知は端末内で処理します。購入にはAppleのStoreKitを使用し、購入の検証・復元と利用権の管理のためRevenueCatに匿名のユーザーID、購入情報、端末・アプリ情報を送信します。予定や仕分けルールは送信しません。").padding()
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
