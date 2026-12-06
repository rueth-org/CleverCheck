//
//  HomeViewChart.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 02/01/2026.
//

import SwiftUI
import SwiftData
import Charts

struct HomeViewChart: View {
    private struct AggregatedData: GraphItem {
        let value: Double
        let legendLabel: String
        var displayColor: DisplayColor
        
        static func < (lhs: HomeViewChart.AggregatedData, rhs: HomeViewChart.AggregatedData) -> Bool {
            lhs.legendLabel < rhs.legendLabel
        }
    }
    
    @Environment(\.modelContext) private var modelContext
    var location: Location
    var timeBox: TimeBox
    
    @State private var showHomeData: Bool = true
    @State private var showHomeRefundedData: Bool = true
    @State private var showChargingData: Bool = true
    @State private var showChargingRefundedData: Bool = true
    @State private var showRefundingOtherPlanData: Bool = true
    @State private var selectedDataSource: DataSource = .invoice

    enum DataSource: String, CaseIterable {
        case invoice
        case detailed

        var title: String {
            switch self {
            case .invoice: return NSLocalizedString("Invoice", comment: "")
            case .detailed: return NSLocalizedString("Detailed", comment: "")
            }
        }
    }

    // pending tap location relative to the TapLocationView bounds
    @State private var pendingTapLocation: CGPoint? = nil
    
    @State private var showingFilterSelection: Bool = false

    // Observe UserSettings so changes to published properties cause the view to refresh
    @ObservedObject private var settings = UserSettings.shared

    // Optional callback invoked when a bar is tapped; receives the x-axis key (month) as String
    var onBarTap: ((String) -> Void)? = nil

    private var data: [Location.Data] {
        location.data(
            in: timeBox,
            useRelatedConsumption: settings.useRelatedConsumptions,
            valueSource: settings.useCalculatedValues ? .calculated : .invoice,
            modelContext: modelContext
        )
    }
    
    var body: some View {
        VStack(spacing: 8) {
            invoiceChart
        }
        .toolbar {
            if selectedDataSource == .invoice {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showingFilterSelection.toggle()
                    } label: {
                        Label("Filter", systemImage: "slider.horizontal.3")
                    }
                    .tint(noFiltersOn(Set(data.map { $0.dataType })) ? .primary : .blue)
                    .sheet(isPresented: $showingFilterSelection) {
                        invoiceFilterSheet
                    }
                }
            }
        }
    }

    private var invoiceChart: some View {
        // Capture filtered data once to avoid multiple computed-property evaluations
        let data = self.data
        let filteredData = filteredHomeData(from: data)
        let sortedData = filteredData.sorted()

        let tabViews: [AnyView] = [
            AnyView(consumptionBarChart(data, sortedData)),
            AnyView(energyChart(filteredData)),
            AnyView(costBarChart(data, sortedData)),
            AnyView(costChart(filteredData))
        ]

        return AnyView(DotIndicatorScrollView(tabViews: tabViews))
    }

    private var invoiceFilterSheet: some View {
        ChartFiltersSheet<Text>(toggles: {
            let presentTypes = Set(data.map { $0.dataType })
            var toggles = [Toggle<Text>]()
            if presentTypes.contains(.home) {
                toggles.append(Toggle(NSLocalizedString(HomeConsumption.ConsumptionType.home.rawValue, comment: ""), isOn: $showHomeData))
            }
            if presentTypes.contains(.homeRefunded) {
                toggles.append(Toggle(NSLocalizedString(HomeConsumption.ConsumptionType.homeRefunded.rawValue, comment: ""), isOn: $showHomeRefundedData))
            }
            if presentTypes.contains(.charging) {
                toggles.append(Toggle(NSLocalizedString(HomeConsumption.ConsumptionType.charging.rawValue, comment: ""), isOn: $showChargingData))
            }
            if presentTypes.contains(.chargingRefunded) {
                toggles.append(Toggle(NSLocalizedString(HomeConsumption.ConsumptionType.chargingRefunded.rawValue, comment: ""), isOn: $showChargingRefundedData))
            }
            if presentTypes.contains(.refundingOtherPlan) {
                toggles.append(Toggle(NSLocalizedString(HomeConsumption.ConsumptionType.refundingOtherPlan.rawValue, comment: ""), isOn: $showRefundingOtherPlanData))
            }
            return toggles
        }())
    }
    
    fileprivate func readTappedPosition(_ proxy: ChartProxy, aggregatedSums: [(timeKey: String, sum: Double)], data: [Location.Data]) -> GeometryReader<some View> {
        return GeometryReader { geometry in
            ZStack {
                if let plotFrameAnchor = proxy.plotFrame {
                    let plotFrame = geometry[plotFrameAnchor]

                    // id changes when x-axis keys or plot size change -> recreate UIView
                    let chartKeyId: String = {
                        let keys = data.map { $0.displayKey }.sorted()
                        if !keys.isEmpty {
                            return keys.joined(separator: "|")
                        } else {
                            return aggregatedSums.map { $0.timeKey }.joined(separator: "|")
                        }
                    }()

                    TapLocationView { loc in
                        // loc is relative to the TapLocationView bounds (we size it to plotFrame)
                        pendingTapLocation = loc
                    }
                    .id(chartKeyId + "_\(Int(plotFrame.size.width))_\(Int(plotFrame.size.height))")
                    .frame(width: plotFrame.size.width, height: plotFrame.size.height)
                    .position(x: plotFrame.midX, y: plotFrame.midY)
                    .onChange(of: pendingTapLocation) { _old, newLoc in
                        guard let loc = newLoc else { return }
                        let xInPlot = loc.x

                        if let key = proxy.value(atX: xInPlot, as: String.self) {
                            barTapped(key)
                        } else if let date = proxy.value(atX: xInPlot, as: Date.self) {
                            let key = timeBox.getKeysForDate(date)
                            barTapped(key.display)
                        } else if let number = proxy.value(atX: xInPlot, as: Double.self) {
                            barTapped(String(number))
                        }

                        pendingTapLocation = nil
                    }
                }
            }
        }
    }

    func barTapped(_ key: String) {
        debugPrint("HomeViewChart barTapped: \(key)")
        onBarTap?(key)
    }
    
    private func noFiltersOn(_ presentTypes: Set<HomeConsumption.ConsumptionType>) -> Bool {
        var noFiltersOn = true
        if presentTypes.contains(.home) && !showHomeData { noFiltersOn = false }
        if presentTypes.contains(.homeRefunded) && !showHomeRefundedData { noFiltersOn = false }
        if presentTypes.contains(.charging) && !showChargingData { noFiltersOn = false }
        if presentTypes.contains(.chargingRefunded) && !showChargingRefundedData { noFiltersOn = false }
        if presentTypes.contains(.refundingOtherPlan) && !showRefundingOtherPlanData { noFiltersOn = false }
        return noFiltersOn
    }
    
    private func displayColors(for input: [any GraphItem]) -> [Color] {
        var returnColors = [Color]()
        for item in input {
            returnColors.append(item.displayColor.toColor())
        }
        return returnColors
    }
    
    @ViewBuilder
    private func consumptionBarChart(_ data: [Location.Data], _ sortedData: [Location.Data]) -> some View {
        if timeBox.selectedResolution == .yearly {
            // Compute aggregated sums from the single captured data set
            let aggregatedEnergySumsLocal: [(timeKey: String, sum: Double)] = {
                let grouped = Dictionary(grouping: sortedData) { $0.displayKey }
                return grouped.map { key, values in
                    (timeKey: key, sum: values.reduce(0) { acc, item in acc + item.consumption.converted(to: .kilowattHours).value })
                }
            }()
    
            VStack {
                Text("Consumption")
                    .font(.headline)
                    .padding(.top)
                    .padding(.horizontal)
                if sortedData.isEmpty {
                    Text("No consumption data available for this period.")
                        .italic()
                        .padding()
                    Spacer()
                } else {
                    Chart {
                        ForEach(sortedData, id: \.id) { dataSet in
                            BarMark(
                                x: .value("Month", dataSet.displayKey),
                                y: .value("Consumption", dataSet.consumption.value)
                            )
                            .foregroundStyle(by: .value("Data Type", NSLocalizedString(dataSet.dataType.rawValue, comment: "")))
                        }
                        
                        ForEach(aggregatedEnergySumsLocal, id: \.timeKey) { item in
                            PointMark(
                                x: .value("Month", item.timeKey),
                                y: .value("Total", item.sum)
                            )
                            .symbol(.circle)
                            .opacity(0)
                            .annotation(position: .top, alignment: .center) {
                                Group {
                                    Text(UserSettings.shared.format(item.sum, withSignificantDigits: 3))
                                }
                                .font(.caption)
                                .foregroundColor(.black)
                                .padding(4)
                                .background(Color.white.opacity(0.8))
                                .cornerRadius(6)
                            }
                        }
                    }
                    .chartYAxisLabel(UserSettings.shared.energyUnitSymbol)
                    .chartForegroundStyleScale(range: displayColors(for: sortedData))
                    .chartLegend(.visible)
                    .chartOverlay { proxy in
                        readTappedPosition(proxy, aggregatedSums: aggregatedEnergySumsLocal, data: data)
                    }
                }
            }
        } else if timeBox.selectedResolution == .monthly {
            VStack {
                Picker("Data source", selection: $selectedDataSource) {
                    ForEach(DataSource.allCases, id: \.self) { source in
                        Text(source.title).tag(source)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                
                Text("Consumption")
                    .font(.headline)
                    .padding(.top)
                    .padding(.horizontal)
                
                if selectedDataSource == .invoice {
                    HomeConsumptionWaterfallChart(
                        location: location,
                        timeBox: timeBox,
                        chartType: .consumption
                    )
                } else {
                    HomeConsumptionDetailedConsumptionChart(
                        location: location,
                        timeBox: timeBox
                    )
                }
            }
        } else if timeBox.selectedResolution == .daily {
            VStack {
                Text("Consumption")
                    .font(.headline)
                    .padding(.top)
                    .padding(.horizontal)
                
                HomeConsumptionDetailedConsumptionChart(
                    location: location,
                    timeBox: timeBox
                )
            }
        } else {
            Text("Please select a year or month.")
                .italic()
        }
    }
    
    @ViewBuilder
    private func energyChart(_ filteredHomeData: [Location.Data]) -> some View {
        VStack {
            Text("Total consumption")
                .font(.headline)
                .padding(.top)
                .padding(.horizontal)

            // Aggregate filteredHomeData by dataType so the sector chart shows two sectors
            let unit = UserSettings.shared.energyUnit
            let grouped = Dictionary(grouping: filteredHomeData, by: { $0.dataType })
            let aggregated: [AggregatedData] = grouped.map { (key, values) in
                let total = values.reduce(0.0) { acc, item in
                    acc + item.consumption.converted(to: unit).value
                }
                return AggregatedData(value: total, legendLabel: NSLocalizedString(key.rawValue, comment: ""), displayColor: key.color())
            }

            if aggregated.isEmpty {
                Text("No consumption data available for this period.")
                    .italic()
                    .padding()
                Spacer()
            } else {
                Chart(aggregated, id: \.legendLabel) { item in
                    SectorMark(
                        angle: .value("Energy", item.value),
                        innerRadius: .ratio(0.6)
                    )
                    .foregroundStyle(by: .value("Data Type", item.legendLabel))
                    .annotation(position: .overlay) {
                        // Show the aggregated value formatted using the chosen unit
                        let measurement = Measurement(value: item.value, unit: unit)
                        Text(measurement.formatted())
                            .font(.caption)
                            .foregroundColor(.black)
                            .padding(5)
                            .background(Color.white.opacity(0.8))
                            .cornerRadius(5)
                    }
                }
                .chartForegroundStyleScale(range: displayColors(for: aggregated))
                .chartBackground { chartProxy in
                    GeometryReader { geometry in
                        if let anchor = chartProxy.plotFrame {
                            let frame = geometry[anchor]
                            VStack {
                                Text(filteredHomeData.map(\.consumption).reduce(.init(value: 0, unit: .kilowattHours), +).converted(to: .kilowattHours).formatted())
                                    .font(.headline)
                            }
                            .position(x: frame.midX, y: frame.midY)
                        }
                    }
                }
                .padding()
            }
        }
    }
    
    @ViewBuilder
    private func costBarChart(_ data: [Location.Data], _ sortedData: [Location.Data]) -> some View {
        if timeBox.selectedResolution == .yearly {
            // Compute aggregated cost sums from the single captured data set
            let aggregatedCostSumsLocal: [(timeKey: String, sum: Double)] = {
                let currency = UserSettings.shared.currencyIdentifier
                let grouped = Dictionary(grouping: sortedData) { $0.displayKey }
                return grouped.map { key, values in
                    (timeKey: key, sum: values.reduce(0) { acc, item in acc + (item.cost.converted(to: currency)?.amount ?? 0.0) })
                }
            }()

            VStack {
                Text("Cost")
                    .font(.headline)
                    .padding(.top)
                    .padding(.horizontal)
                if sortedData.isEmpty {
                    Text("No cost data available for this period.")
                        .italic()
                        .padding()
                    Spacer()
                } else {
                    Chart {
                        ForEach(sortedData, id: \.id) { dataSet in
                            BarMark(
                                x: .value("Month", dataSet.displayKey),
                                y: .value("Cost", dataSet.cost.amount)
                            )
                            .foregroundStyle(by: .value("Data Type", NSLocalizedString(dataSet.dataType.rawValue, comment: "")))
                        }
                        
                        ForEach(aggregatedCostSumsLocal, id: \.timeKey) { item in
                            PointMark(
                                x: .value("Month", item.timeKey),
                                y: .value("Total", item.sum)
                            )
                            .symbol(.circle)
                            .opacity(0)
                            .annotation(position: .top, alignment: .center) {
                                Group {
                                    Text(UserSettings.shared.format(item.sum, withSignificantDigits: 3))
                                }
                                .font(.caption)
                                .foregroundColor(.black)
                                .padding(4)
                                .background(Color.white.opacity(0.8))
                                .cornerRadius(6)
                            }
                        }
                    }
                    .chartYAxisLabel(UserSettings.shared.currencyIdentifier)
                    .chartForegroundStyleScale(range: displayColors(for: sortedData))
                    .chartLegend(.visible)
                    .chartOverlay { proxy in
                        readTappedPosition(proxy, aggregatedSums: aggregatedCostSumsLocal, data: data)
                    }
                }
            }
        } else if timeBox.selectedResolution == .monthly {
            VStack {
                Picker("Data source", selection: $selectedDataSource) {
                    ForEach(DataSource.allCases, id: \.self) { source in
                        Text(source.title).tag(source)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                
                Text("Cost")
                    .font(.headline)
                    .padding(.top)
                    .padding(.horizontal)
                
                if selectedDataSource == .invoice {
                    HomeConsumptionWaterfallChart(
                        location: location,
                        timeBox: timeBox,
                        chartType: .cost
                    )
                } else {
                    HomeConsumptionDetailedCostChart(
                        location: location,
                        timeBox: timeBox
                    )
                }
            }
        } else if timeBox.selectedResolution == .daily {
            VStack {
                Text("Cost")
                    .font(.headline)
                    .padding(.top)
                    .padding(.horizontal)
                
                HomeConsumptionDetailedCostChart(
                    location: location,
                    timeBox: timeBox
                )
            }
        } else {
            Text("Please select a year or month.")
                .italic()
        }
    }
    
    @ViewBuilder
    private func costChart(_ filteredHomeData: [Location.Data]) -> some View {
        VStack {
            Text("Total cost")
                .font(.headline)
                .padding(.top)
                .padding(.horizontal)

            // Aggregate filteredHomeData by dataType so the sector chart shows two sectors
            let currency = UserSettings.shared.currencyIdentifier
            let grouped = Dictionary(grouping: filteredHomeData, by: { $0.dataType })
            let aggregated: [AggregatedData] = grouped.map { (key, values) in
                let total = values.reduce(0.0) { acc, item in
                    acc + (item.cost.converted(to: currency)?.amount ?? 0.0)
                }
                return AggregatedData(value: total, legendLabel: NSLocalizedString(key.rawValue, comment: ""), displayColor: key.color())
            }

            if aggregated.isEmpty {
                Text("No cost data available for this period.")
                    .italic()
                    .padding()
                Spacer()
            } else {
                Chart(aggregated, id: \.legendLabel) { item in
                    SectorMark(
                        angle: .value("Cost", item.value),
                        innerRadius: .ratio(0.6)
                    )
                    .foregroundStyle(by: .value("Data Type", item.legendLabel))
                    .annotation(position: .overlay) {
                        // Show the aggregated value formatted using the chosen unit
                        let amount = Cost(amount: item.value, currency: currency)
                        Text(amount.formatted())
                            .font(.caption)
                            .foregroundColor(.black)
                            .padding(5)
                            .background(Color.white.opacity(0.8))
                            .cornerRadius(5)
                    }
                }
                .chartForegroundStyleScale(range: displayColors(for: aggregated))
                .chartBackground { chartProxy in
                    GeometryReader { geometry in
                        if let anchor = chartProxy.plotFrame {
                            let frame = geometry[anchor]
                            VStack {
                                Text(filteredHomeData.map(\.cost).reduce(.init(amount: 0, currency: currency), +).converted(to: currency)?.formatted() ?? "-")
                                    .font(.headline)
                            }
                            .position(x: frame.midX, y: frame.midY)
                        }
                    }
                }
                .padding()
            }
        }
    }
    
    private func filteredHomeData(from data: [Location.Data]) -> [Location.Data] {
        // Build a set of allowed types according to the five filter flags.
        var allowedTypes = Set<HomeConsumption.ConsumptionType>()
        if showHomeData { allowedTypes.insert(.home) }
        if showHomeRefundedData { allowedTypes.insert(.homeRefunded) }
        if showChargingData { allowedTypes.insert(.charging) }
        if showChargingRefundedData { allowedTypes.insert(.chargingRefunded) }
        if showRefundingOtherPlanData { allowedTypes.insert(.refundingOtherPlan) }
        
        // If no filter is selected, return an empty array (nothing to show)
        if allowedTypes.isEmpty { return [] }
        
        // Return only items that match the allowed types
        return data.filter { allowedTypes.contains($0.dataType) }
     }
}
