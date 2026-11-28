//
//  PowerConsumptionDTOs.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 27/11/2026.
//

import Foundation

enum PowerConsumptionResolution: String, Codable {
    case pt1m = "PT1M"
    case pt15m = "PT15M"
    case pt1h = "PT1H"
    
    var powerPriceGranularity: PowerPriceGranularity {
        switch self {
        case .pt1m:
            return .minute
        case .pt15m:
            return .quarter
        case .pt1h:
            return .hour
        }
    }
}

struct PowerConsumptionMeteringPoint: Codable, Hashable {
    let id: String
    let type: String?
    let address: String?
    let gridArea: String?
}

struct PowerConsumptionSeries: Codable {
    let meteringPointID: String
    let resolution: PowerConsumptionResolution
    let unit: String
    let intervals: [PowerConsumptionInterval]
}

struct PowerConsumptionInterval: Codable, Hashable {
    /// Interval start in UTC.
    let startUTC: Date
    /// Interval end in UTC.
    let endUTC: Date
    /// Consumption value in kWh (normalized by mapper/client if upstream unit differs).
    let valueKWh: Double
}
