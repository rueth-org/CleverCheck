//
//  PowerConsumptionDataService.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 23/12/2026.
//

import Foundation

final class PowerConsumptionDataService {
    enum ConsumptionDataError: Error {
        case missingServiceData
        case invalidTimezone
        case invalidData(String)
        case serviceClassNotFound(String)
        case noRefreshTokenAccount
        case invalidDates
        case endDateMissing
        case emptyRefreshToken
        case missingAccessToken
        case invalidResponse
        case httpStatus(Int)
        case decodingFailed
        case missingMeteringPointID
    }

    /// Shared singleton instance
    static let shared = PowerConsumptionDataService()
    private init() {}
    
    // List of all available energy data providers (classes conforming to PowerPriceAPIProtocol)
    let availableProviders: [PowerConsumptionAPIProtocol] = [ElOverblik()]
    
    func consumptions(for homeConsumption: HomeConsumption, from start: Date, to end: Date) async throws -> [PowerConsumption] {
        guard let location = homeConsumption.associatedLocation else {
            throw ConsumptionDataError.missingServiceData
        }

        guard
            let serviceName = location.powerConsumptionServiceName,
            let configuration = location.powerConsumptionConfiguration
        else {
            throw ConsumptionDataError.missingServiceData
        }

        guard let providerType = findProviderType(named: serviceName) else {
            throw ConsumptionDataError.serviceClassNotFound(serviceName)
        }
        let providerInstance = providerType.init()
        
        // Check for correct dates
        try providerInstance.datesAreValid(start: start, end: end)
        
        guard
            let refreshToken = CredentialsStore.read(account: providerInstance.refreshTokenAccount),
            !refreshToken.isEmpty
        else {
            throw ConsumptionDataError.noRefreshTokenAccount
        }
        
        let accessToken = try await providerInstance.accessToken(refreshToken: refreshToken)
        
        // Query the ElOverblik API only for the selected range.
        let result = try await providerInstance.fetchPowerConsumptions(
            from: start,
            to: end,
            meteringPoint: configuration.meteringPointID,
            requestedGranularity: configuration.granularity,
            accessToken: accessToken
        )
        
        return result
    }
    
    func findProviderType(named name: String) -> PowerConsumptionAPIProtocol.Type? {
        if let provider = availableProviders.first(where: { $0.name == name || type(of: $0).classString() == name }) {
            return type(of: provider)
        }

        // Try module-prefixed name first, then bare name
        let candidates: [String]
        if let module = Bundle.main.infoDictionary?["CFBundleName"] as? String {
            candidates = ["\(module).\(name)", name]
        } else {
            candidates = [name]
        }

        for candidate in candidates {
            if let cls = NSClassFromString(candidate) as? PowerConsumptionAPIProtocol.Type {
                return cls
            }
        }

        return nil
    }
}
