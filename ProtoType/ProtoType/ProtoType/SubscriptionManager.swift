import StoreKit
import Foundation
import Observation

@MainActor
@Observable
final class SubscriptionManager {
    static let shared = SubscriptionManager()

    // Debug builds skip the paywall so the app can be tested without a
    // subscription. TestFlight and App Store (Release) builds always enforce it.
    #if DEBUG
    static let bypassPaywallForTesting = true
    #else
    static let bypassPaywallForTesting = false
    #endif

    // Must match the subscription product ID in App Store Connect.
    static let productID = "com.prototype.app.ProtoType.premium.monthly"

    private(set) var isSubscribed = false
    private(set) var isLoading = false
    /// The subscription as Apple sells it in the user's storefront (real, localized price).
    private(set) var product: Product?
    /// True when Apple will give this user the free-trial intro offer.
    private(set) var isEligibleForTrial = false

    /// Premium features unlocked (subscribed, or a Debug build).
    var hasPremium: Bool { isSubscribed || Self.bypassPaywallForTesting }

    /// e.g. "$4.99", localized by Apple. Nil until the product loads.
    var displayPrice: String? { product?.displayPrice }

    /// e.g. "3-day", from the intro offer set up in App Store Connect.
    var trialLength: String? {
        guard isEligibleForTrial,
              let offer = product?.subscription?.introductoryOffer,
              offer.paymentMode == .freeTrial else { return nil }
        let period = offer.period
        let unit: String
        switch period.unit {
        case .day: unit = "day"
        case .week: unit = "week"
        case .month: unit = "month"
        case .year: unit = "year"
        @unknown default: unit = "day"
        }
        return "\(period.value)-\(unit)"
    }

    /// The day the free trial ends and billing starts, if the user is eligible.
    var trialEndDate: Date? {
        guard trialLength != nil,
              let period = product?.subscription?.introductoryOffer?.period else { return nil }
        let component: Calendar.Component
        switch period.unit {
        case .day: component = .day
        case .week: component = .weekOfYear
        case .month: component = .month
        case .year: component = .year
        @unknown default: component = .day
        }
        return Calendar.current.date(byAdding: component, value: period.value, to: .now)
    }

    private init() {
        Task { await refresh() }
        Task { await listenForTransactions() }
    }

    // MARK: - Purchase

    func purchase() async throws {
        isLoading = true
        defer { isLoading = false }

        if product == nil { await loadProduct() }
        guard let product else { throw SubscriptionError.productNotFound }
        let result = try await product.purchase()
        switch result {
        case .success(let verification):
            let transaction = try verification.payloadValue
            await transaction.finish()
            await refresh()
        case .userCancelled, .pending:
            break
        @unknown default:
            break
        }
    }

    func restore() async {
        isLoading = true
        defer { isLoading = false }
        try? await AppStore.sync()
        await refresh()
    }

    // MARK: - Status

    func loadProduct() async {
        product = try? await Product.products(for: [Self.productID]).first
        if let subscription = product?.subscription {
            isEligibleForTrial = await subscription.isEligibleForIntroOffer
        }
    }

    func refresh() async {
        if product == nil { await loadProduct() }
        var subscribed = false
        for await result in Transaction.currentEntitlements {
            guard let transaction = try? result.payloadValue else { continue }
            if transaction.productID == Self.productID,
               transaction.revocationDate == nil {
                subscribed = true
                break
            }
        }
        isSubscribed = subscribed
        // The keyboard reads this to unlock translation and predictions.
        // TestFlight builds also unlock it, so translation can be tested before
        // the subscription exists. The app's paywall is unchanged.
        let isTestFlight = await Self.isTestFlightBuild()
        AppGroup.defaults.set(hasPremium || isTestFlight, forKey: AppGroup.premiumKey)
    }

    /// True for TestFlight installs (Apple's sandbox environment), false for
    /// App Store installs. Note: App Review builds also run in the sandbox.
    private static func isTestFlightBuild() async -> Bool {
        guard let transaction = try? await AppTransaction.shared else { return false }
        return transaction.unsafePayloadValue.environment == .sandbox
    }

    private func listenForTransactions() async {
        for await result in Transaction.updates {
            guard let transaction = try? result.payloadValue else { continue }
            await transaction.finish()
            await refresh()
        }
    }
}

enum SubscriptionError: LocalizedError {
    case productNotFound

    var errorDescription: String? {
        switch self {
        case .productNotFound:
            return "Subscription product not found. Please try again later."
        }
    }
}
