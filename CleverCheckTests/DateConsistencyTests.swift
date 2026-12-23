import Foundation
import SwiftData
import Testing
@testable import CleverCheck

@Suite("Date consistency")
struct DateConsistencyTests {
    private let utc = TimeZone(secondsFromGMT: 0)!
    private let copenhagen = TimeZone(identifier: "Europe/Copenhagen")!

    @Test("Power-price labels use the supplied timezone")
    func formatsInProviderTimezone() {
        let instant = Date(timeIntervalSince1970: 0)

        #expect(PowerDataGranularity.hour.format(date: instant, timeZone: utc) == "00")
        #expect(PowerDataGranularity.hour.format(date: instant, timeZone: copenhagen) == "01")
    }

    @Test("Monthly intervals use calendar month boundaries")
    func monthlyIntervalUsesCalendarArithmetic() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = copenhagen
        let january31 = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 31)))

        let next = try #require(january31.addingPeriod(.month, calendar: calendar))
        let components = calendar.dateComponents([.year, .month, .day], from: next)

        #expect(components.year == 2026)
        #expect(components.month == 2)
        #expect(components.day == 28)
    }

    @Test("Price ranges exclude the exclusive end")
    func priceRangeIsHalfOpen() async throws {
        let start = Date(timeIntervalSince1970: 0)
        let end = start.addingTimeInterval(3600)
        let price = HomeConsumption.CostDTO(
            label: "price",
            valueRaw: 1,
            currency: "EUR",
            type: .byConsumption(energyUnitSymbol: "kWh"),
            excludeFromSimulation: false
        )
        var prices = HomeConsumption.PowerPrices(
            currency: "EUR",
            pricesIncludeVAT: true,
            granularity: .hour,
            timeZone: utc,
            prices: [start: [price], end: [price]]
        )

        let selected = prices.getPrices(from: start, to: end)
        #expect(Array(selected.keys) == [start])

        try await prices.updatePrices(
            [start: [price]],
            resolutionMinutes: 60,
            homeConsumptionValidFromUTC: start,
            homeConsumptionValidToUTC: end
        )
        #expect(prices.prices?[end] == [price])
    }

    @Test("Daily consumption spans a Copenhagen DST transition as one civil day")
    func dailyConsumptionUsesCalendarDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = copenhagen
        let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 29)))
        let end = try #require(calendar.date(byAdding: .day, value: 1, to: start))
        let consumptions = HomeConsumption.PowerConsumptions(
            serviceName: "Test",
            meteringPointID: "",
            granularity: .day,
            timeZone: copenhagen,
            consumptionsKWh: [start: 1]
        )

        let result = consumptions.consumption(from: start, to: end)

        #expect(result.converted(to: .kilowattHours).value == 1)
    }

    @Test("Monthly invoice buckets start at local month boundaries")
    @MainActor
    func monthlyBucketsUseCalendarMonths() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = copenhagen
        let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 1)))
        let end = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 1)))
        let home = HomeConsumption(
            name: "Home",
            validFrom: start,
            validUntil: end,
            consumption: .init(value: 60, unit: .kilowattHours)
        )
        home.prices = .init(
            currency: "EUR",
            pricesIncludeVAT: true,
            granularity: .month,
            timeZone: copenhagen,
            prices: nil
        )
        UserSettings.shared.valueSource = .invoice
        let timeBox = TimeBox(selectedDate: start, selectedResolution: .yearly, allowedResolutions: [.yearly]) { _ in }
        let modelContainer = try TestHelpers.makeModelContainer()

        let data = try await home.data(in: timeBox, modelContext: modelContainer.mainContext)
        let keys = data.keys.sorted()

        #expect(keys == [start, try #require(calendar.date(from: DateComponents(year: 2026, month: 2, day: 1)))])
    }
}
