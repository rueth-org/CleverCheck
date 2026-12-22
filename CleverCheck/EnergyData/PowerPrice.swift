//
//  PowerPrice.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 26/04/2026.
//

import Foundation

enum PowerDataGranularity: String, Codable {
    init?(rawValue: String) {
        switch rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "quarterhourly", "quarter", "quarterly", "15min", "15m": self = .quarterHour
        case "hourly", "hour", "1h": self = .hour
        case "daily", "day", "1d": self = .day
        case "monthly", "month", "1m": self = .month
        default: return nil
        }
    }
    
    init?(resolutionMinutes: Int) {
        switch resolutionMinutes {
        case 15: self = .quarterHour
        case 60: self = .hour
        case 1440: self = .day
        case let x where x >= 40320: self = .month
        default: return nil
        }
    }
    
    var rawValue: String {
        switch self {
        case .quarterHour: return "quarter"
        case .hour: return "hour"
        case .day: return "day"
        case .month: return "month"
        }
    }
    
    var resolutionMinutes: Int {
        switch self {
        case .quarterHour: return 15
        case .hour: return 60
        case .day: return 1440
        case .month: return 43200
        }
    }
    
    var granularity: Calendar.Component {
        switch self {
        case .quarterHour: .minute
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
        case .quarterHour: style = Date.VerbatimFormatStyle(format: "\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)", timeZone: .current, calendar: Calendar(identifier: .gregorian))
        }
        return date.formatted(style)
    }
    
    case quarterHour
    case hour
    case day
    case month
}

struct PowerPrice: Codable, Hashable {
    var serviceName: String
    var region: String
    var timeUTC: Date
    var timeZone: TimeZone
    var granularity: PowerDataGranularity
    var pricePerKWh: Cost
    
    var timeLocal: Date {
        let secondsFromUTC = TimeInterval(timeZone.secondsFromGMT(for: timeUTC))
        return Date(timeInterval: secondsFromUTC, since: timeUTC)
    }
    
    init(serviceName: String, region: String, timeUTC: Date, timeZone: TimeZone = .current, granularity: PowerDataGranularity, pricePerKWh: Cost) {
        self.serviceName = serviceName
        self.region = region
        self.timeUTC = timeUTC
        self.timeZone = timeZone
        self.granularity = granularity
        self.pricePerKWh = pricePerKWh
    }
}

extension Date {
    func addingPeriod(_ granularity: PowerDataGranularity, calendar: Calendar) -> Date? {
        switch granularity {
        case .month:
            return calendar.date(byAdding: .month, value: 1, to: self)
        case .day:
            return calendar.date(byAdding: .day, value: 1, to: self)
        case .hour:
            return calendar.date(byAdding: .hour, value: 1, to: self)
        case .quarterHour:
            return calendar.date(byAdding: .minute, value: 15, to: self)
        }
    }
}
