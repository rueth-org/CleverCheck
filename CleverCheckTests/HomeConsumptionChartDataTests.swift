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
            costElements: [cost("fixed", 1), cost("variable", 3)],
            consumptionType: .total
        )

        #expect(data.consumption.converted(to: .kilowattHours).value == 2)
        #expect(data.totalCost.amount == 4)
        #expect(data.consumptionType == .total)
    }
}
