import Foundation
import Testing
@testable import CleverCheck

@Suite("Seasonal prices")
struct SeasonalPriceTests {
    @Test("Uses the latest price entry at or before the requested time")
    @MainActor
    func usesLatestApplicablePrice() {
        let seasonalPrice = SeasonalPrice(
            name: "Test tariff",
            group: nil,
            startDate: Date(timeIntervalSince1970: 0),
            endDate: Date(timeIntervalSince1970: 86_400),
            includingVAT: false
        )
        seasonalPrice.prices = [
            0.0: Cost(amount: 10.0),
            1.0: Cost(amount: 20.0),
            2.5: Cost(amount: 30.0)
        ]

        #expect(seasonalPrice.getConvertedPrice(hour: 2, minute: 0).amount == 20.0)
        #expect(seasonalPrice.getConvertedPrice(hour: 2, minute: 30).amount == 20.0)
        #expect(seasonalPrice.getConvertedPrice(hour: 3, minute: 0).amount == 30.0)
    }

    @Test("Falls back safely when the midnight entry is missing")
    @MainActor
    func missingMidnightEntryUsesZeroCost() {
        let seasonalPrice = SeasonalPrice(
            name: "Test tariff",
            group: nil,
            startDate: Date(timeIntervalSince1970: 0),
            endDate: Date(timeIntervalSince1970: 86_400),
            includingVAT: false
        )
        seasonalPrice.prices = [1.0: Cost(amount: 20.0)]

        #expect(seasonalPrice.getConvertedPrice(hour: 0, minute: 0).amount == 0.0)
    }
}
