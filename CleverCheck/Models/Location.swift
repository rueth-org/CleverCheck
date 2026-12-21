//
//  Location.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 22/11/2025.
//

import Foundation
import SwiftData
import SwiftUI

@Model
final class Location: Identifiable {
    struct Data: Identifiable, GraphItem {
        let id = UUID()
        let groupingKey: String
        let displayKey: String
        let dataType: HomeConsumption.ConsumptionType
        let consumption: Measurement<UnitEnergy>
        let cost: Cost
        
        var legendLabel: String {
            dataType.rawValue
        }
        
        var displayColor: DisplayColor {
            dataType.color()
        }
        
        static func < (lhs: Location.Data, rhs: Location.Data) -> Bool {
            lhs.displayKey < rhs.displayKey
        }
        
        static func == (lhs: Location.Data, rhs: Location.Data) -> Bool {
            lhs.displayKey == rhs.displayKey
        }
    }
    
    var id: UUID = UUID()
    var name: String = ""
    var powerPriceServiceName: String?
    var powerPriceRegion: String?
    var isArchived: Bool = false
    
    @Relationship(deleteRule: .nullify, inverse: \HomeConsumption.associatedLocation)
    var associatedHomeConsumptions: [HomeConsumption]?
    
    @Relationship(deleteRule: .nullify, inverse: \Charger.location)
    var chargers: [Charger]?
    
    init(name: String) {
        self.name = name
    }
    
    /// Returns all related home consumptions in the given time box, or all if no time box is given.
    /// - Parameter timeBox: The given time box.
    /// - Returns: The home consumptions in the given time box.
    @MainActor
    func homeConsumptions(in timeBox: TimeBox?) -> [HomeConsumption] {
        guard let associatedHomeConsumptions else { return [] }
        if let timeBox {
            return associatedHomeConsumptions.filter { timeBox.contains($0.validUntil) }.sorted(by: { $0.validUntil < $1.validUntil})
        } else {
            return associatedHomeConsumptions.sorted(by: { $0.validUntil < $1.validUntil})
        }
    }
    
    @MainActor
    func data(in timeBox: TimeBox, modelContext: ModelContext) async throws -> [HomeConsumption.PeriodDTO] {
        guard let granularity = timeBox.selectedResolution.powerPriceGranularity else { return [] }
        typealias PeriodDTO = HomeConsumption.PeriodDTO
        
        // Build a cache key using essential inputs that influence the result
        let startTs = timeBox.timePeriod?.start.timeIntervalSince1970 ?? 0
        let endTs = timeBox.timePeriod?.end.timeIntervalSince1970 ?? 0
        let key = "loc:" + id.uuidString + "|gra:\(granularity.rawValue)|start:\(startTs)|end:\(endTs)|gross:\(UserSettings.shared.displayGrossPrices)|energyUnit:\(UserSettings.shared.energyUnit.symbol)|source:\(UserSettings.shared.valueSource.rawValue)"
        
        // Try cached value
        if !UserSettings.shared.disableCache, let cached = Location.cachedData(forKey: key) {
            return cached
        }

        // Get related home consumptions and create result variable
        let homeConsumptions = homeConsumptions(in: timeBox)
        var result = [PeriodDTO]()
        
        // Fast-path when no consumptions
        if homeConsumptions.isEmpty {
            Location.storeCachedData(result, forKey: key)
            return []
        }
        
        // Precompute per-consumption period dictionaries to avoid repeated work inside the month loop
        var homePerPeriod: [Date: PeriodDTO] = [:]
        var chargingPerPeriod: [Date: PeriodDTO] = [:]
        var chargingRefundedPerPeriod: [Date: PeriodDTO] = [:]
        var chargingDiscountPerPeriod: [Date: PeriodDTO] = [:]
        var refundingOtherPlanPerPeriod: [Date: PeriodDTO] = [:]
        
        // Get the refunded sessions related to this location in the given time period
        let refundedChargingPerPeriod = await refundedChargingPerPeriod(in: timeBox, modelContext: modelContext)
        
        for homeConsumption in homeConsumptions {
            let data = try await homeConsumption.data(in: timeBox, modelContext: modelContext)
            for (date, periodData) in data {
                // Get the refunded consumption for this period - we ignore the refunded cost, they should be zero
                let refundedConsumption = refundedChargingPerPeriod[date]?.consumption
                switch periodData.consumptionType {
                case .total:
                    if let refundedConsumption, let split = periodData.split(for: refundedConsumption) {
                        if let existing = homePerPeriod[date] {
                            homePerPeriod[date] = existing.add(periodDTO: split.remaining)
                        } else {
                            homePerPeriod[date] = split.remaining
                        }
                        if let existing = chargingRefundedPerPeriod[date] {
                            chargingRefundedPerPeriod[date] = existing.add(periodDTO: split.split)
                        } else {
                            chargingRefundedPerPeriod[date] = split.split
                        }
                    } else {
                        if let existing = homePerPeriod[date] {
                            homePerPeriod[date] = existing.add(periodDTO: periodData)
                        } else {
                            homePerPeriod[date] = periodData
                        }
                    }
                case .home:
                    if let existing = homePerPeriod[date] {
                        homePerPeriod[date] = existing.add(periodDTO: periodData)
                    } else {
                        homePerPeriod[date] = periodData
                    }
                case .charging:
                    if let existing = chargingPerPeriod[date] {
                        chargingPerPeriod[date] = existing.add(periodDTO: periodData)
                    } else {
                        chargingPerPeriod[date] = periodData
                    }
                case .chargingDiscount:
                    if let existing = chargingDiscountPerPeriod[date] {
                        chargingDiscountPerPeriod[date] = existing.add(periodDTO: periodData)
                    } else {
                        chargingDiscountPerPeriod[date] = periodData
                    }
                case .chargingRefunded:
                    if let existing = chargingRefundedPerPeriod[date] {
                        chargingRefundedPerPeriod[date] = existing.add(periodDTO: periodData)
                    } else {
                        chargingRefundedPerPeriod[date] = periodData
                    }
                case .refundingOtherPlan:
                    if let existing = refundingOtherPlanPerPeriod[date] {
                        refundingOtherPlanPerPeriod[date] = existing.add(periodDTO: periodData)
                    } else {
                        refundingOtherPlanPerPeriod[date] = periodData
                    }
                }
            }
        }
        
        // Add the values of the period dictionaries to the result
        result.append(contentsOf: homePerPeriod.values)
        result.append(contentsOf: chargingPerPeriod.values)
        result.append(contentsOf: chargingRefundedPerPeriod.values)
        result.append(contentsOf: chargingDiscountPerPeriod.values)
        result.append(contentsOf: refundingOtherPlanPerPeriod.values)
        return result
    }
    
    @MainActor
    private func refundedChargingPerPeriod(in timeBox: TimeBox, modelContext: ModelContext) async -> [Date: (consumption: Measurement<UnitEnergy>, cost: Cost)] {
        guard let granularity = timeBox.selectedResolution.powerPriceGranularity else { return [:] }
        
        // Load all charging cost plans
        let request = FetchDescriptor<ChargingCostPlan>(predicate: #Predicate<ChargingCostPlan> { _ in true })
        var allPlans: [ChargingCostPlan]
        do {
            allPlans = try modelContext.fetch(request)
        } catch {
            return [:]
        }
        
        // Filter by plans of type .refunded
        let refundedPlans = allPlans.filter { $0.planType == .refunded }
        
        // Get all plans, the chargers of which are related to the location
        let allRelatedPlans = refundedPlans.filter { plan in
            plan.charger?.location == self
        }
        
        guard !allRelatedPlans.isEmpty else { return [:] }
        
        // Get all charging session for these plans in the given time box
        // Flatten child plan chargingSessions (optional arrays) into a single [ChargingSession]
        let relatedSessionsInRange: [ChargingSession] = allRelatedPlans.flatMap { $0.chargingSessions(in: timeBox) }
        
        // Get the aggregated data per session and sum them up per period. We use the granularity to determine the grouping key for each session.
        var periodData: [Date: (consumption: Measurement<UnitEnergy>, cost: Cost)] = [:]
        for session in relatedSessionsInRange {
            let sessionData = await session.aggregatedData(period: granularity, modelContext: modelContext)
            
            // Add to periodData
            for (periodKey, data) in sessionData {
                if let existingData = periodData[periodKey] {
                    periodData[periodKey] = (consumption: existingData.consumption + data.energy, cost: existingData.cost + data.cost)
                } else {
                    periodData[periodKey] = (consumption: data.energy, cost: data.cost)
                }
            }
        }
        
        return periodData
    }
    
    // MARK: - Simple in-memory cache for data(in:)
    private struct CacheEntry {
        let timestamp: Date
        let data: [HomeConsumption.PeriodDTO]
    }

    private static var cache: [String: CacheEntry] = [:]
    private static let cacheQueue = DispatchQueue(label: "CleverCheck.Location.data.cache", attributes: .concurrent)
    private static let cacheTTL: TimeInterval = 60 // seconds

    private static func cachedData(forKey key: String) -> [HomeConsumption.PeriodDTO]? {
        var entry: CacheEntry?
        cacheQueue.sync {
            entry = cache[key]
        }
        if let entry = entry {
            if Date().timeIntervalSince(entry.timestamp) <= cacheTTL {
                return entry.data
            } else {
                // expired; remove it
                cacheQueue.async(flags: .barrier) {
                    cache.removeValue(forKey: key)
                }
            }
        }
        return nil
    }

    private static func storeCachedData(_ data: [HomeConsumption.PeriodDTO], forKey key: String) {
        let entry = CacheEntry(timestamp: Date(), data: data)
        cacheQueue.async(flags: .barrier) {
            cache[key] = entry
        }
    }

    /// Public helper to manually invalidate the cache for a specific key or all keys
    static func invalidateCache(forKey key: String? = nil) {
        if let key = key {
            cacheQueue.async(flags: .barrier) {
                cache.removeValue(forKey: key)
            }
        } else {
            cacheQueue.async(flags: .barrier) {
                cache.removeAll()
            }
        }
    }
    
    class func classString() -> String {
        return NSStringFromClass(self)
    }
}

extension HomeConsumption.ConsumptionType {
    func color() -> DisplayColor {
        switch self {
        case .total: return .gray
        case .home: return .blue
        case .charging: return .green
        case .chargingDiscount: return .orange
        case .chargingRefunded: return .red
        case .refundingOtherPlan: return .teal
        }
    }
}

