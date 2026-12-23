import Foundation
import Testing
@testable import CleverCheck

@Suite("Home consumption chart data")
struct HomeConsumptionChartDataTests {
    private let date = Date(timeIntervalSince1970: 0)

    private func cost(_ label: String, _ amount: Double) -> HomeConsumption.CostDTO {
        HomeConsumption.CostDTO(
            label: label,
            valueRaw: amount,
            currency: "EUR",
            type: .once,
            excludeFromSimulation: false
        )
    }

    @Test("Period data exposes consumption and total cost")
    func exposesConsumptionAndTotalCost() {
        let data = HomeConsumption.PeriodDTO(
            date: date,
            granularity: .hour,
            timeZone: .gmt,
            consumptionKWh: 2,
            cost: [cost("fixed", 1), cost("variable", 3)],
            consumptionType: .total
        )

        #expect(data.consumption.converted(to: .kilowattHours).value == 2)
        #expect(data.totalCost.amount == 4)
        #expect(data.consumptionType == .total)
    }

    @Test("Period data combines overlapping records")
    func combinesOverlappingRecords() {
        let first = HomeConsumption.PeriodDTO(
            date: date,
            granularity: .hour,
            timeZone: .gmt,
            consumptionKWh: 1,
            cost: [cost("variable", 2)],
            consumptionType: .home
        )
        let second = HomeConsumption.PeriodDTO(
            date: date,
            granularity: .hour,
            timeZone: .gmt,
            consumptionKWh: 1,
            cost: [cost("variable", 2)],
            consumptionType: .home
        )

        let combined = first.add(periodDTO: second)

        #expect(combined.consumption.value == 2)
        #expect(combined.totalCost.amount == 4)
        #expect(combined.cost.count == 1)
    }

    @Test("Period data splits consumption and variable cost")
    func splitsConsumptionAndVariableCost() {
        let data = HomeConsumption.PeriodDTO(
            date: date,
            granularity: .hour,
            timeZone: .gmt,
            consumptionKWh: 2,
            cost: [
                cost("fixed", 1),
                HomeConsumption.CostDTO(
                    label: "variable",
                    valueRaw: 3,
                    currency: "EUR",
                    type: .byConsumption(energyUnitSymbol: "kWh"),
                    excludeFromSimulation: false
                )
            ],
            consumptionType: .total
        )

        let result = data.split(
            for: .init(value: 1, unit: .kilowattHours),
            splitType: .charging,
            remainingType: .home,
            fixedCostInRemaining: true
        )

        #expect(result?.split.consumption.value == 1)
        #expect(result?.remaining.consumption.value == 1)
        #expect(result?.split.totalCost.amount == 1.5)
        #expect(result?.remaining.totalCost.amount == 2.5)
    }
}
