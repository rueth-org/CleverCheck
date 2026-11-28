//
//  HomeConsumption+ConsumptionImport.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 27/11/2026.
//

import Foundation

extension HomeConsumption {
    enum ConsumptionMergePolicy {
        /// Replace all existing stored intervals.
        case replaceAll
        /// Replace only intervals inside [from, to], keep others untouched.
        case replaceInRange
        /// Insert only missing timestamps, keep existing values.
        case appendIfMissing
    }

    /// Updates `consumptions` with imported interval values (kWh per interval).
    /// - Parameters:
    ///   - importedKWh: Dictionary keyed by interval start (`Date`) with kWh values.
    ///   - granularity: Granularity of imported values.
    ///   - from: Lower bound used by `.replaceInRange` (defaults to `validFrom`).
    ///   - to: Upper bound used by `.replaceInRange` (defaults to `validUntil`).
    ///   - mergePolicy: Merge behavior for existing values.
    func updateConsumptions(
        for meteringPointID: String,
        importedKWh: [Date: Double],
        granularity: PowerPriceGranularity,
        from: Date? = nil,
        to: Date? = nil,
        mergePolicy: ConsumptionMergePolicy = .replaceInRange
    ) {
        let rangeStart = from ?? validFrom
        let rangeEnd = to ?? validUntil

        // Normalize to non-negative values and deterministic key set.
        let normalizedImported = importedKWh.reduce(into: [Date: Double]()) { partial, entry in
            partial[entry.key] = max(entry.value, 0.0)
        }

        // If no existing structure, initialize directly.
        if consumptions == nil {
            consumptions = .init(meteringPointID: meteringPointID, granularity: granularity, consumptionsKWh: normalizedImported)
            return
        }

        guard var existing = consumptions else { return }

        // Keep granularity in sync with imported data for consistent downstream usage.
        // If you later support mixed-granularity merges, adjust this behavior.
        let targetGranularity = granularity

        switch mergePolicy {
        case .replaceAll:
            existing = .init(meteringPointID: meteringPointID, granularity: targetGranularity, consumptionsKWh: normalizedImported)

        case .replaceInRange:
            var merged = existing.consumptionsKWh.filter { timestamp, _ in
                timestamp < rangeStart || timestamp > rangeEnd
            }

            for (timestamp, value) in normalizedImported {
                merged[timestamp] = value
            }

            existing = .init(meteringPointID: meteringPointID, granularity: targetGranularity, consumptionsKWh: merged)

        case .appendIfMissing:
            var merged = existing.consumptionsKWh
            for (timestamp, value) in normalizedImported where merged[timestamp] == nil {
                merged[timestamp] = value
            }

            existing = .init(meteringPointID: meteringPointID, granularity: targetGranularity, consumptionsKWh: merged)
        }

        consumptions = existing
    }
}
