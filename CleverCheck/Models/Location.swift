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
    
    struct PowerConsumptionConfiguration: Codable {
        let meteringPointID: String
        let granularity: PowerDataGranularity
        let timeZoneIdentifier: String

        var timeZone: TimeZone {
            TimeZone(identifier: timeZoneIdentifier) ?? .current
        }

        init(meteringPointID: String, granularity: PowerDataGranularity, timeZone: TimeZone) {
            self.meteringPointID = meteringPointID
            self.granularity = granularity
            self.timeZoneIdentifier = timeZone.identifier
        }
    }

    var id: UUID = UUID()
    var name: String = ""
    var powerPriceServiceName: String?
    var powerPriceRegion: String?
    var powerConsumptionServiceName: String?
    var powerConsumptionConfiguration: PowerConsumptionConfiguration?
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
        guard let granularity = timeBox.selectedResolution.powerDataGranularity else { return [] }
        typealias PeriodDTO = HomeConsumption.PeriodDTO
        
        // Build a cache key using essential inputs that influence the result
        let startTs = timeBox.timePeriod?.start.timeIntervalSince1970 ?? 0
        let endTs = timeBox.timePeriod?.end.timeIntervalSince1970 ?? 0
        let key = "loc:" + id.uuidString + "|gra:\(granularity.rawValue)|start:\(startTs)|end:\(endTs)|gross:\(UserSettings.shared.displayGrossPrices)|energyUnit:\(UserSettings.shared.energyUnit.symbol)|source:\(UserSettings.shared.valueSource.rawValue)"
        
        // Try cached value
        if !UserSettings.shared.disableCache, let cached = Location.cachedData(forKey: key) {
            return cached
        }

        let homeConsumptions = homeConsumptions(in: timeBox)
        guard !homeConsumptions.isEmpty else {
            Location.storeCachedData([], forKey: key)
            return []
        }

        var dataPerPeriod: [PeriodDTO] = []
        
        // Get the refunded sessions related to this location in the given time period
        let refundedChargingPerPeriod = await refundedChargingPerPeriod(in: timeBox, modelContext: modelContext)

        for homeConsumption in homeConsumptions {
            let data = try await homeConsumption.data(in: timeBox, modelContext: modelContext)
            for (date, periodData) in data {
                if
                    periodData.consumptionType == .total,
                    let refundedConsumption = refundedChargingPerPeriod[date]?.consumption,
                    let split = periodData.split(
                        for: refundedConsumption,
                        splitType: .chargingRefunded,
                        remainingType: .home,
                        fixedCostInRemaining: true
                    )
                {
                    dataPerPeriod.append(split.remaining)
                    dataPerPeriod.append(split.split)
                    continue
                }

                let type: HomeConsumption.ConsumptionType = periodData.consumptionType == .total
                    ? .home
                    : periodData.consumptionType
                dataPerPeriod.append(periodData.changeTo(type: type))
            }
        }

        return dataPerPeriod
    }
    
    @MainActor
    private func refundedChargingPerPeriod(in timeBox: TimeBox, modelContext: ModelContext) async -> [Date: (consumption: Measurement<UnitEnergy>, cost: Cost)] {
        guard let granularity = timeBox.selectedResolution.powerDataGranularity else { return [:] }
        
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

