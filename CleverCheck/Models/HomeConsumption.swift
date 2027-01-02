//
//  HomeConsumption.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 30/11/2025.
//

import Foundation
import SwiftData

@Model
final class HomeConsumption: Comparable {
    enum ConsumptionType: String, Codable, CustomStringConvertible, CaseIterable {
        case total = "Total consumption"
        case home = "Home consumption"
        case charging = "Charging"
        case chargingRefunded = "Refunded charging"
        case chargingDiscount = "Discount on charging"
        case refundingOtherPlan = "Refunding for other plan"
        
        var description: String {
            NSLocalizedString(self.rawValue, comment: "")
        }
    }
    
    /// Switch between value sources. 'Invoice' always uses the values directly entered in the price elements, 'calculated' the seasonal or public values, 'automatic' the calculated ones when available, otherwise from invoice.
    enum ValueSource: String, Codable, CaseIterable {
        case invoice = "Invoice"
        case calculated = "Calculated"
        case automatic = "Automatic"
        
        var description: String {
            NSLocalizedString(self.rawValue, comment: "")
        }
        
        var longDescription: String {
            switch self {
            case .invoice:
                return NSLocalizedString("When using invoiced values, home consumptions and cost are calculated based on the entered values (most probably from an invoice).", comment: "")
            case .calculated:
                return NSLocalizedString("When using calculated values, the app tries to get measured values from a public data source (if configured) and processes related charging sessions to calculate home consumption and cost.", comment: "")
            case .automatic:
                return NSLocalizedString("When set to 'automatic', the app tries to first calculate and falls back to invoice values.", comment: "")
            }
        }
    }
    
    struct CostDTO: Hashable, Codable {
        var label: String
        var valueRaw: Double
        var currency: String
        var type: PriceElement.PriceElementType
        var excludeFromSimulation: Bool
        
        var value: Cost {
            get {
                return Cost(amount: abs(valueRaw), currency: currency)
            }
            set {
                valueRaw = newValue.amount
                currency = newValue.currency
            }
        }
        
        func costKWh(for consumptionKWh: Double) -> (label: String, value: Cost) {
            switch type {
            case .daily, .once:
                return (label, value)
            case .byConsumption(_):
                return (label, Cost(amount: value.amount * consumptionKWh, currency: value.currency))
            }
        }
    }
    
    struct PeriodDTO: Identifiable, Comparable, GraphItem {
        let id = UUID()
        let date: Date
        let granularity: PowerDataGranularity
        let timeZone: TimeZone
        let consumptionKWh: Double
        let costElements: [CostDTO]
        let consumptionType: ConsumptionType
        
        var legendLabel: String {
            consumptionType.rawValue
        }
        
        var displayColor: DisplayColor {
            consumptionType.color()
        }
        
        var displayKey: String {
            granularity.format(date: date, timeZone: timeZone)
        }
        
        var groupingKey: String {
            UserSettings.shared.groupingDateFormatter.string(from: date)
        }
        
        var consumption: Measurement<UnitEnergy> {
            Measurement(value: consumptionKWh, unit: .kilowattHours)
        }
        
        var cost: [(label: String, value: Cost)] {
            costElements.map { $0.costKWh(for: consumptionKWh) }
        }
        
        var totalCost: Cost {
            cost.reduce(Cost(amount: 0.0, currency: UserSettings.shared.currencyIdentifier)) { partialResult, costElement in
                let (_, value) = costElement
                return partialResult + value
            }
        }
        
        static func < (lhs: PeriodDTO, rhs: PeriodDTO) -> Bool {
            // Sort first by date and then by consumptionType
            if lhs.date == rhs.date {
                return lhs.consumptionType.rawValue < rhs.consumptionType.rawValue
            } else {
                return lhs.date < rhs.date
            }
        }
        
        static func == (lhs: PeriodDTO, rhs: PeriodDTO) -> Bool {
            lhs.date == rhs.date
        }
    }
    
    struct PowerPrices: Codable {
        let currency: String
        let pricesIncludeVAT: Bool
        let granularity: PowerDataGranularity
        let timeZoneIdentifier: String
        var prices: [Date: [CostDTO]]? // Dates are expected as UTC

        var timeZone: TimeZone {
            TimeZone(identifier: timeZoneIdentifier) ?? .current
        }

        private enum CodingKeys: String, CodingKey {
            case currency, pricesIncludeVAT, granularity, timeZone, timeZoneIdentifier, prices
        }

        init(
            currency: String,
            pricesIncludeVAT: Bool,
            granularity: PowerDataGranularity,
            timeZone: TimeZone,
            prices: [Date: [CostDTO]]?
        ) {
            self.currency = currency
            self.pricesIncludeVAT = pricesIncludeVAT
            self.granularity = granularity
            self.timeZoneIdentifier = timeZone.identifier
            self.prices = prices
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            currency = try container.decode(String.self, forKey: .currency)
            pricesIncludeVAT = try container.decode(Bool.self, forKey: .pricesIncludeVAT)
            granularity = try container.decode(PowerDataGranularity.self, forKey: .granularity)
            timeZoneIdentifier = try container.decodeIfPresent(String.self, forKey: .timeZoneIdentifier) ?? TimeZone.current.identifier
            prices = try container.decodeIfPresent([Date: [CostDTO]].self, forKey: .prices)
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(currency, forKey: .currency)
            try container.encode(pricesIncludeVAT, forKey: .pricesIncludeVAT)
            try container.encode(granularity, forKey: .granularity)
            try container.encode(timeZoneIdentifier, forKey: .timeZone)
            try container.encodeIfPresent(prices, forKey: .prices)
        }
        
        func getPrices(for dateUTC: Date) -> [CostDTO] {
            guard
                let prices,
                let latestDate = prices.keys
                    .filter({ $0 <= dateUTC })
                    .max(),
                let latestPrices = prices[latestDate]
            else {
                return []
            }

            return latestPrices.map { priceConsideringVAT(for: $0) }
        }
        
        func getPriceBlocks(from startUTC: Date, to endUTC: Date) -> [(start: Date, end: Date, sourceStart: Date, sourceEnd: Date, prices: [CostDTO])] {
            guard let prices, startUTC < endUTC else { return [] }

            let sortedDates = prices.keys.sorted()
            guard let firstDate = sortedDates.last(where: { $0 <= startUTC }) else { return [] }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone

            var dates = [firstDate]
            dates.append(contentsOf: sortedDates.filter { $0 > startUTC && $0 < endUTC })

            return dates.enumerated().compactMap { index, date in
                guard let priceBlock = prices[date] else { return nil }
                let sourceEnd = index + 1 < dates.count
                    ? dates[index + 1]
                    : (date.addingPeriod(granularity, calendar: calendar) ?? endUTC)
                let blockStart = max(date, startUTC)
                let blockEnd = min(sourceEnd, endUTC)
                guard blockStart < blockEnd, date < sourceEnd else { return nil }
                return (
                    start: blockStart,
                    end: blockEnd,
                    sourceStart: date,
                    sourceEnd: sourceEnd,
                    prices: priceBlock.map { priceConsideringVAT(for: $0) }
                )
            }
        }

        mutating func updatePrices(
            _ priceBlocks: [Date: [CostDTO]],
            homeConsumptionValidFromUTC: Date,
            homeConsumptionValidToUTC: Date,
            from startUTC: Date? = nil,
            to endUTC: Date? = nil
        ) async throws {
            let rangeStart = startUTC ?? homeConsumptionValidFromUTC
            let rangeEnd = endUTC ?? homeConsumptionValidToUTC

            var prices = prices ?? [:]
            prices = prices.filter { $0.key < rangeStart || $0.key >= rangeEnd }
            
            for (timestamp, priceBlock) in priceBlocks {
                prices[timestamp] = priceBlock
            }
            self.prices = prices
        }

        mutating func appendPrices(_ priceBlocks: [Date: [CostDTO]]) {
            var prices = prices ?? [:]
            for (timestamp, priceBlock) in priceBlocks where prices[timestamp] == nil {
                prices[timestamp] = priceBlock
            }
            self.prices = prices
        }

        private func priceConsideringVAT(for price: CostDTO) -> CostDTO {
            let includingVAT =  UserSettings.shared.displayGrossPrices
            if includingVAT && !self.pricesIncludeVAT {
                return CostDTO(
                    label: price.label,
                    valueRaw: price.valueRaw * (1 + UserSettings.shared.vatRate),
                    currency: price.currency,
                    type: price.type,
                    excludeFromSimulation: price.excludeFromSimulation
                )
            } else if !includingVAT && self.pricesIncludeVAT {
                return CostDTO(
                    label: price.label,
                    valueRaw: price.valueRaw / (1 + UserSettings.shared.vatRate),
                    currency: price.currency,
                    type: price.type,
                    excludeFromSimulation: price.excludeFromSimulation
                )
            } else {
                return price
            }
        }

        private func convertedAmount(of cost: Cost) -> Double {
            cost.converted(to: currency)?.amount ?? cost.amount
        }
    }
    
    struct PowerConsumptions: Codable {
        let serviceName: String
        let meteringPointID: String
        let granularity: PowerDataGranularity
        let timeZoneIdentifier: String
        var consumptionsKWh: [Date: Double]

        var timeZone: TimeZone {
            TimeZone(identifier: timeZoneIdentifier) ?? .current
        }

        private enum CodingKeys: String, CodingKey {
            case serviceName, meteringPointID, granularity, timeZone, timeZoneIdentifier, consumptionsKWh
        }

        init(
            serviceName: String,
            meteringPointID: String,
            granularity: PowerDataGranularity,
            timeZone: TimeZone,
            consumptionsKWh: [Date: Double]
        ) {
            self.serviceName = serviceName
            self.meteringPointID = meteringPointID
            self.granularity = granularity
            self.timeZoneIdentifier = timeZone.identifier
            self.consumptionsKWh = consumptionsKWh
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            serviceName = try container.decode(String.self, forKey: .serviceName)
            meteringPointID = try container.decode(String.self, forKey: .meteringPointID)
            granularity = try container.decode(PowerDataGranularity.self, forKey: .granularity)
            timeZoneIdentifier = try container.decodeIfPresent(String.self, forKey: .timeZoneIdentifier) ?? TimeZone.current.identifier
            consumptionsKWh = try container.decode([Date: Double].self, forKey: .consumptionsKWh)
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(serviceName, forKey: .serviceName)
            try container.encode(meteringPointID, forKey: .meteringPointID)
            try container.encode(granularity, forKey: .granularity)
            try container.encode(timeZoneIdentifier, forKey: .timeZone)
            try container.encode(consumptionsKWh, forKey: .consumptionsKWh)
        }
        
        var consumptions: [Date: Measurement<UnitEnergy>] {
            consumptionsKWh.mapValues { Measurement<UnitEnergy>(value: $0, unit: .kilowattHours) }
        }
        
        func consumption(at date: Date) -> Measurement<UnitEnergy>? {
            // Iterate through the sorted dates of consumptionsKWh and find the consumption where the given date is larger or equal
            let sortedDates = consumptionsKWh.keys.sorted()
            for consumptionDate in sortedDates {
                if date >= consumptionDate {
                    return .init(value: consumptionsKWh[consumptionDate] ?? 0.0, unit: .kilowattHours)
                } else {
                    break
                }
            }
            return nil
        }
        
        func consumption(from startDate: Date, to endDate: Date) -> Measurement<UnitEnergy> {
            // Sum up all consumptions between startDate and endDate. If a consumption period is longer than the requested period, we will only take the portion that falls within the requested period.
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            var totalConsumption: Double = 0.0
            for (consumptionStart, consumptionValue) in consumptionsKWh {
                guard let consumptionEnd = consumptionStart.addingPeriod(granularity, calendar: calendar) else { continue }
                let clippedStart = max(consumptionStart, startDate)
                let clippedEnd = min(consumptionEnd, endDate)
                if clippedStart < clippedEnd {
                    let portion = (clippedEnd.timeIntervalSince(clippedStart) / consumptionEnd.timeIntervalSince(consumptionStart)) * consumptionValue
                    totalConsumption += portion
                }
            }
            return .init(value: totalConsumption, unit: .kilowattHours)
        }
        
        func consumption(in monthString: String) -> Measurement<UnitEnergy> {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = timeZone
            formatter.dateFormat = "yyyy-MM"
            
            let totalConsumption = consumptionsKWh.filter {
                monthString == formatter.string(from: $0.key)
            }.reduce(0.0) { $0 + $1.value }
            return .init(value: totalConsumption, unit: .kilowattHours)
        }
    }
    
    var id: UUID = UUID()
    var name: String = ""
    var validFrom: Date = Date.now.startOfMonth
    var validUntil: Date = Date.now.endOfMonth
    var consumptionKWh: Double = 0.0
    var consumptionType: ConsumptionType = ConsumptionType.total
    var associatedLocation: Location?
    var prices: PowerPrices? = nil
    var consumptions: PowerConsumptions? = nil
    var comment: String = ""
    
    @Relationship(deleteRule: .cascade, inverse: \PriceElement.homeConsumption)
    var priceElements: [PriceElement]?
    
    @Relationship(deleteRule: .nullify, inverse: \ChargingSession.relatedHomeConsumption)
    var chargingSessions: [ChargingSession]?
    
    @Relationship(deleteRule: .nullify, inverse: \ChargingSession.relatedRefundingHomeConsumption)
    var refundedChargingSessions: [ChargingSession]?
    
    @Transient var consumption: Measurement<UnitEnergy> {
        get {
            return Measurement<UnitEnergy>(value: consumptionKWh, unit: .kilowattHours)
        }
        set {
            consumptionKWh = newValue.converted(to: .kilowattHours).value
        }
    }
    
    var calculateConsumption: Bool {
        UserSettings.shared.valueSource == .calculated || (UserSettings.shared.valueSource == .automatic && consumptions != nil)
    }
    
    var calculatePrices: Bool {
        UserSettings.shared.valueSource == .calculated || (UserSettings.shared.valueSource == .automatic && prices != nil)
    }
    
    var calculateData: Bool {
        calculateConsumption && calculatePrices
    }
    
    var description: String {
        if associatedLocation != nil {
            return "\(name) (\(associatedLocation!.name))"
        } else {
            return "\(name)"
        }
    }
    
    var descriptionWithDate: String {
        let dateFormatter = DateFormatter().shortMonthYear
        return "\(description) (\(dateFormatter.string(from: validUntil)))"
    }
    
    /// Calculates the number of days covered in each month within the validFrom to validUntil range.
    private var daysPerMonth: [String: Int] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = prices?.timeZone ?? consumptions?.timeZone ?? .current
        let monthFormatter = DateFormatter()
        monthFormatter.locale = Locale(identifier: "en_US_POSIX")
        monthFormatter.calendar = calendar
        monthFormatter.timeZone = calendar.timeZone
        monthFormatter.dateFormat = "yyyy-MM"
        
        // Determine the number of days in each covered month using the stored data timezone.
        var daysPerMonth: [String: Int] = [:]
        var currentDate = validFrom
        while currentDate < validUntil {
            let monthKey = monthFormatter.string(from: currentDate)
            
            // Determine the start of the month and next month
            let startOfMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: currentDate))!
            guard let endOfMonth = calendar.date(byAdding: .month, value: 1, to: startOfMonth) else {
                break
            }
            
            // Determine if currentDate is later than the first day of the month
            let monthStartDate = currentDate > startOfMonth ? currentDate : startOfMonth
            
            // Determine if validUntil is earlier than the last day of the month
            let monthEndDate = validUntil <= endOfMonth ? validUntil : endOfMonth
            
            // Calculate the number of days in this month portion
            let components = calendar.dateComponents([.day], from: monthStartDate, to: monthEndDate)
            daysPerMonth[monthKey] = components.day ?? 0
            
            // Move to the next month
            currentDate = endOfMonth
        }
        
        return daysPerMonth
    }
    
    private var numberOfDays: Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = prices?.timeZone ?? consumptions?.timeZone ?? .current
        let startDate = calendar.startOfDay(for: validFrom)
        let endDate = calendar.startOfDay(for: validUntil.addingTimeInterval(-1))
        let components = calendar.dateComponents([.day], from: startDate, to: endDate)
        return (components.day ?? 0) + 1
    }
    
    init(
        name: String,
        validFrom: Date,
        validUntil: Date,
        consumption: Measurement<UnitEnergy>,
        consumptionType: ConsumptionType = .total,
        associatedLocation: Location? = nil,
        comment: String? = nil
    ) {
        self.name = name
        self.validFrom = validFrom
        self.validUntil = validUntil
        self.consumptionKWh = consumption.converted(to: .kilowattHours).value
        self.consumptionType = consumptionType
        self.associatedLocation = associatedLocation
        if let comment {
            self.comment = comment
        }
    }
    
    //
    // MARK: - Overall Data Calculations
    //
    
    func data(in timeBox: TimeBox) async throws -> [PeriodDTO] {
        guard let granularity = await timeBox.selectedResolution.powerDataGranularity else { return [] }
        let timeBoxStart = await max(timeBox.timePeriod?.start ?? validFrom, validFrom)
        let timeBoxEnd = await min(timeBox.timePeriod?.end ?? validUntil, validUntil)
        debugPrint("Time period start: \(String(describing: await timeBox.timePeriod?.start)), end: \(String(describing: await timeBox.timePeriod?.end))")
        debugPrint("Valid from: \(validFrom), valid until: \(validUntil)")
        debugPrint("Calculating home consumption data for \(descriptionWithDate) from \(timeBoxStart) to \(timeBoxEnd) with granularity \(granularity)")
        guard validUntil > validFrom, timeBoxEnd > timeBoxStart else { return [] }
        
        func split(
            _ date: Date,
            _ timeZone: TimeZone,
            _ consumption: Measurement<UnitEnergy>,
            _ charging: Measurement<UnitEnergy>?,
            _ refundedCharging: Measurement<UnitEnergy>?,
            _ costElements: [CostDTO]
        ) -> [PeriodDTO] {
            let variableCostElements = costElements.filter { $0.type == .byConsumption(energyUnitSymbol: consumption.unit.symbol) }
            var result = [PeriodDTO]()
            var homeConsumptionValue = consumption
            if consumptionType == .total {
                if let charging {
                    // We subtract the charging consumption from the home consumption
                    homeConsumptionValue = homeConsumptionValue - charging
                    
                    // We only take over the variable elements multiplied by the charging consumption
                    result.append(PeriodDTO(
                        date: date,
                        granularity: granularity,
                        timeZone: timeZone,
                        consumptionKWh: charging.converted(to: .kilowattHours).value,
                        costElements: variableCostElements,
                        consumptionType: .charging
                    ))
                }
                
                if let refundedCharging {
                    // We subtract the refunded charging consumption from the home consumption
                    homeConsumptionValue = homeConsumptionValue - refundedCharging
                    
                    // We only take over the variable elements multiplied by the refunded charging consumption
                    result.append(PeriodDTO(
                        date: date,
                        granularity: granularity,
                        timeZone: timeZone,
                        consumptionKWh: refundedCharging.converted(to: .kilowattHours).value,
                        costElements: variableCostElements,
                        consumptionType: .chargingRefunded
                    ))
                }
                
                // Home consumption is the total minus charging and refunded charging
                result.append(PeriodDTO(
                    date: date,
                    granularity: granularity,
                    timeZone: timeZone,
                    consumptionKWh: homeConsumptionValue.converted(to: .kilowattHours).value,
                    costElements: costElements,
                    consumptionType: .home
                ))
            } else {
                // For non-total consumption types, we just return the consumption and cost as is
                result.append(PeriodDTO(
                    date: date,
                    granularity: granularity,
                    timeZone: timeZone,
                    consumptionKWh: consumption.converted(to: .kilowattHours).value,
                    costElements: costElements,
                    consumptionType: consumptionType
                ))
            }
            
            return result
        }
        
        // Get the related and refunded charging data
        let relatedChargingData = dataFromRelatedChargingSessions(granularity: granularity)
        let refundedChargingData = dataFromRelatedRefundedChargingSessions(granularity: granularity)
        
        var result = [PeriodDTO]()
        if calculateData {
            // We only include values in the result if we have the underlying data to calculate them. If we don't have the underlying data, we will return an empty array.
            if consumptions != nil, associatedLocation != nil {
                // Make sure to have the latest prices and consumptions
                try await refreshPrices()
                try await refreshConsumptions(mergePolicy: .appendIfMissing)
                
                guard let consumptions, let prices else { return [] }
                
                struct CostKey: Hashable {
                    let label: String
                    let currency: String
                    let type: PriceElement.PriceElementType
                    let excludeFromSimulation: Bool
                }

                func aggregatedCostElements(from startDate: Date, to endDate: Date) -> [CostDTO] {
                    let bucketConsumption = consumptions.consumption(from: startDate, to: endDate).converted(to: .kilowattHours).value
                    let priceBlocks = prices.getPriceBlocks(from: startDate, to: endDate)
                    guard !priceBlocks.isEmpty else { return [] }

                    var fixedAmounts = [CostKey: Double]()
                    var variableAmounts = [CostKey: Double]()
                    var templates = [CostKey: CostDTO]()
                    var order = [CostKey]()
                    var calendar = Calendar(identifier: .gregorian)
                    calendar.timeZone = consumptions.timeZone
                    let consumptionSegments = consumptions.consumptionsKWh.keys.sorted().compactMap { start -> (start: Date, end: Date, value: Double)? in
                        guard let value = consumptions.consumptionsKWh[start],
                              let end = start.addingPeriod(consumptions.granularity, calendar: calendar),
                              start < end else {
                            return nil
                        }
                        return (start, end, value)
                    }
                    var segmentIndex = 0

                    func consumptionValue(from startDate: Date, to endDate: Date) -> Double {
                        while segmentIndex < consumptionSegments.count && consumptionSegments[segmentIndex].end <= startDate {
                            segmentIndex += 1
                        }

                        var index = segmentIndex
                        var total = 0.0
                        while index < consumptionSegments.count {
                            let segment = consumptionSegments[index]
                            guard segment.start < endDate else { break }
                            let overlapStart = max(startDate, segment.start)
                            let overlapEnd = min(endDate, segment.end)
                            if overlapStart < overlapEnd {
                                let fraction = overlapEnd.timeIntervalSince(overlapStart) / segment.end.timeIntervalSince(segment.start)
                                total += segment.value * fraction
                            }
                            if segment.end <= endDate {
                                segmentIndex = index + 1
                            }
                            index += 1
                        }
                        return total
                    }

                    for block in priceBlocks {
                        let sourceDuration = block.sourceEnd.timeIntervalSince(block.sourceStart)
                        let blockDuration = block.end.timeIntervalSince(block.start)
                        guard sourceDuration > 0, blockDuration > 0 else { continue }
                        let blockConsumption = consumptionValue(from: block.start, to: block.end)
                        let timeFraction = blockDuration / sourceDuration

                        for price in block.prices {
                            let key = CostKey(
                                label: price.label,
                                currency: price.currency,
                                type: price.type,
                                excludeFromSimulation: price.excludeFromSimulation
                            )
                            if templates[key] == nil {
                                templates[key] = price
                                order.append(key)
                            }
                            switch price.type {
                            case .once, .daily:
                                fixedAmounts[key, default: 0] += price.value.amount * timeFraction
                            case .byConsumption:
                                variableAmounts[key, default: 0] += price.value.amount * blockConsumption
                            }
                        }
                    }

                    return order.compactMap { key in
                        guard var price = templates[key] else { return nil }
                        switch key.type {
                        case .once, .daily:
                            price.valueRaw = fixedAmounts[key, default: 0]
                        case .byConsumption:
                            price.valueRaw = bucketConsumption > 0 ? variableAmounts[key, default: 0] / bucketConsumption : 0
                        }
                        return price
                    }
                }

                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = consumptions.timeZone
                var currentDate = timeBoxStart
                while currentDate < timeBoxEnd {
                    guard let nextDate = currentDate.addingPeriod(granularity, calendar: calendar), nextDate > currentDate else { break }
                    let bucketEndDate = min(nextDate, timeBoxEnd)
                    let consumption = consumptions.consumption(from: currentDate, to: bucketEndDate)
                    let costElements = aggregatedCostElements(from: currentDate, to: bucketEndDate)

                    let split = split(
                        currentDate,
                        consumptions.timeZone,
                        consumption,
                        relatedChargingData?[currentDate]?.energy,
                        refundedChargingData?[currentDate]?.energy,
                        costElements
                    )
                    result.append(contentsOf: split)
                    currentDate = bucketEndDate
                }
            }
        } else {
            // In the invoice, we only have total values across the entire period from validFrom to validUntil, so we split them across the buckets within the given timeBox.
            let validDuration = validUntil.timeIntervalSince(validFrom)
            let selectedDuration = timeBoxEnd.timeIntervalSince(timeBoxStart)
            let timePortion = selectedDuration / validDuration
            let totalConsumptionKWh = consumptionKWh * timePortion
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = prices?.timeZone ?? consumptions?.timeZone ?? .current

            var currentDate = timeBoxStart
            while currentDate < timeBoxEnd {
                guard let nominalEndDate = currentDate.addingPeriod(granularity, calendar: calendar) else { break }
                let bucketEndDate = min(nominalEndDate, timeBoxEnd)
                let bucketDuration = bucketEndDate.timeIntervalSince(currentDate)
                let bucketPortion = bucketDuration / selectedDuration
                let bucketConsumptionKWh = totalConsumptionKWh * bucketPortion
                
                var bucketCost = [CostDTO]()
                if let priceElements {
                    for priceElement in priceElements {
                        let cost = priceElement.getConvertedCost() // We are in invoice mode, so we take the cost as is, without any further calculations
                        let valueRaw: Double
                        switch priceElement.type {
                        case .daily:
                            let totalCostInTimePortion = cost.value.amount * Double(numberOfDays) * timePortion
                            valueRaw = totalCostInTimePortion * bucketPortion
                        case .once:
                            let totalCostInTimePortion = cost.value.amount * timePortion
                            valueRaw = totalCostInTimePortion * bucketPortion
                        case .byConsumption(_):
                            valueRaw = cost.value.amount
                        }
                        bucketCost.append(CostDTO(
                            label: priceElement.label,
                            valueRaw: valueRaw,
                            currency: cost.value.currency,
                            type: priceElement.type,
                            excludeFromSimulation: priceElement.excludeFromSimulation
                        ))
                    }
                }
                
                let split = split(
                    currentDate,
                    consumptions?.timeZone ?? .current,
                    Measurement<UnitEnergy>(value: bucketConsumptionKWh, unit: .kilowattHours),
                    relatedChargingData?[currentDate]?.energy,
                    refundedChargingData?[currentDate]?.energy,
                    bucketCost
                )
                result.append(contentsOf: split)
                
                // Move on
                currentDate = bucketEndDate
            }
        }
        return result
    }
    
    //
    // MARK: - Aggregated Data from Related Charging Sessions
    //
    
    func dataFromRelatedChargingSessions(granularity: PowerDataGranularity?) -> [Date: (energy: Measurement<UnitEnergy>, cost: Cost)]? {
        if let chargingSessions, !chargingSessions.isEmpty {
            return getSessionData(chargingSessions, granularity)
        } else {
            return nil
        }
    }
    
    func dataFromRelatedRefundedChargingSessions(granularity: PowerDataGranularity?) -> [Date: (energy: Measurement<UnitEnergy>, cost: Cost)]? {
        if let refundedChargingSessions, !refundedChargingSessions.isEmpty {
            return getSessionData(refundedChargingSessions, granularity)
        } else {
            return nil
        }
    }
    
    private func getSessionData(_ chargingSessions: [ChargingSession], _ granularity: PowerDataGranularity?) -> [Date: (energy: Measurement<UnitEnergy>, cost: Cost)]? {
        // Aggregate the data from related charging sessions based on the specified granularity
        var aggregatedData: [Date: (energy: Measurement<UnitEnergy>, cost: Cost)]
        aggregatedData = [:]
        for session in chargingSessions {
            let sessionData = session.aggregatedData(period: granularity, timeZone: consumptions?.timeZone ?? .current)
            for (date, data) in sessionData {
                if let existingData = aggregatedData[date] {
                    aggregatedData[date] = (energy: existingData.energy + data.energy, cost: existingData.cost + data.cost)
                } else {
                    aggregatedData[date] = data
                }
            }
        }
        return aggregatedData
    }
    
    //
    // MARK: - Consumption Calculations
    //
    
    private var contractualConsumptionKWh: Double {
        max(consumptionKWh, 0.0)
    }

    private var measuredConsumptionKWh: Double? {
        guard let consumptions else { return nil }
        // If `consumptionsKWh` are period amounts, sum is correct.
        // If they are snapshots, adjust logic before enabling this in production.
        let total = consumptions.consumptionsKWh.reduce(0.0) { $0 + $1.value }
        return max(total, 0.0)
    }

    private func consumptionKWh(for source: ValueSource) -> Double {
        switch source {
        case .invoice:
            return contractualConsumptionKWh
        case .calculated:
            return measuredConsumptionKWh ?? 0.0
        case .automatic:
            return measuredConsumptionKWh ?? contractualConsumptionKWh
        }
    }
    
    func possibleChargingSessions(ignoreConsumptionType: Bool, modelContext: ModelContext, showRefundedSessions: Bool) -> [ChargingSession]? {
        if let chargingSessions = try? modelContext.fetch(FetchDescriptor<ChargingSession>(
            predicate: #Predicate { session in
                validFrom <= session.endTime && session.endTime < validUntil
            }
        )) {
            if chargingSessions.isEmpty {
                return nil
            } else {
                // Match the possible plan types
                var planType: ChargingCostPlan.PlanType? = nil
                if !ignoreConsumptionType {
                    if showRefundedSessions {
                        planType = .refunded
                    } else {
                        switch consumptionType {
                        case .refundingOtherPlan:
                            planType = .refunded
                        case .chargingDiscount:
                            planType = .homeDiscounted
                        case .charging:
                            planType = .homeConsumption
                        default:
                            planType = nil
                        }
                    }
                }
                
                var candidates = [ChargingSession]()
                if let planType {
                    candidates = chargingSessions.filter({ session in
                        session.chargingCostPlan?.planType == planType &&
                        (consumptionType == .chargingRefunded ? session.chargingCostPlan?.includedInOtherPlan?.charger?.location?.id == self.associatedLocation?.id : session.chargingCostPlan?.charger?.location?.id == self.associatedLocation?.id)
                    })
                } else {
                    // We return all sessions for the location
                    candidates = chargingSessions.filter({ session in
                        (consumptionType == .chargingRefunded ? session.chargingCostPlan?.includedInOtherPlan?.charger?.location?.id == self.associatedLocation?.id : session.chargingCostPlan?.charger?.location?.id == self.associatedLocation?.id)
                    })
                }
                return candidates.sorted(by: { $0.endTime < $1.endTime })
            }
        } else {
            return nil
        }
    }
    
    /// Simulates the cost of home consumption for a given time range and consumption and a given price per kWh. Only price elements not excluded from simulation are used. ValueType for the simulation is always .calculated.
    /// - Parameters:
    ///   - consumptionKWh: The consumption in kWh to simulate the cost for. This allows to simulate the cost for different consumption values than the one entered in the home consumption, e.g. for a future month or to see how the cost would have changed with a different consumption.
    ///   - pricePerKWh: The price per kWh to use for the consumption.
    ///   - start: The start date of the simulation period.
    ///   - end: The end date of the simulation period.
    /// - Returns: The simulated cost for the given consumption and time range.
    func simulateCost(of consumptionKWh: Double, with pricePerKWh: Cost, startTime: Date, endTime: Date) -> Cost {
        // Calculate the proportion of the time range (start to end) within the validFrom to validUntil range
        let duration: Double = endTime.timeIntervalSince(startTime) / 60
        let totalDuration = validUntil.timeIntervalSince(validFrom)
        guard totalDuration > 0 else {
            return .init(amount: 0.0)
        }
        let proportion = duration / totalDuration
        
        // Filter the price elements to be included in the simulation
        guard let priceElements else {
            return .init(amount: 0.0)
        }
        let includedPriceElements = priceElements.filter { $0.excludeFromSimulation == false }
        
        // Filter the included price elements by those with types .once and .daily
        let sumOfPriceElementsOnce = sumOfPriceElements(includedPriceElements.filter {
            if case .once = $0.type { return true } else { return false }
        }, valueSource: .calculated, startTime: startTime, endTime: endTime)
        let sumOfPriceElementsDaily = sumOfPriceElements(includedPriceElements.filter {
            if case .daily = $0.type { return true } else { return false }
        }, valueSource: .calculated, startTime: startTime, endTime: endTime)
        
        // Calculate the fixed costs (once + daily * number of days)
        let fixedCosts = sumOfPriceElementsOnce.amount + sumOfPriceElementsDaily.amount * Double(numberOfDays)
        
        // Calculate the variable cost
        let sumOfPriceElementsSpecific = sumOfPriceElements(includedPriceElements.filter {
            if case .byConsumption(_) = $0.type { return true } else { return false }
        }, valueSource: .calculated, startTime: startTime, endTime: endTime)
        
        // Add the given price per kWh
        let sumOfPriceElementsByConsumption = sumOfPriceElementsSpecific + pricePerKWh
        
        // Calculate simulated cost
        let simulatedCost = fixedCosts * proportion + sumOfPriceElementsByConsumption.amount * consumptionKWh
        return .init(amount: simulatedCost)
    }
    
    func sumOfPriceElementsByConsumption(valueSource: ValueSource, startTime: Date? = nil, endTime: Date? = nil) -> Cost {
        if let priceElements {
            let specificPriceElements = priceElements.filter {
                if case .byConsumption(_) = $0.type { return true } else { return false }
            }
            return sumOfPriceElements(specificPriceElements, valueSource: valueSource, startTime: startTime, endTime: endTime)
        }
        return .init(amount: 0.0)
    }
    
    func sumOfPriceElementsDaily(valueSource: ValueSource, startTime: Date? = nil, endTime: Date? = nil) -> Cost {
        if let priceElements {
            let specificPriceElements = priceElements.filter {
                if case .daily = $0.type { return true } else { return false }
            }
            return sumOfPriceElements(specificPriceElements, valueSource: valueSource, startTime: startTime, endTime: endTime)
        }
        return .init(amount: 0.0)
    }
    
    func sumOfPriceElementsOnce(valueSource: ValueSource, startTime: Date? = nil, endTime: Date? = nil) -> Cost {
        if let priceElements {
            let specificPriceElements = priceElements.filter {
                if case .once = $0.type { return true } else { return false }
            }
            return sumOfPriceElements(specificPriceElements, valueSource: valueSource, startTime: startTime, endTime: endTime)
        }
        return .init(amount: 0.0)
    }
    
    private func sumOfPriceElements(_ priceElements: [PriceElement], valueSource: ValueSource, startTime: Date? = nil, endTime: Date? = nil, timeZone: TimeZone? = nil) -> Cost {
        return .init(
            amount: priceElements.reduce(0.0) { $0 + $1.getConvertedCost(startTime: startTime, endTime: endTime, timeZone: timeZone).value.amount }
        )
    }
    
    static func < (lhs: HomeConsumption, rhs: HomeConsumption) -> Bool {
        lhs.validUntil < rhs.validUntil
    }
}

