//
//  PowerPrice.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 26/04/2026.
//

import Foundation

enum PowerPriceGranularity: String, Codable {
    init?(rawValue: String) {
        switch rawValue {
        case "minute": self = .minute
        case "quarter": self = .quarter
        case "hour": self = .hour
        case "day": self = .day
        case "month": self = .month
        default: return nil
        }
    }
    
    init?(resolutionMinutes: Int) {
        switch resolutionMinutes {
        case 1: self = .minute
        case 15: self = .quarter
        case 60: self = .hour
        case 1440: self = .day
        case let x where x >= 40320: self = .month
        default: return nil
        }
    }
    
    var rawValue: String {
        switch self {
        case .minute: return "minute"
        case .quarter: return "quarter"
        case .hour: return "hour"
        case .day: return "day"
        case .month: return "month"
        }
    }
    
    var resolutionMinutes: Int {
        switch self {
        case .minute: return 1
        case .quarter: return 15
        case .hour: return 60
        case .day: return 1440
        case .month: return 43200
        }
    }
    
    var granularity: Calendar.Component {
        switch self {
        case .minute: .minute
        case .quarter: .minute
        case .hour: .hour
        case .day: .day
        case .month: .month
        }
    }
    
    func format(date: Date) -> String {
        let style: Date.VerbatimFormatStyle
        switch self {
        case .month: style = Date.VerbatimFormatStyle(format: "\(year: .padded(4))-\(month: .twoDigits)", timeZone: .current, calendar: Calendar(identifier: .gregorian))
        case .day: style = Date.VerbatimFormatStyle(format: "\(month: .twoDigits)-\(day: .twoDigits)", timeZone: .current, calendar: Calendar(identifier: .gregorian))
        case .hour: style = Date.VerbatimFormatStyle(format: "\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))", timeZone: .current, calendar: Calendar(identifier: .gregorian))
        case .quarter, .minute: style = Date.VerbatimFormatStyle(format: "\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)", timeZone: .current, calendar: Calendar(identifier: .gregorian))
        }
        return date.formatted(style)
    }
    
    case minute
    case quarter
    case hour
    case day
    case month
}

struct PowerPrice: Codable, Hashable {
    var serviceName: String
    var region: String
    var timeUTC: Date
    var timeZone: TimeZone
    var granularity: PowerPriceGranularity
    var pricePerKWh: Cost
    
    var timeLocal: Date {
        let secondsFromUTC = TimeInterval(timeZone.secondsFromGMT(for: timeUTC))
        return Date(timeInterval: secondsFromUTC, since: timeUTC)
    }
    
    init(serviceName: String, region: String, timeUTC: Date, timeZone: TimeZone = .current, granularity: PowerPriceGranularity, pricePerKWh: Cost) {
        self.serviceName = serviceName
        self.region = region
        self.timeUTC = timeUTC
        self.timeZone = timeZone
        self.granularity = granularity
        self.pricePerKWh = pricePerKWh
    }
}
