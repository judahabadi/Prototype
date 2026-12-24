import SwiftUI
import StoreKit

/// Subscription paywall, presented as a sheet from the dashboard. Price and
/// free-trial length come from Apple (StoreKit), never hardcoded.
struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var manager = SubscriptionManager.shared
    @State private var errorMessage: String?
    @State private var showError = false
    @State private var showPrivacyPolicy = false

    var body: some View {
        FitScroll(maxWidth: .infinity) {
        VStack(spacing: 0) {
            // Hero
            VStack(spacing: 16) {
                Image("AppIconRounded")
                    .resizable()
                    .frame(width: 76, height: 76)
                    .shadow(color: Color(red: 40 / 255, green: 60 / 255, blue: 130 / 255).opacity(0.3),
                            radius: 13, y: 10)
                    .padding(.top, 40)

                VStack(spacing: 8) {
                    Text("ProtoType Premium")
                        .font(.title.weight(.bold))
                        .foregroundStyle(.white)

                    Text("Translate as you type — in every app, in every language.")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 30)
            .background(BrandColor.hero)
            .overlay(alignment: .topTrailing) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .glassEffect(.regular.interactive(), in: .circle)
                }
                .accessibilityLabel("Close")
                .padding(.top, 14)
                .padding(.trailing, 16)
            }

            // Show the result: what the keyboard looks like while typing.
            TranslationDemo()
                .padding(.horizontal, 20)
                .padding(.top, 20)

            // Features
            VStack(spacing: 0) {
                FeatureRow(icon: "text.bubble", color: .accentColor,
                           title: "Live word translation",
                           subtitle: "See translations above the keyboard as you type")
                Divider().padding(.leading, 56)
                FeatureRow(icon: "brain.head.profile", color: .purple,
                           title: "Smart next-word prediction",
                           subtitle: "Trained on millions of real sentences in 5 languages")
                Divider().padding(.leading, 56)
                FeatureRow(icon: "wifi.slash", color: .green,
                           title: "Fully offline",
                           subtitle: "Apple Translation — no internet required after setup")
                Divider().padding(.leading, 56)
                FeatureRow(icon: "keyboard", color: .orange,
                           title: "Private by design",
                           subtitle: "Everything stays on your device")
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)

            // How the free trial works (only when Apple offers one).
            if let trial = manager.trialLength, let product = manager.product,
               let endDate = manager.trialEndDate {
                TrialTimeline(trial: trial, price: product.displayPrice,
                              dueToday: Decimal(0).formatted(product.priceFormatStyle),
                              endDate: endDate)
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
            }

            Spacer()

            // Restore + legal (the buy button is pinned below)
            VStack(spacing: 12) {
                Button("Restore Purchase") {
                    Task { await manager.restore() }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)

                Text("Cancel anytime in Settings → Apple ID → Subscriptions.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                HStack(spacing: 16) {
                    Link("Terms of Use", destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!)
                    Button("Privacy Policy") { showPrivacyPolicy = true }
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if manager.trialLength != nil {
                    Label("No payment due now", systemImage: "checkmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.green)
                }

                Button {
                    Task { await subscribe() }
                } label: {
                    Group {
                        if manager.isLoading {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Text(ctaTitle)
                                .font(.headline)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.glassProminent)
                .tint(BrandColor.navy)
                .disabled(manager.isLoading || manager.displayPrice == nil)

            }
            .padding(.horizontal, 24)
            .padding(.top, 10)
            .padding(.bottom, 6)
            .background(Color(.systemGroupedBackground))
        }
        .background(Color(.systemGroupedBackground))
        .presentationDetents([.fraction(0.93)])
        .presentationCornerRadius(38)
        .presentationDragIndicator(.visible)
        .task { if manager.product == nil { await manager.loadProduct() } }
        .sheet(isPresented: $showPrivacyPolicy) {
            PrivacyPolicyView()
        }
        .alert("Something went wrong", isPresented: $showError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "Please try again.")
        }
    }

    /// "Start 3-day free trial, then $4.99/month" when Apple offers the trial,
    /// otherwise "Subscribe for $4.99/month". Both values come from StoreKit.
    private var ctaTitle: String {
        guard let price = manager.displayPrice else { return "Loading…" }
        if let trial = manager.trialLength {
            return "Start \(trial) free trial, then \(price)/month"
        }
        return "Subscribe for \(price)/month"
    }

    private func subscribe() async {
        do {
            try await manager.purchase()
        } catch {
            errorMessage = error.localizedDescription
            showError = true
        }
    }
}

/// A mock of the keyboard's word bar: English words with their translation.
private struct TranslationDemo: View {
    private let words = [("hello", "hola"), ("friend", "amigo"), ("how", "cómo")]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Type in English. See Spanish as you go.")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 0) {
                ForEach(Array(words.enumerated()), id: \.offset) { index, pair in
                    if index > 0 {
                        Divider().frame(height: 20)
                    }
                    Text("\(pair.0) \(Text("(\(pair.1))").foregroundStyle(Color.accentColor))")
                        .font(.callout)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 12)
            .background(Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 12))
        }
        .accessibilityElement(children: .combine)
    }
}

/// "Today → reminder → billed" timeline, with "Due today $0.00".
/// Wording stays honest: we don't send our own reminder, so the middle
/// step tells people when to cancel instead of promising a notification.
private struct TrialTimeline: View {
    let trial: String
    let price: String
    let dueToday: String
    let endDate: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            step(icon: "lock.open.fill", title: "Today",
                 detail: "Full access to Premium. Nothing to pay.", isLast: false)
            step(icon: "bell.fill", title: "Before \(endDate.formatted(.dateTime.month(.wide).day()))",
                 detail: "Cancel anytime in Settings and you won't be charged.", isLast: false)
            step(icon: "star.fill", title: endDate.formatted(.dateTime.month(.wide).day()),
                 detail: "Your \(trial) trial ends. \(price)/month starts.", isLast: true)

            Divider().padding(.vertical, 10)

            HStack {
                Text("Due today").font(.subheadline.weight(.semibold))
                Spacer()
                Text(dueToday)
                    .font(.subheadline.weight(.semibold))
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16))
    }

    private func step(icon: String, title: String, detail: String, isLast: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(BrandColor.navy, in: .circle)
                if !isLast {
                    Rectangle()
                        .fill(BrandColor.navy.opacity(0.25))
                        .frame(width: 2)
                        .frame(minHeight: 14)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, isLast ? 0 : 8)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct FeatureRow: View {
    let icon: String
    let color: Color
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 24))
                .foregroundStyle(color)
                .frame(width: 28)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()
        }
        .padding(.vertical, 12)
    }
}

#Preview("Trial timeline") {
    TrialTimeline(trial: "3-day", price: "$4.99", dueToday: "$0.00",
                  endDate: Calendar.current.date(byAdding: .day, value: 3, to: .now)!)
        .padding()
        .background(Color(.systemGroupedBackground))
}

#Preview("Sheet") {
    Color.clear.sheet(isPresented: .constant(true)) { PaywallView() }
}
