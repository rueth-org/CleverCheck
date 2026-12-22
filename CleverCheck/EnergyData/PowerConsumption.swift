//
//  PowerConsumption.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 20/12/2026.
//

import Foundation

struct PowerConsumption: Codable, Hashable, Comparable {
    var serviceName: String
    var timeUTC: Date
    var timeZone: TimeZone
    var granularity: PowerDataGranularity
    var consumption: Measurement<UnitEnergy>
    
    var timeLocal: Date {
        let secondsFromUTC = TimeInterval(timeZone.secondsFromGMT(for: timeUTC))
        return Date(timeInterval: secondsFromUTC, since: timeUTC)
    }
    
    init(serviceName: String, timeUTC: Date, timeZone: TimeZone = .current, granularity: PowerDataGranularity, consumption: Measurement<UnitEnergy>) {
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
