//
//  HomeConsumption+PriceImport.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 07/12/2026.
//

import Foundation

extension HomeConsumption {
    /// Calculates the cost per kWh for the home consumption over a given time range and resolution. This function uses the associated PowerPrices to calculate the cost per kWh for each time interval within the specified range.
    /// - Parameters:
    ///   - startTime: The start date of the time range for which to calculate the cost per kWh.
    ///   - endTime: The end date of the time range for which to calculate the cost per kWh.
    ///   - resolutionMinutes: The resolution in minutes for which to calculate the cost per kWh.
    /// - Returns: A dictionary mapping each date to a tuple containing the fixed and variable costs.
    func costPerKWh(startTime: Date, endTime: Date, resolutionMinutes: Int) async throws -> [Date: (fixed: [String: Cost], variable: [String: Cost])] {
        guard let prices else {
            return [:]
        }
        return try await prices.costPerKWh(
            for: self,
            startTime: startTime,
            endTime: endTime,
            resolutionMinutes: resolutionMinutes
        )
    }
    
    func refreshPrices() async throws {
        guard
            let location = self.associatedLocation,
            let serviceName = location.powerPriceServiceName,
            let serviceType = PowerPriceDataService.shared.findProviderType(named: serviceName)
        else {
            return
        }
        
        var prices = self.prices ?? HomeConsumption.PowerPrices(
            currency: UserSettings.shared.currencyIdentifier,
            includingVAT: serviceType.includingVAT,
            granularity: serviceType.granularity,
            fixedPrices: [:],
            variablePrices: [:]
        )
        
        try await prices.updatePrices(
            for: self,
            resolutionMinutes: serviceType.granularity.resolutionMinutes
        )
        self.prices = prices
    }
}
