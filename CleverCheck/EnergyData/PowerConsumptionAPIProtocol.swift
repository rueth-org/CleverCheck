//
//  PowerConsumptionAPIProtocol.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 27/11/2026.
//

import Foundation

protocol PowerConsumptionAPIProtocol {
    /// Returns metering points available to the authenticated user.
    func meteringPoints() async throws -> [PowerConsumptionMeteringPoint]

    /// Returns time-series consumption for one metering point in the requested period.
    func consumption(
        for meteringPointID: String,
        from start: Date,
        to end: Date,
        resolution: PowerConsumptionResolution
    ) async throws -> PowerConsumptionSeries
}
