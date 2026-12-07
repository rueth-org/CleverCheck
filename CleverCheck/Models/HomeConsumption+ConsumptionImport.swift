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
        
        let accessToken = try await ElOverblikAPIClient.shared.accessToken(refreshToken: refreshToken)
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
        granularity: PowerConsumptionGranularity,
        mergePolicy: ConsumptionMergePolicy = .replaceInRange
    ) async throws {
        // Ensure we have a metering point ID to work with.
        guard
            let consumptions,
            !consumptions.meteringPointID.isEmpty else {
            throw ElOverblikAPIClient.APIError.missingMeteringPointID
        }
        
        let rangeStart = validFrom
        
        // The API only accepts end dates up to the current date, so we limit the range accordingly.
        let rangeEnd = min(validUntil, Date())
        
        // Query the ElOverblik API for the time series data.
        let result = try await ElOverblikAPIClient.shared.timeSeries(
            accessToken: accessToken,
            meteringPoint: consumptions.meteringPointID,
            from: rangeStart,
            to: rangeEnd,
            granularity: granularity
        )
        
        // ElOverblik timestamps use ISO8601, e.g. 2026-12-04T15:58:29Z.
        let iso8601Formatter = ISO8601DateFormatter()
        iso8601Formatter.formatOptions = [.withInternetDateTime]
        
        // Iterate through timeSeries and periods and import
        var importedKWh: [Date: Double] = [:]
        for timeSerie in result.timeSeries {
            // Get unit.
            guard
                let apiValueUnitString = timeSerie.measurementUnitName,
                let apiValueUnit = UnitEnergy.fromKnownSymbol(apiValueUnitString) else {
                continue
            }

            for period in timeSerie.periods {
                // Get the start time and granularity of the period
                guard
                    let periodStart = period.timeInterval?.start,
                    let periodStartDate = iso8601Formatter.date(from: periodStart),
                    let granularity = PowerConsumptionGranularity(rawValue: period.resolution ?? "")
                else {
                    continue
                }

                // Iterate through the points in the period and import values. The first value (point.position = 1) corresponds to the consumption at periodStart, the second value (point.position = 2) corresponds to periodStart + 1 * granularity, and so on.
                for point in period.points {
                    guard
                        let position = point.position,
                        let positionDouble = Double(position),
                        let quantity = point.outQuantity,
                        let quantityDouble = Double(quantity)
                    else {
                        continue
                    }
                    let timestamp = periodStartDate.addingTimeInterval((positionDouble - 1) * granularity.seconds)
                    
                    // Convert to kWh using Measurement<UnitEnergy>
                    let measurement = Measurement<UnitEnergy>(value: quantityDouble, unit: apiValueUnit)
                    let kWhValue = measurement.converted(to: .kilowattHours).value
                    importedKWh[timestamp] = kWhValue
                }
            }
        }
        
        // Normalize to non-negative values and deterministic key set.
        let normalizedImported = importedKWh.reduce(into: [Date: Double]()) { partial, entry in
            partial[entry.key] = max(entry.value, 0.0)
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
