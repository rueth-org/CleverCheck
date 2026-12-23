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
    func costPerKWh(startTime: Date, endTime: Date, resolutionMinutes: Int) async throws -> [Date: [CostDTO]] {
        guard let prices else {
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
        
        let includedPriceElements = priceElements.filter { $0.excludeFromSimulation == false }
        let priceElementsOnce = includedPriceElements.filter {
            if case .once = $0.type { return true } else { return false }
        }
        let priceElementsDaily = includedPriceElements.filter {
            if case .daily = $0.type { return true } else { return false }
        }
        let priceElementsSpecific = includedPriceElements.filter {
            if case .byConsumption(_) = $0.type { return true } else { return false }
        }

        let energyDataService = PowerPriceDataService.shared
        let energyPrices = try await energyDataService.dayAheadPrices(for: location, from: startTime, to: endTime)

        let intervalSeconds = 60 * Double(resolutionMinutes)
        var currentTime = startTime
        var result = [Date: [CostDTO]]()

        while currentTime < endTime {
            var entries = [CostDTO]()

            let proportion = intervalSeconds / totalDuration
            for priceElement in priceElementsOnce {
                entries.append(CostDTO(
                    label: priceElement.label,
                    valueRaw: priceElement.getConvertedCost().value.amount * proportion,
                    currency: prices.currency,
                    type: priceElement.type,
                    excludeFromSimulation: priceElement.excludeFromSimulation
                ))
            }

            let dailyProportion = intervalSeconds / 86_400
            for priceElement in priceElementsDaily {
                entries.append(CostDTO(
                    label: priceElement.label,
                    valueRaw: priceElement.getConvertedCost().value.amount * dailyProportion,
                    currency: prices.currency,
                    type: priceElement.type,
                    excludeFromSimulation: priceElement.excludeFromSimulation
                ))
            }

            if let price = energyPrices.first(where: {
                $0.timeUTC <= currentTime &&
                currentTime < $0.timeUTC.addingTimeInterval(Double($0.granularity.resolutionMinutes) * 60)
            }) {
                entries.append(CostDTO(
                    label: NSLocalizedString("Power Price", comment: ""),
                    valueRaw: price.pricePerKWh.converted(to: prices.currency)?.amount ?? price.pricePerKWh.amount,
                    currency: prices.currency,
                    type: .byConsumption(energyUnitSymbol: "kWh"),
                    excludeFromSimulation: false
                ))
            } else {
                // If there is no energy price for this time, we skip it
                currentTime = currentTime.addingTimeInterval(intervalSeconds)
                continue
            }

            let tempEndTime = currentTime.addingTimeInterval(intervalSeconds)
            for priceElement in priceElementsSpecific {
                let seasonalCost = priceElement.getConvertedCost(
                    startTime: currentTime,
                    endTime: tempEndTime,
                    timeZone: prices.timeZone
                ).value
                entries.append(CostDTO(
                    label: priceElement.label,
                    valueRaw: seasonalCost.converted(to: prices.currency)?.amount ?? seasonalCost.amount,
                    currency: prices.currency,
                    type: priceElement.type,
                    excludeFromSimulation: priceElement.excludeFromSimulation
                ))
            }

            result[currentTime] = entries
            currentTime = currentTime.addingTimeInterval(intervalSeconds)
        }

        return result
    }
    
    func refreshPrices() async throws {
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
        
        var prices = self.prices ?? HomeConsumption.PowerPrices(
            currency: UserSettings.shared.currencyIdentifier,
            pricesIncludeVAT: serviceType.includingVAT,
            granularity: serviceType.granularity,
            timeZone: timeZone,
            prices: [:]
        )
        
        let updatedPriceBlocks = try await costPerKWh(
            startTime: validFrom,
            endTime: validUntil,
            resolutionMinutes: serviceType.granularity.resolutionMinutes
        )
        try await prices.updatePrices(
            updatedPriceBlocks,
            resolutionMinutes: serviceType.granularity.resolutionMinutes,
            homeConsumptionValidFromUTC: validFrom,
            homeConsumptionValidToUTC: validUntil
        )
        self.prices = prices
    }
}
