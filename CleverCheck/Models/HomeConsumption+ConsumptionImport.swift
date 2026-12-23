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
    
    func refreshConsumptions() async throws {
        guard
            self.consumptions != nil,
            let refreshToken = CredentialsStore.read(account: UserSettings.shared.elOverblikRefreshTokenAccount),
            !refreshToken.isEmpty
        else {
            return
        }
        
        let accessToken = try await ElOverblik.shared.accessToken(refreshToken: refreshToken)
        guard let granularity = self.consumptions?.granularity else {
            return
        }
        try await self.updateConsumptions(
            accessToken: accessToken,
            granularity: granularity,
            mergePolicy: .replaceInRange
        )
    }

    /// Updates `consumptions` with imported interval values (kWh per interval).
    /// - Parameters:
    ///   - accessToken: Access token for ElOverblik API.
    ///   - mergePolicy: Merge behavior for existing values.
    func updateConsumptions(
        accessToken: String,
        granularity: PowerDataGranularity,
        mergePolicy: ConsumptionMergePolicy = .replaceInRange
    ) async throws {
        // Ensure we have a metering point ID to work with.
        guard
            let consumptions,
            !consumptions.meteringPointID.isEmpty else {
            throw ElOverblik.APIError.missingMeteringPointID
        }
        
        let rangeStart = validFrom
        
        // The API only accepts end dates up to the current date, so we limit the range accordingly.
        let rangeEnd = min(validUntil, Date())
        
        // Query the ElOverblik API for the time series data.
        let result = try await ElOverblik.shared.fetchPowerConsumptions(
            from: rangeStart,
            to: rangeEnd,
            meteringPoint: consumptions.meteringPointID,
            requestedGranularity: consumptions.granularity,
            accessToken: accessToken
        )
        
        // Normalize to non-negative values and deterministic key set.
        let normalizedImported = result.reduce(into: [Date: Double]()) { partial, entry in
            partial[entry.timeUTC] = max(entry.consumption.converted(to: .kilowattHours).value, 0.0)
        }

        var existing = consumptions

        // Keep granularity in sync with imported data for consistent downstream usage.
        // If you later support mixed-granularity merges, adjust this behavior.
        let targetGranularity = consumptions.granularity

        switch mergePolicy {
        case .replaceAll:
            existing = .init(
                meteringPointID: consumptions.meteringPointID,
                granularity: targetGranularity,
                consumptionsKWh: normalizedImported
            )

        case .replaceInRange:
            var merged = existing.consumptionsKWh.filter { timestamp, _ in
                timestamp < rangeStart || timestamp > rangeEnd
            }

            for (timestamp, value) in normalizedImported {
                merged[timestamp] = value
            }

            existing = .init(
                meteringPointID: consumptions.meteringPointID,
                granularity: targetGranularity,
                consumptionsKWh: merged
            )

        case .appendIfMissing:
            var merged = existing.consumptionsKWh
            for (timestamp, value) in normalizedImported where merged[timestamp] == nil {
                merged[timestamp] = value
            }

            existing = .init(
                meteringPointID: consumptions.meteringPointID,
                granularity: targetGranularity,
                consumptionsKWh: merged
            )
        }

        self.consumptions = existing
    }
}
