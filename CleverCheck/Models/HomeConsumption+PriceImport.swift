//
//  HomeConsumption+PriceImport.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 07/12/2026.
//

import Foundation

extension HomeConsumption {
    /// Calculates the cost per kWh for the home consumption over a given time range and resolution, using a public source if configured.
    /// - Parameters:
    ///   - startTime: The start date of the time range for which to calculate the cost per kWh.
    ///   - endTime: The end date of the time range for which to calculate the cost per kWh.
    ///   - resolutionMinutes: The resolution in minutes for which to calculate the cost per kWh.
    /// - Returns: A dictionary mapping each date to a tuple containing the fixed and variable costs.
    func costPerKWh(
        startTime: Date,
        endTime: Date,
        resolutionMinutes: Int,
        priceConfiguration: HomeConsumption.PowerPrices? = nil
    ) async throws -> [Date: [CostDTO]] {
        guard let prices = priceConfiguration ?? self.prices else {
            return [:]
        }
        
        guard let location = self.associatedLocation else {
            throw PowerPriceDataService.EnergyDataError.noLocation
        }

        let totalDuration = self.validUntil.timeIntervalSince(self.validFrom)
        guard totalDuration > 0 else {
            throw PowerPriceDataService.EnergyDataError.cannotDetermineDuration
        }

        guard let priceElements = self.priceElements else {
            return [:]
        }
        
        let includedPriceElements = priceElements.filter { !$0.excludeFromSimulation }
        let energyPrices = try await PowerPriceDataService.shared.dayAheadPrices(
            for: location,
            from: startTime,
            to: endTime
        )

        guard let granularity = PowerDataGranularity(resolutionMinutes: resolutionMinutes) else {
            throw PowerPriceDataService.EnergyDataError.invalidData("Unsupported price resolution: \(resolutionMinutes) minutes")
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = prices.timeZone
        var currentTime = startTime
        var result = [Date: [CostDTO]]()

        while currentTime < endTime {
            guard let nextTime = currentTime.addingPeriod(granularity, calendar: calendar), nextTime > currentTime else {
                break
            }
            let intervalSeconds = nextTime.timeIntervalSince(currentTime)

            func costDTO(for priceElement: PriceElement, multiplier: Double = 1) -> CostDTO {
                let cost = priceElement.getConvertedCost(
                    startTime: currentTime,
                    endTime: nextTime,
                    timeZone: prices.timeZone
                ).value
                let amount = cost.converted(to: prices.currency)?.amount ?? cost.amount
                return CostDTO(
                    label: priceElement.label,
                    valueRaw: amount * multiplier,
                    currency: prices.currency,
                    type: priceElement.type,
                    excludeFromSimulation: priceElement.excludeFromSimulation
                )
            }

            let proportion = intervalSeconds / totalDuration
            let onceEntries = includedPriceElements.compactMap { priceElement -> CostDTO? in
                guard case .once = priceElement.type else { return nil }
                return costDTO(for: priceElement, multiplier: proportion)
            }

            let dayStart = calendar.startOfDay(for: currentTime)
            guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { break }
            let dailyProportion = intervalSeconds / dayEnd.timeIntervalSince(dayStart)
            let dailyEntries = includedPriceElements.compactMap { priceElement -> CostDTO? in
                guard case .daily = priceElement.type else { return nil }
                return costDTO(for: priceElement, multiplier: dailyProportion)
            }
            var entries = onceEntries + dailyEntries

            guard let price = energyPrices.first(where: {
                var priceCalendar = Calendar(identifier: .gregorian)
                priceCalendar.timeZone = $0.timeZone
                guard let priceEnd = $0.timeUTC.addingPeriod($0.granularity, calendar: priceCalendar) else {
                    return false
                }
                return $0.timeUTC <= currentTime && currentTime < priceEnd
            }) else {
                currentTime = nextTime
                continue
            }

            entries.append(CostDTO(
                label: NSLocalizedString("Power Price", comment: ""),
                valueRaw: price.pricePerKWh.converted(to: prices.currency)?.amount ?? price.pricePerKWh.amount,
                currency: prices.currency,
                type: .byConsumption(energyUnitSymbol: "kWh"),
                excludeFromSimulation: false
            ))
            entries.append(contentsOf: includedPriceElements.compactMap { priceElement in
                guard case .byConsumption = priceElement.type else { return nil }
                return costDTO(for: priceElement)
            })

            result[currentTime] = entries
            currentTime = nextTime
        }

        return result
    }
    
    func refreshPrices(force: Bool = false) async throws {
        guard
            let location = self.associatedLocation,
            let serviceName = location.powerPriceServiceName,
            let serviceType = PowerPriceDataService.shared.findProviderType(named: serviceName)
        else {
            return
        }
        
        guard let timeZone = TimeZone(identifier: serviceType.timeZone) else {
            return
        }
        
        let expectedCurrency = UserSettings.shared.currencyIdentifier
        let existingPrices = self.prices
        let metadataChanged = existingPrices.map {
            $0.currency != expectedCurrency
                || $0.granularity.rawValue != serviceType.granularity.rawValue
                || $0.timeZoneIdentifier != timeZone.identifier
        } ?? true
        let shouldReplace = force || metadataChanged
        
        let rangesToFetch: [(start: Date, end: Date)]
        if shouldReplace {
            rangesToFetch = [(start: validFrom, end: validUntil)]
        } else {
            let existingTimestamps: Set<Date>
            if let storedPrices = existingPrices?.prices {
                existingTimestamps = Set(storedPrices.keys)
            } else {
                existingTimestamps = []
            }
            var missingRanges = [(start: Date, end: Date)]()
            var currentMissingStart: Date?
            var currentDate = validFrom
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            
            while currentDate < validUntil {
                let nextDate = currentDate.addingPeriod(serviceType.granularity, calendar: calendar) ?? validUntil
                if existingTimestamps.contains(currentDate) {
                    if let missingStart = currentMissingStart {
                        missingRanges.append((start: missingStart, end: currentDate))
                        currentMissingStart = nil
                    }
                } else if currentMissingStart == nil {
                    currentMissingStart = currentDate
                }
                
                guard nextDate > currentDate else { break }
                currentDate = nextDate
            }
            if let currentMissingStart {
                missingRanges.append((start: currentMissingStart, end: validUntil))
            }
            rangesToFetch = missingRanges
        }
        
        guard !rangesToFetch.isEmpty else { return }
        
        var updatedPrices = shouldReplace
            ? HomeConsumption.PowerPrices(
                currency: expectedCurrency,
                pricesIncludeVAT: serviceType.includingVAT,
                granularity: serviceType.granularity,
                timeZone: timeZone,
                prices: [:]
            )
            : (existingPrices ?? HomeConsumption.PowerPrices(
                currency: expectedCurrency,
                pricesIncludeVAT: serviceType.includingVAT,
                granularity: serviceType.granularity,
                timeZone: timeZone,
                prices: [:]
            ))
        var fetchedPriceBlocks = [Date: [CostDTO]]()
        for range in rangesToFetch {
            let priceBlocks = try await costPerKWh(
                startTime: range.start,
                endTime: range.end,
                resolutionMinutes: serviceType.granularity.resolutionMinutes,
                priceConfiguration: updatedPrices
            )
            fetchedPriceBlocks.merge(priceBlocks) { _, new in new }
        }
        
        if shouldReplace {
            try await updatedPrices.updatePrices(
                fetchedPriceBlocks,
                homeConsumptionValidFromUTC: validFrom,
                homeConsumptionValidToUTC: validUntil
            )
        } else {
            updatedPrices.appendPrices(fetchedPriceBlocks)
        }
        self.prices = updatedPrices
    }

}
