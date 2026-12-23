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
    ///   - mergePolicy: Merge behavior for existing values.
    func refreshConsumptions(mergePolicy: ConsumptionMergePolicy) async throws {
        // Ensure we have a metering point ID to work with.
        guard let consumptions else {
            throw PowerConsumptionDataService.ConsumptionDataError.missingServiceData
        }
        
        let now = Date()
        let rangeEnd = min(validUntil, now)
        let rangeStart: Date

        switch mergePolicy {
        case .replaceAll, .replaceInRange:
            rangeStart = validFrom
        case .appendIfMissing:
            let expectedDates = consumptionDates(
                from: validFrom,
                to: rangeEnd,
                granularity: consumptions.granularity
            )
            guard let firstMissingDate = expectedDates.first(where: { consumptions.consumptionsKWh[$0] == nil }) else {
                return
            }
            rangeStart = firstMissingDate
        }

        // The API requires distinct calendar dates and does not accept end dates in the future.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Copenhagen")!
        guard
            rangeStart < rangeEnd,
            !calendar.isDate(rangeStart, inSameDayAs: rangeEnd)
        else {
            return
        }

        // Query the API only for the selected range.
        let result = try await PowerConsumptionDataService.shared.consumptions(for: self, from: rangeStart, to: rangeEnd)
        
        // Normalize to non-negative values and deterministic key set.
        let normalizedImported = result.reduce(into: [Date: Double]()) { partial, entry in
            partial[entry.timeUTC] = max(entry.consumption.converted(to: .kilowattHours).value, 0.0)
        }

        var existing = consumptions

        switch mergePolicy {
        case .replaceAll:
            existing = .init(
                serviceName: consumptions.serviceName,
                meteringPointID: consumptions.meteringPointID,
                granularity: consumptions.granularity,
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
                serviceName: consumptions.serviceName,
                meteringPointID: consumptions.meteringPointID,
                granularity: consumptions.granularity,
                consumptionsKWh: merged
            )

        case .appendIfMissing:
            var merged = existing.consumptionsKWh
            for (timestamp, value) in normalizedImported where merged[timestamp] == nil {
                merged[timestamp] = value
            }

            existing = .init(
                serviceName: consumptions.serviceName,
                meteringPointID: consumptions.meteringPointID,
                granularity: consumptions.granularity,
                consumptionsKWh: merged
            )
        }

        self.consumptions = existing
    }

    private func consumptionDates(
        from startDate: Date,
        to endDate: Date,
        granularity: PowerDataGranularity
    ) -> [Date] {
        var dates: [Date] = []
        var date = startDate
        var calendar = Calendar.current
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current

        while date < endDate {
            dates.append(date)
            guard let nextDate = date.addingPeriod(granularity, calendar: calendar), nextDate > date else {
                break
            }
            date = nextDate
        }

        return dates
    }
}
