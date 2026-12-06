import Foundation
import Testing
@testable import CleverCheck

@Suite("Home consumption chart data")
struct HomeConsumptionChartDataTests {
    @Test("Detailed data aggregates consumption and cost components")
    @MainActor
    func aggregatesConsumptionAndCost() {
        let start = Date(timeIntervalSince1970: 0)
        UserSettings.shared.currencyIdentifier = "EUR"
        let location = Location(name: "Test")
        let home = HomeConsumption(
            name: "Home",
            validFrom: start,
            validUntil: start.addingTimeInterval(3600),
            consumption: .init(value: 2, unit: .kilowattHours),
            associatedLocation: location
        )
        home.consumptions = .init(meteringPointID: "", granularity: .hourly, consumptionsKWh: [start: 2])
        home.prices = .init(
            currency: "EUR",
            includingVAT: true,
            granularity: .hour,
            fixedPrices: [start: ["fixed": 1]],
            variablePrices: [start: ["variable": 3]]
        )
        location.associatedHomeConsumptions = [home]
        let timeBox = TimeBox(selectedDate: start, selectedResolution: .monthly, allowedResolutions: [.monthly]) { _ in }

        let data = location.detailedData(in: timeBox)

        #expect(data.count == 1)
        #expect(data.first?.consumption.converted(to: .kilowattHours).value == 2)
        #expect(data.first?.costComponents["fixed"]?.amount == 1)
        #expect(data.first?.costComponents["variable"]?.amount == 6)
    }

    @Test("Detailed data sums overlapping records")
    @MainActor
    func sumsOverlappingRecords() {
        let start = Date(timeIntervalSince1970: 0)
        UserSettings.shared.currencyIdentifier = "EUR"
        let location = Location(name: "Test")
        let first = makeHome(start: start, location: location, consumption: 1, variablePrice: 2)
        let second = makeHome(start: start, location: location, consumption: 1, variablePrice: 2)
        location.associatedHomeConsumptions = [first, second]
        let timeBox = TimeBox(selectedDate: start, selectedResolution: .monthly, allowedResolutions: [.monthly]) { _ in }

        let data = location.detailedData(in: timeBox)

        #expect(data.count == 1)
        #expect(data.first?.consumption.converted(to: .kilowattHours).value == 2)
        #expect(data.first?.costComponents["variable"]?.amount == 4)
    }

    @Test("Detailed data supports partial records")
    @MainActor
    func supportsPartialRecords() {
        let start = Date(timeIntervalSince1970: 0)
        UserSettings.shared.currencyIdentifier = "EUR"
        let location = Location(name: "Test")
        let consumptionOnly = makeHome(start: start, location: location, consumption: 1, variablePrice: nil)
        let pricesOnly = makeHome(start: start, location: location, consumption: nil, variablePrice: nil)
        pricesOnly.prices = .init(
            currency: "EUR",
            includingVAT: true,
            granularity: .hour,
            fixedPrices: [start: ["fixed": 5]],
            variablePrices: [:]
        )
        location.associatedHomeConsumptions = [consumptionOnly, pricesOnly]
        let timeBox = TimeBox(selectedDate: start, selectedResolution: .monthly, allowedResolutions: [.monthly]) { _ in }

        let data = location.detailedData(in: timeBox)

        #expect(data.count == 1)
        #expect(data.first?.consumption.converted(to: .kilowattHours).value == 1)
        #expect(data.first?.costComponents["fixed"]?.amount == 5)
    }

    @MainActor
    private func makeHome(
        start: Date,
        location: Location,
        consumption: Double?,
        variablePrice: Double?
    ) -> HomeConsumption {
        let home = HomeConsumption(
            name: "Home",
            validFrom: start,
            validUntil: start.addingTimeInterval(3600),
            consumption: .init(value: consumption ?? 0, unit: .kilowattHours),
            associatedLocation: location
        )
        if let consumption {
            home.consumptions = .init(meteringPointID: "", granularity: .hourly, consumptionsKWh: [start: consumption])
        }
        if let variablePrice {
            home.prices = .init(
                currency: "EUR",
                includingVAT: true,
                granularity: .hour,
                fixedPrices: [:],
                variablePrices: [start: ["variable": variablePrice]]
            )
        }
        return home
    }
}
