@testable import OurCalendar
import XCTest
import StoreKit
import StoreKitTest

final class PremiumTests: XCTestCase {
    func testSevenDayTrialRepresentations() {
        XCTAssertTrue(Plan.isSevenDayTrial(unit: .day, value: 7, count: 1))
        XCTAssertTrue(Plan.isSevenDayTrial(unit: .week, value: 1, count: 1))
        XCTAssertFalse(Plan.isSevenDayTrial(unit: .day, value: 1, count: 1))
        XCTAssertFalse(Plan.isSevenDayTrial(unit: .week, value: 1, count: 2))
        XCTAssertFalse(Plan.isSevenDayTrial(unit: .month, value: 1, count: 1))
    }

    func testFreeAndPremium() {
        XCTAssertTrue(Plan.allows(1, premium: false))
        XCTAssertFalse(Plan.allows(2, premium: false))
        XCTAssertTrue(Plan.allows(3, premium: true))
        XCTAssertEqual(Plan.remaining(4, premium: false), 1)
        XCTAssertEqual(Plan.remaining(8, premium: false), 0)
        XCTAssertEqual(Plan.remaining(8, premium: true), .max)
    }

    @MainActor func testStoreKitPlans() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LOCAL_STOREKIT"] == "1",
                          "Run the StoreKit integration test with the OurCalendarLocal scheme.")
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Premium", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.locale = Locale(identifier: "ja_JP")
        session.storefront = "JPN"
        session.disableDialogs = true
        session.timeRate = .oneRenewalEveryTwoSeconds
        session.clearTransactions()
        defer { session.clearTransactions() }
        let store = PremiumStore()
        let observer = Task { await store.observe() }
        defer { observer.cancel() }
        await store.load()
        // The paywall renders StoreKit's localized price including the currency.
        for (plan, price) in [(Plan.monthly, "500"), (.yearly, "3600"), (.lifetime, "7800")] {
            let product = try XCTUnwrap(store.products[plan.id])
            XCTAssertEqual(product.priceFormatStyle.currencyCode, "JPY")
            XCTAssertEqual(product.displayPrice.filter(\.isNumber), price)
        }
        XCTAssertTrue(store.trial)
        for plan in Plan.allCases {
            session.clearTransactions()
            await store.refresh()
            XCTAssertFalse(store.premium)
            _ = try await session.buyProduct(identifier: plan.id)
            for _ in 0..<40 {
                await store.refresh()
                if store.premium { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            for await result in Transaction.currentEntitlements {
                if case .unverified(_, let error) = result { XCTFail(error.localizedDescription) }
            }
            XCTAssertEqual(store.active, [plan.id])
            let relaunched = PremiumStore()
            await relaunched.refresh()
            XCTAssertTrue(relaunched.premium)
            let item = try XCTUnwrap(session.allTransactions().first { $0.productIdentifier == plan.id })
            if plan == .lifetime {
                try session.refundTransaction(identifier: item.identifier)
            } else {
                try session.disableAutoRenewForTransaction(identifier: item.identifier)
            }
            for _ in 0..<60 {
                await relaunched.refresh()
                if !relaunched.premium { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertFalse(relaunched.premium, plan.id)
            if plan == .yearly {
                await relaunched.load()
                XCTAssertNotNil(relaunched.products[plan.id])
                XCTAssertFalse(relaunched.trial)
                XCTAssertFalse(relaunched.premium)
            }
        }
    }
}

extension PremiumTests {
    func testRuleScopeAndLegacySettings() throws {
        let legacy = try JSONDecoder().decode(Settings.self, from: Data(#"{"source":"me","targets":["family"],"notify":false,"links":{}}"#.utf8))
        XCTAssertNil(legacy.rules)
        let rule = SortRule(id: UUID(), keyword: "出張", action: "busy", source: "me", targets: ["family"])
        XCTAssertTrue(rule.matches("大阪出張", source: "me", targets: ["family"]))
        XCTAssertFalse(rule.matches("大阪出張", source: "me", targets: ["office"]))
        XCTAssertFalse(rule.matches("大阪出張", source: "other", targets: ["family"]))
        XCTAssertFalse(rule.matches("会議", source: "me", targets: ["family"]))
    }
}

extension PremiumTests {
    func testLocalCatalog() throws {
        struct Catalog: Decodable {
            struct Offer: Decodable {
                let paymentMode: String
                let subscriptionPeriod: String
            }
            struct Item: Decodable {
                let productID: String
                let type: String
                let displayPrice: String
                let introductoryOffer: Offer?
                let recurringSubscriptionPeriod: String?
            }
            struct Group: Decodable { let subscriptions: [Item] }
            let subscriptionGroups: [Group]
            let products: [Item]
        }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Premium", withExtension: "storekit"))
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
        XCTAssertEqual(catalog.subscriptionGroups.count, 1)
        let items = catalog.products + catalog.subscriptionGroups.flatMap(\.subscriptions)
        let index = Dictionary(uniqueKeysWithValues: items.map { ($0.productID, $0) })
        XCTAssertEqual(Set(index.keys), Set(Plan.allCases.map(\.id)))
        let annual = try XCTUnwrap(index[Plan.yearly.id])
        XCTAssertEqual(annual.displayPrice, "3600")
        XCTAssertEqual(annual.recurringSubscriptionPeriod, "P1Y")
        XCTAssertEqual(annual.introductoryOffer?.paymentMode, "free")
        XCTAssertEqual(annual.introductoryOffer?.subscriptionPeriod, "P1W")
        XCTAssertEqual(index[Plan.monthly.id]?.displayPrice, "500")
        XCTAssertEqual(index[Plan.monthly.id]?.recurringSubscriptionPeriod, "P1M")
        XCTAssertNil(index[Plan.monthly.id]?.introductoryOffer)
        XCTAssertEqual(index[Plan.lifetime.id]?.type, "NonConsumable")
        XCTAssertEqual(index[Plan.lifetime.id]?.displayPrice, "7800")
    }
}

extension PremiumTests {
    func testRevenueCatCatalog() {
        for (key, plan) in [("$rc_annual", Plan.yearly), ("$rc_monthly", .monthly), ("$rc_lifetime", .lifetime)] {
            XCTAssertTrue(Plan.accepts(key, product: plan.id))
            XCTAssertEqual(Plan.access(plan.id), [plan.id])
        }
        XCTAssertFalse(Plan.accepts("$rc_monthly", product: Plan.yearly.id))
        XCTAssertTrue(Plan.access(nil).isEmpty)
        XCTAssertTrue(Plan.access("another.app").isEmpty)
    }
}
