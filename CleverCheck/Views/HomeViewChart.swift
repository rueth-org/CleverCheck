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
    typealias PeriodData = HomeConsumption.PeriodDTO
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
    @Binding var showingAlert: Bool
    @Binding var activeAlert: SimpleAlert?
    
    // Observe UserSettings singleton so UI updates when preferredCurrencies change
    @ObservedObject private var userSettings = UserSettings.shared
    
    @State private var showHomeData: Bool = true
    @State private var showChargingData: Bool = true
    @State private var showChargingRefundedData: Bool = true
    @State private var showRefundingOtherPlanData: Bool = true
    @State private var data: [PeriodData] = []
    @State private var isLoading = false
    
    private var filteredHomeData: [PeriodData] {
        // Build a set of allowed types according to the five filter flags.
        var allowedTypes = Set<HomeConsumption.ConsumptionType>()
        if showHomeData { allowedTypes.insert(.home) }
        if showChargingData { allowedTypes.insert(.charging) }
        if showChargingRefundedData { allowedTypes.insert(.chargingRefunded) }
        if showRefundingOtherPlanData { allowedTypes.insert(.refundingOtherPlan) }
        
        // If no filter is selected, return an empty array (nothing to show)
        if allowedTypes.isEmpty { return [] }
        
        // Return only items that match the allowed types
        return data.filter { allowedTypes.contains($0.consumptionType) }
    }

    // Pending locations relative to the TapLocationView bounds
    @State private var pendingTapLocation: CGPoint? = nil
    @State private var pendingLongPressLocation: CGPoint? = nil
    @State private var selectedPeriodKey: String?
    
    @State private var showingFilterSelection: Bool = false

    // Observe UserSettings so changes to published properties cause the view to refresh
    @ObservedObject private var settings = UserSettings.shared

    // Optional callback invoked when a bar is tapped; receives the x-axis key (month) as String
    var onBarTap: ((String) -> Void)? = nil
    
    var body: some View {
        // Capture filtered data once to avoid multiple computed-property evaluations
        let filteredData = filteredHomeData
        let sortedData = filteredData.sorted()

        let tabViews: [AnyView] = [
            AnyView(consumptionBarChart(data, sortedData)),
            AnyView(energyChart(filteredData)),
            AnyView(costBarChart(data, sortedData)),
            AnyView(costChart(filteredData))
        ]
        
        VStack(spacing: 8) {
            ZStack {
                DotIndicatorScrollView(tabViews: tabViews)
                    .blur(radius: isLoading ? 3 : 0)
                    .opacity(isLoading ? 0.55 : 1)
                    .allowsHitTesting(!isLoading)

                if isLoading {
                    ProgressView()
                        .controlSize(.regular)
                        .padding(18)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityLabel("Updating chart")
                }
            }
            .animation(.easeInOut(duration: 0.2), value: isLoading)
            // Re-run the async task whenever the selected time box, the
            // selected location, or the value source changes so the charging cost data updates
            // correctly when the parent updates either `timeBox` or the `location`.
            // We include the location's id in the task id so switching locations triggers
            // the task to re-run and refresh `data`.
            .task(id: "\(timeBox.selectedResolution)-\(timeBox.selectedDate.timeIntervalSince1970)-\(location.id.uuidString)-\(settings.valueSource.rawValue)") {
                isLoading = true
                defer { isLoading = false }

                selectedPeriodKey = nil
                do {
                    data = try await location.data(in: timeBox)
                } catch {
                    activeAlert = SimpleAlert(type: .error(message: LocalizedStringKey(error.localizedDescription)))
                    showingAlert = true
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    showingFilterSelection.toggle()
                } label: {
                    Label("Filter", systemImage: "slider.horizontal.3")
                }
                .tint(noFiltersOn(Set(data.map { $0.consumptionType })) ? .primary : .blue)
                .sheet(isPresented: $showingFilterSelection) {
                    invoiceFilterSheet
                }
            }
        }
    }

    private var invoiceFilterSheet: some View {
        VStack {
            Picker("Data source", selection: $userSettings.valueSource) {
                ForEach(HomeConsumption.ValueSource.allCases, id: \.self) { source in
                    Text(source.description).tag(source)
                }
            }
            .pickerStyle(.segmented)
            .padding()
            
            ChartFiltersSheet<Text>(toggles: {
                let presentTypes = Set(data.map { $0.consumptionType })
                var toggles = [Toggle<Text>]()
                if presentTypes.contains(.home) {
                    toggles.append(Toggle(NSLocalizedString(HomeConsumption.ConsumptionType.home.rawValue, comment: ""), isOn: $showHomeData))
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
    }
    
    fileprivate func readTappedPosition(_ proxy: ChartProxy, aggregatedSums: [(timeKey: String, sum: Double)], data: [PeriodData]) -> GeometryReader<some View> {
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

                    TapLocationView(
                        onTapLocation: { loc in
                            // loc is relative to the TapLocationView bounds (we size it to plotFrame)
                            pendingTapLocation = loc
                        },
                        onLongPressLocation: { loc in
                            pendingLongPressLocation = loc
                        }
                    )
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
                    .onChange(of: pendingLongPressLocation) { _old, newLoc in
                        guard let newLoc else { return }
                        let xInPlot = newLoc.x

                        if let key = proxy.value(atX: xInPlot, as: String.self) {
                            selectedPeriodKey = key
                        } else if let date = proxy.value(atX: xInPlot, as: Date.self) {
                            selectedPeriodKey = timeBox.getKeysForDate(date).display
                        } else if let number = proxy.value(atX: xInPlot, as: Double.self) {
                            selectedPeriodKey = String(number)
                        }

                        pendingLongPressLocation = nil
                    }
                }
            }
        }
    }

    private func barDetailsPopover(for periodKey: String, data: [PeriodData]) -> some View {
        let periodData = data.filter { $0.displayKey == periodKey }.sorted()
        let currency = UserSettings.shared.currencyIdentifier

        return VStack(alignment: .leading, spacing: 10) {
            Text(periodKey)
                .font(.headline)

            ForEach(periodData, id: \.id) { dataSet in
                HStack(alignment: .top) {
                    Text(NSLocalizedString(dataSet.consumptionType.rawValue, comment: ""))
                    Spacer(minLength: 16)
                    VStack(alignment: .trailing) {
                        Text(dataSet.consumption.converted(to: UserSettings.shared.energyUnit).formatted())
                        Text(dataSet.totalCost.converted(to: currency)?.formatted() ?? "-")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline)
            }

            if periodData.count > 1 {
                Divider()
                HStack {
                    Text("Total")
                    Spacer()
                    VStack(alignment: .trailing) {
                        Text(periodData.map(\.consumption).reduce(.init(value: 0, unit: .kilowattHours), +).converted(to: UserSettings.shared.energyUnit).formatted())
                        Text(periodData.map(\.totalCost).reduce(.init(amount: 0, currency: currency), +).converted(to: currency)?.formatted() ?? "-")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline.weight(.semibold))
            }
        }
        .padding()
        .presentationCompactAdaptation(.popover)
    }

    func barTapped(_ key: String) {
        debugPrint("HomeViewChart barTapped: \(key)")
        onBarTap?(key)
    }
    
    private func noFiltersOn(_ presentTypes: Set<HomeConsumption.ConsumptionType>) -> Bool {
        var noFiltersOn = true
        if presentTypes.contains(.home) && !showHomeData { noFiltersOn = false }
        if presentTypes.contains(.charging) && !showChargingData { noFiltersOn = false }
        if presentTypes.contains(.chargingRefunded) && !showChargingRefundedData { noFiltersOn = false }
        if presentTypes.contains(.refundingOtherPlan) && !showRefundingOtherPlanData { noFiltersOn = false }
        return noFiltersOn
    }
    
    private func displayScale(for types: [HomeConsumption.ConsumptionType]) -> (domain: [String], range: [Color]) {
        let presentTypes = Set(types)
        let orderedTypes = HomeConsumption.ConsumptionType.allCases.filter { presentTypes.contains($0) }
        return (
            domain: orderedTypes.map { NSLocalizedString($0.rawValue, comment: "") },
            range: orderedTypes.map { $0.color().toColor() }
        )
    }
    
    @ViewBuilder
    private func consumptionBarChart(_ data: [PeriodData], _ sortedData: [PeriodData]) -> some View {
        // Compute aggregated sums from the single captured data set
        let scale = displayScale(for: sortedData.map(\.consumptionType))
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
                        .foregroundStyle(by: .value("Data Type", NSLocalizedString(dataSet.consumptionType.rawValue, comment: "")))
                    }
                    
                }
                .chartYAxisLabel(UserSettings.shared.energyUnitSymbol)
                .chartForegroundStyleScale(domain: scale.domain, range: scale.range)
                .chartLegend(.visible)
                .chartOverlay { proxy in
                    readTappedPosition(proxy, aggregatedSums: aggregatedEnergySumsLocal, data: data)
                }
                .popover(isPresented: Binding(
                    get: { selectedPeriodKey != nil },
                    set: { if !$0 { selectedPeriodKey = nil } }
                )) {
                    if let selectedPeriodKey {
                        barDetailsPopover(for: selectedPeriodKey, data: data)
                    }
                }
            }
        }
    }
    
    @ViewBuilder
    private func energyChart(_ filteredHomeData: [PeriodData]) -> some View {
        VStack {
            Text("Total consumption")
                .font(.headline)
                .padding(.top)
                .padding(.horizontal)

            // Aggregate filteredHomeData by dataType so the sector chart shows two sectors
            let unit = UserSettings.shared.energyUnit
            let scale = displayScale(for: filteredHomeData.map(\.consumptionType))
            let grouped = Dictionary(grouping: filteredHomeData, by: { $0.consumptionType })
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
                .chartForegroundStyleScale(domain: scale.domain, range: scale.range)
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
    private func costBarChart(_ data: [PeriodData], _ sortedData: [PeriodData]) -> some View {
        // Compute aggregated cost sums from the single captured data set
        let scale = displayScale(for: sortedData.map(\.consumptionType))
        let aggregatedCostSumsLocal: [(timeKey: String, sum: Double)] = {
            let currency = UserSettings.shared.currencyIdentifier
            let grouped = Dictionary(grouping: sortedData) { $0.displayKey }
            return grouped.map { key, values in
                (timeKey: key, sum: values.reduce(0) { acc, item in acc + (item.totalCost.converted(to: currency)?.amount ?? 0.0) })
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
                            y: .value("Cost", dataSet.totalCost.amount)
                        )
                        .foregroundStyle(by: .value("Data Type", NSLocalizedString(dataSet.consumptionType.rawValue, comment: "")))
                    }
                    
                }
                .chartYAxisLabel(UserSettings.shared.currencyIdentifier)
                .chartForegroundStyleScale(domain: scale.domain, range: scale.range)
                .chartLegend(.visible)
                .chartOverlay { proxy in
                    readTappedPosition(proxy, aggregatedSums: aggregatedCostSumsLocal, data: data)
                }
                .popover(isPresented: Binding(
                    get: { selectedPeriodKey != nil },
                    set: { if !$0 { selectedPeriodKey = nil } }
                )) {
                    if let selectedPeriodKey {
                        barDetailsPopover(for: selectedPeriodKey, data: data)
                    }
                }
            }
        }
    }
    
    @ViewBuilder
    private func costChart(_ filteredHomeData: [PeriodData]) -> some View {
        VStack {
            Text("Total cost")
                .font(.headline)
                .padding(.top)
                .padding(.horizontal)

            // Aggregate filteredHomeData by dataType so the sector chart shows two sectors
            let currency = UserSettings.shared.currencyIdentifier
            let scale = displayScale(for: filteredHomeData.map(\.consumptionType))
            let grouped = Dictionary(grouping: filteredHomeData, by: { $0.consumptionType })
            let aggregated: [AggregatedData] = grouped.map { (key, values) in
                let total = values.reduce(0.0) { acc, item in
                    acc + (item.totalCost.converted(to: currency)?.amount ?? 0.0)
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
                .chartForegroundStyleScale(domain: scale.domain, range: scale.range)
                .chartBackground { chartProxy in
                    GeometryReader { geometry in
                        if let anchor = chartProxy.plotFrame {
                            let frame = geometry[anchor]
                            VStack {
                                Text(filteredHomeData.map(\.totalCost).reduce(.init(amount: 0, currency: currency), +).converted(to: currency)?.formatted() ?? "-")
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
}
