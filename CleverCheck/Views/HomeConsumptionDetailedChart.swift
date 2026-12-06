import SwiftUI
import Charts

struct HomeConsumptionDetailedChart: View {
    let location: Location
    let timeBox: TimeBox

    @ObservedObject private var settings = UserSettings.shared

    private var data: [HomeConsumptionChartData] {
        location.detailedData(in: timeBox)
    }

    var body: some View {
        let chartData = data
        let tabs: [AnyView] = [
            AnyView(consumptionChart(chartData)),
            AnyView(costChart(chartData))
        ]
        return DotIndicatorScrollView(tabViews: tabs)
    }

    @ViewBuilder
    private func consumptionChart(_ data: [HomeConsumptionChartData]) -> some View {
        VStack {
            Text("Detailed consumption")
                .font(.headline)
                .padding(.top)

            if data.isEmpty {
                Text("No detailed consumption data available for this period.")
                    .italic()
                    .padding()
                Spacer()
            } else {
                Chart(data) { item in
                    BarMark(
                        x: .value("Period", item.date),
                        y: .value("Consumption", item.consumption.converted(to: settings.energyUnit).value)
                    )
                }
                .chartYAxisLabel(settings.energyUnitSymbol)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 6))
                }
                .padding()
            }
        }
    }

    @ViewBuilder
    private func costChart(_ data: [HomeConsumptionChartData]) -> some View {
        VStack {
            Text("Detailed cost")
                .font(.headline)
                .padding(.top)

            if data.isEmpty {
                Text("No detailed cost data available for this period.")
                    .italic()
                    .padding()
                Spacer()
            } else {
                Chart(data) { item in
                    BarMark(
                        x: .value("Period", item.date),
                        y: .value("Cost", item.cost.converted(to: settings.currencyIdentifier)?.amount ?? item.cost.amount)
                    )
                }
                .chartYAxisLabel(settings.currencyIdentifier)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 6))
                }
                .padding()
            }
        }
    }
}
