//
//  PowerConsumption.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 20/12/2026.
//

import Foundation

enum PowerConsumptionGranularity: String, Codable {
    init?(rawValue: String) {
        switch rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "monthly", "month": self = .monthly
        case "daily", "day": self = .daily
        case "hourly", "hour": self = .hourly
        case "quarterHourly", "quarterly", "15min", "15m": self = .quarterHourly
        case "other": self = .other
        default: return nil
        }
    }
    
    // Keep raw values aligned with the API so persisted values stay stable.
    case monthly
    case daily
    case hourly
    case quarterHourly
    case other
    
    // Returns the number of seconds represented by the granularity.
    var seconds: TimeInterval {
        switch self {
        case .monthly: return 30 * 24 * 60 * 60 // Approximate month as 30 days
        case .daily: return 24 * 60 * 60 // 1 day
        case .hourly: return 60 * 60 // 1 hour
        case .quarterHourly: return 15 * 60 // 15 minutes
        case .other: return 0 // Unknown duration
        }
    }
}

struct PowerConsumption: Codable, Hashable, Comparable {
    var serviceName: String
    var timeUTC: Date
    var timeZone: TimeZone
    var granularity: PowerConsumptionGranularity
    var consumption: Measurement<UnitEnergy>
    
    var timeLocal: Date {
        let secondsFromUTC = TimeInterval(timeZone.secondsFromGMT(for: timeUTC))
        return Date(timeInterval: secondsFromUTC, since: timeUTC)
    }
    
    init(serviceName: String, timeUTC: Date, timeZone: TimeZone = .current, granularity: PowerConsumptionGranularity, consumption: Measurement<UnitEnergy>) {
        self.serviceName = serviceName
        self.timeUTC = timeUTC
        self.timeZone = timeZone
        self.granularity = granularity
        self.consumption = consumption
    }
    
    static func < (lhs: PowerConsumption, rhs: PowerConsumption) -> Bool {
        return lhs.timeUTC < rhs.timeUTC
    }
}
