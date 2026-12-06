import SwiftUI
import Charts

struct HomeConsumptionDetailedCostChart: View {
    let location: Location
    let timeBox: TimeBox

    @ObservedObject private var settings = UserSettings.shared

    private var data: [HomeConsumptionChartData] {
        location.detailedData(in: timeBox)
    }

    var body: some View {
        let data = data
        VStack {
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
