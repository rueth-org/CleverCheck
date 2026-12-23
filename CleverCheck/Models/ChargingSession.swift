//
//  ChargingSession.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 22/11/2025.
//

import Foundation
import SwiftData
import SwiftUI

@Model
final class ChargingSession: Comparable {
    enum CostCalculationMethod: Codable {
        case absolute
        case specific
        case both
        case none
        
        func description() -> LocalizedStringKey {
            switch self {
            case .absolute: return "Absolut cost"
            case .specific: return "Specific cost"
            case .both: return "Absolut and specific cost"
            case .none: return "No cost"
            }
        }
    }
    
    var id: UUID = UUID()
    var startTime: Date?
    var endTime: Date = Date.now
    var chargedEnergyKWh: Double = 0.0
    var chargingCostPlan: ChargingCostPlan?
    var chargingCost: Cost?
    var specificChargingCost: Cost?
    var costCalculationMethod: CostCalculationMethod = CostCalculationMethod.none
    var estimatedRealCost: Cost?
    var relatedHomeConsumption: HomeConsumption?
    var relatedRefundingHomeConsumption: HomeConsumption?
    var mileageKilometer: Double?
    var initialSOC: Double?
    var finalSOC: Double?
    var comment: String?
    var template: ChargingSessionTemplate?
    
    @Transient var chargedEnergy: Measurement<UnitEnergy> {
        get {
            return Measurement<UnitEnergy>(value: chargedEnergyKWh, unit: .kilowattHours)
        }
        set {
            chargedEnergyKWh = newValue.converted(to: .kilowattHours).value
        }
    }
    
    @Transient var mileage: Measurement<UnitLength>? {
        get {
            if let mileageKilometer {
                return Measurement<UnitLength>(value: mileageKilometer, unit: .kilometers)
            } else {
                return nil
            }
        }
        set {
            mileageKilometer = newValue?.converted(to: .kilometers).value
        }
    }
    
    var estimatedStartTime: Date? {
        // We need either a start time, or the charger's maxPowerKW
        if let startTime { return startTime }
        if let charger = chargingCostPlan?.charger, let maxPowerKW = charger.maxPowerKW {
            // We can estimate the duration of the charging session by dividing the charged energy by the max power of the charger
            let estimatedDurationHours = chargedEnergyKWh / maxPowerKW
            let startTime = endTime.addingTimeInterval(-estimatedDurationHours * 3600)
            return startTime
        }
        return nil
    }
    
    var description: String {
        "\(UserSettings.shared.shortDateFormatter.string(from: endTime)) - \(chargingCostPlan?.descriptionLong ?? "Unknown plan"): \(chargedEnergyFormatted)"
    }
    
    var chargedEnergyFormatted: String {
        chargedEnergy.converted(to: UserSettings.shared.energyUnit).formatted(.measurement(width: .narrow, usage: .asProvided))
    }
    
    var totalChargingCost: Cost {
        switch costCalculationMethod {
        case .none: return .init(amount: 0.0)
        case .absolute:
            if let chargingCost {
                return chargingCost.converted(to: UserSettings.shared.currencyIdentifier) ?? chargingCost
            } else {
                return .init(amount: 0.0)
            }
        case .specific:
            var totalCost = 0.0
            if let specificChargingCost {
                totalCost += (specificChargingCost.converted(to: UserSettings.shared.currencyIdentifier)?.amount ?? specificChargingCost.amount) * chargedEnergy(in: UserSettings.shared.energyUnit).value
            }
            let convertedTotalCost = UserSettings.shared.convertEnergyPrice(amount: totalCost, from: .kilowattHours, to: UserSettings.shared.energyUnit)
            return .init(amount: convertedTotalCost)
        case .both:
            var totalCost = 0.0
            if let specificChargingCost {
                totalCost += (specificChargingCost.converted(to: UserSettings.shared.currencyIdentifier)?.amount ?? specificChargingCost.amount) * chargedEnergy(in: UserSettings.shared.energyUnit).value
            }
            if let chargingCost {
                totalCost += chargingCost.converted(to: UserSettings.shared.currencyIdentifier)?.amount ?? chargingCost.amount
            }
            let convertedTotalCost = UserSettings.shared.convertEnergyPrice(amount: totalCost, from: .kilowattHours, to: UserSettings.shared.energyUnit)
            return .init(amount: convertedTotalCost)
        }
    }
    
    var isTemplate: Bool {
        self.template != nil
    }
    
    init(
        startTime: Date? = nil,
        endTime: Date,
        chargedEnergy: Measurement<UnitEnergy>,
        chargingCostPlan: ChargingCostPlan,
        chargingCost: Cost? = nil,
        specificChargingCost: Cost? = nil,
        costCalculationMethod: CostCalculationMethod = .none,
        mileage: Measurement<UnitLength>? = nil,
        initialSOC: Double? = nil,
        finalSOC: Double? = nil,
        useDefaultFinalSOC: Bool = false,
        comment: String? = nil
    ) {
        self.startTime = startTime
        self.endTime = endTime
        self.chargedEnergyKWh = chargedEnergy.converted(to: .kilowattHours).value
        self.chargingCostPlan = chargingCostPlan
        self.chargingCost = chargingCost
        self.specificChargingCost = specificChargingCost
        self.costCalculationMethod = costCalculationMethod
        self.mileageKilometer = mileage?.converted(to: .kilometers).value
        self.initialSOC = initialSOC
        if useDefaultFinalSOC, chargingCostPlan.car != nil {
            self.finalSOC = chargingCostPlan.car!.defaultSOC
        } else {
            self.finalSOC = finalSOC
        }
        self.comment = comment
    }
    
    /// Aggregates the charging session data into time buckets based on the specified period (granularity) and returns a dictionary mapping each bucket's start time to the corresponding energy consumed and cost incurred during that bucket.
    /// - Parameters:
    ///   - period: The granularity of the time buckets for aggregation (e.g., minute, quarter, hour, day, month). If nil, the method returns the total energy and cost for the entire charging session, with the month start of the end time as the key.
    ///   - modelContext: The model context used for any necessary calculations or data fetching.
    /// - Returns: A dictionary mapping each bucket's start time to the corresponding energy consumed and cost incurred during that bucket, or the total energy and cost for the entire charging session, if start time cannot be determined or period is nil.
    func aggregatedData(period: PowerDataGranularity?, modelContext: ModelContext) async -> [Date: (energy: Measurement<UnitEnergy>, cost: Cost)] {
        var aggregatedData: [Date: (energy: Measurement<UnitEnergy>, cost: Cost)] = [:]
        
        // Resolve the cost used for all buckets once. We only care about direct cost and disregard estimated cost.
        let costToAggregate: Cost?
        let totalCost = totalChargingCost
        if totalCost.amount != 0 {
            costToAggregate = totalCost
        } else {
            costToAggregate = nil
        }
        
        if let period = period, let aggregationStartTime = self.estimatedStartTime {
            // Calculate the duration of the charging session in seconds
            let durationSeconds = endTime.timeIntervalSince(aggregationStartTime)
            guard durationSeconds > 0, chargedEnergyKWh > 0 else {
                return aggregatedData
            }
            
            // Calculate the energy consumed per second
            let energyPerSecond = chargedEnergyKWh / durationSeconds
            
            // Granularity can either be minute, quarter or hour, and each data bucket needs to start at a defined start, e.g., for quarter, it needs to start at 00, 15, 30 or 45 minutes past the hour. For hour, it needs to start at 00 minutes past the hour. For minute, it can start at any second.
            let calendar = Calendar.current
            
            // The aggregation start time could be any value, but we need to align it to the start of the period for the given granularity
            let alignedAggregationStartTime: Date
            switch period {
            case .quarterHour:
                let minute = calendar.component(.minute, from: aggregationStartTime)
                let alignedMinute: Int
                switch minute {
                case 0...14: alignedMinute = 0
                case 15...29: alignedMinute = 15
                case 30...44: alignedMinute = 30
                case 45...59: alignedMinute = 45
                default: alignedMinute = 0
                }
                alignedAggregationStartTime = calendar.date(bySettingHour: calendar.component(.hour, from: aggregationStartTime), minute: alignedMinute, second: 0, of: aggregationStartTime) ?? aggregationStartTime
            case .hour:
                alignedAggregationStartTime = calendar.date(bySettingHour: calendar.component(.hour, from: aggregationStartTime), minute: 0, second: 0, of: aggregationStartTime) ?? aggregationStartTime
            case .day:
                alignedAggregationStartTime = calendar.startOfDay(for: aggregationStartTime)
            case .month:
                alignedAggregationStartTime = calendar.date(from: calendar.dateComponents([.year, .month], from: aggregationStartTime)) ?? aggregationStartTime
            }
            
            var currentTime = alignedAggregationStartTime
            
            while currentTime < endTime {
                // Determine the end time for the current bucket based on the granularity
                let bucketEndTime: Date
                switch period {
                case .quarterHour:
                    bucketEndTime = calendar.date(byAdding: .minute, value: 15, to: currentTime) ?? endTime
                case .hour:
                    bucketEndTime = calendar.date(byAdding: .hour, value: 1, to: currentTime) ?? endTime
                case .day:
                    bucketEndTime = calendar.date(byAdding: .day, value: 1, to: currentTime) ?? endTime
                case .month:
                    bucketEndTime = calendar.date(byAdding: .month, value: 1, to: currentTime) ?? endTime
                }
                
                // Ensure we don't go beyond the end time of the charging session
                let effectiveBucketEndTime = min(bucketEndTime, endTime)
                
                // Calculate the duration of the current bucket in seconds; if the aggregation start time is after the current time, we need to clip the duration to the aggregation start time
                let bucketDurationSeconds = effectiveBucketEndTime.timeIntervalSince(max(currentTime, aggregationStartTime))
                
                // Calculate the energy consumed in this bucket
                let energyInBucket = energyPerSecond * bucketDurationSeconds
                
                // Calculate the cost for this bucket based on the selected cost basis and
                // the proportion of energy consumed in this bucket.
                let proportionOfEnergy = energyInBucket / chargedEnergyKWh
                let costInBucket: Cost
                if let costToAggregate {
                    costInBucket = Cost(
                        amount: costToAggregate.amount * proportionOfEnergy,
                        currency: costToAggregate.currency
                    )
                } else {
                    costInBucket = Cost(amount: 0.0)
                }
                
                // Store the aggregated data for the current bucket
                aggregatedData[currentTime] = (
                    energy: Measurement<UnitEnergy>(value: energyInBucket, unit: .kilowattHours),
                    cost: costInBucket
                )
                
                // Move to the next bucket
                currentTime = bucketEndTime
            }
            
            // Return the resulting aggregated data
            return aggregatedData
        } else {
            // No aggregation period specified or start time is not available, return the total energy and cost for the entire charging session with the start of the month of the end time as key
            let calendar = Calendar.current
            let startOfMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: endTime)) ?? endTime
            let totalEnergy = Measurement<UnitEnergy>(value: chargedEnergyKWh, unit: .kilowattHours)
            return [startOfMonth: (energy: totalEnergy, cost: costToAggregate ?? Cost(amount: 0.0))]
        }
    }

    func chargedEnergy(in unitEnergy: UnitEnergy) -> Measurement<UnitEnergy> {
        chargedEnergy.converted(to: unitEnergy)
    }
    
    func estimateRealCost(modelContext: ModelContext) async throws -> (cost: Cost, refundingHomeConsumption: HomeConsumption?) {
        // We need a location
        guard let location = chargingCostPlan?.charger?.location else {
            throw PowerPriceDataService.EnergyDataError.noLocation
        }
        
        // We need a related home consumption
        guard var relatedHomeConsumption = relatedHomeConsumption else {
            throw PowerPriceDataService.EnergyDataError.noRelatedHomeConsumption
        }
        
        var returnRefundingHomeConsumption: HomeConsumption? = nil
        if relatedHomeConsumption.consumptionType == .refundingOtherPlan {
            // If the type is refundingOtherPlan, we need to find the home consumption related to this other plan
            if let relatedRefundingHomeConsumption {
                relatedHomeConsumption = relatedRefundingHomeConsumption
                returnRefundingHomeConsumption = relatedRefundingHomeConsumption
            } else {
                if let candidates = possibleHomeConsumptions(modelContext: modelContext), candidates.count > 0 {
                    debugPrint("Found \(candidates.count) candidate home consumptions for refunding plan")
                    debugPrint(candidates.map { $0.description }.joined(separator: "\n"))
                    let selectedCandidate: HomeConsumption
                    if candidates.count == 1 {
                        selectedCandidate = candidates[0]
                    } else {
                        // Filter further by home consumption type .total or .home
                        let filteredCandidates = candidates.filter { consumption in
                            consumption.consumptionType == .total || consumption.consumptionType == .home
                        }
                        if filteredCandidates.count == 1 {
                            selectedCandidate = filteredCandidates[0]
                        } else {
                            // There are too many candidates, we can't determine which one is the right one, so we throw an error
                            throw PowerPriceDataService.EnergyDataError.multipleRelatedHomeConsumptions(filteredCandidates.map { $0.description })
                        }
                    }
                    relatedHomeConsumption = selectedCandidate
                    returnRefundingHomeConsumption = selectedCandidate
                } else {
                    throw PowerPriceDataService.EnergyDataError.noRelatedRefundingHomeConsumption
                }
            }
        }
        
        // Check if related home consumption is of type .total or .home, everything else does not makes sense
        if relatedHomeConsumption.consumptionType != .total && relatedHomeConsumption.consumptionType != .home {
            throw PowerPriceDataService.EnergyDataError.invalidRelatedHomeConsumptionType
        }
        
        // We need either a start time, or the charger's maxPowerKW, to be able to estimate the real cost
        var startTime: Date? = self.startTime
        if startTime == nil, let charger = chargingCostPlan?.charger {
            if let maxPowerKW = charger.maxPowerKW {
                // We can estimate the duration of the charging session by dividing the charged energy by the max power of the charger
                let estimatedDurationHours = chargedEnergyKWh / maxPowerKW
                startTime = endTime.addingTimeInterval(-estimatedDurationHours * 3600)
            } else {
                // We don't have a start time, and we can't estimate it, so we can't estimate the real cost
                throw PowerPriceDataService.EnergyDataError.cannotDetermineDuration
            }
        }
        
        guard let startTime = startTime else {
            throw PowerPriceDataService.EnergyDataError.cannotDetermineDuration
        }
        
        // Calculate the consumed energy per minute
        let durationMinutes: Double = endTime.timeIntervalSince(startTime) / 60
        if durationMinutes.isZero {
            throw PowerPriceDataService.EnergyDataError.cannotDetermineDuration
        }
        let energyPerMinute: Double = chargedEnergyKWh / durationMinutes
        
        // Use singleton energy data service and retrieve the power price for the time of the charging session
        let energyDataService = PowerPriceDataService.shared
        let energyPrices = try await energyDataService.dayAheadPrices(for: location, from: startTime, to: endTime)
        
        // Calculate the real cost by multiplying the energy price for each minute with the energy consumed in that minute, and summing up the total cost
        var totalCost: Cost = .init(amount: 0.0)
        var currentTime = startTime

        func intervalEnd(for price: PowerPrice) -> Date? {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = price.timeZone
            return price.timeUTC.addingPeriod(price.granularity, calendar: calendar)
        }
        
        while currentTime < endTime {
            // Find the energy price for the current time
            if let price = energyPrices.first(where: {
                guard let end = intervalEnd(for: $0) else { return false }
                return $0.timeUTC <= currentTime && currentTime < end
            }) {
                // Add the cost for this minute to the total cost
                let cost = relatedHomeConsumption.simulateCost(of: energyPerMinute, with: price.pricePerKWh, startTime: currentTime, endTime: currentTime.addingTimeInterval(60))
                    
                totalCost += cost
            } else {
                throw PowerPriceDataService.EnergyDataError.notFound("No energy price found for time \(currentTime)")
            }
            currentTime = currentTime.addingTimeInterval(60) // Move to the next minute
        }
        
        return (cost: totalCost, refundingHomeConsumption: returnRefundingHomeConsumption)
    }
    
    func possibleHomeConsumptions(modelContext: ModelContext, ignoreDate: Bool = false) -> [HomeConsumption]? {
        if let homeConsumptions = try? modelContext.fetch(FetchDescriptor<HomeConsumption>()) {
            if homeConsumptions.isEmpty {
                return nil
            } else {
                // Get all home consumptions related to the same location as the charging session's plan, if available
                var candidates: [HomeConsumption] = homeConsumptions
                
                if let chargingCostPlan, let location = chargingCostPlan.charger?.location {
                    candidates = candidates.filter { consumption in
                        consumption.associatedLocation != nil && consumption.associatedLocation!.id == location.id
                    }
                }
                
                // Apply time filter if needed
                if !ignoreDate {
                    candidates = candidates.filter { consumption in
                        consumption.validFrom <= endTime && endTime <= consumption.validUntil
                    }
                }
                
                return candidates.isEmpty ? nil : candidates.sorted(by: { $0.descriptionWithDate < $1.descriptionWithDate })
            }
        } else {
            return nil
        }
    }
    
    func possibleHomeConsumptionsRefunded(modelContext: ModelContext, ignorePlan: Bool, ignoreDate: Bool) -> [HomeConsumption]? {
        if let homeConsumptions = try? modelContext.fetch(FetchDescriptor<HomeConsumption>()) {
            if homeConsumptions.isEmpty {
                return nil
            } else {
                var candidates: [HomeConsumption] = homeConsumptions
                
                // First try to identify matching plans
                if let chargingCostPlan, !ignorePlan {
                    // Find the refunding plan, which should be available, as we only deal with refunded plan type
                    if let refundingPlan = chargingCostPlan.includedInOtherPlan {
                        // Now locate the charger
                        if let location = refundingPlan.charger?.location {
                            // This location should match the location of home consumption
                            candidates = candidates.filter { consumption in
                                consumption.associatedLocation != nil && consumption.associatedLocation!.id == location.id
                            }
                        }
                    }
                }
                
                // Apply time filter if needed
                if !ignoreDate {
                    candidates = candidates.filter { consumption in
                        consumption.validFrom <= endTime && endTime <= consumption.validUntil
                    }
                }
                
                debugPrint("Found \(candidates.count) candidate home consumptions for refunding plan: \(candidates.map { $0.descriptionWithDate }.joined(separator: ", "))")
                
                return candidates.isEmpty ? nil : candidates.sorted(by: { $0.descriptionWithDate < $1.descriptionWithDate })
            }
        } else {
            return nil
        }
    }
    
    static func < (lhs: ChargingSession, rhs: ChargingSession) -> Bool {
        lhs.endTime < rhs.endTime
    }
}

