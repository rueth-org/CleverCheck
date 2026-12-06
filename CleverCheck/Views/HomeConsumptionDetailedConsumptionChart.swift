import SwiftUI
import Charts

struct HomeConsumptionDetailedConsumptionChart: View {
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
}
