//
//  EnergyDataService.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 28/04/2026.
//

import Foundation

/// Service responsible for retrieving energy data (day-ahead prices) from a remote JSON repository
/// or, if missing, delegating to the configured PowerPriceAPI implementation and caching the result.
final class PowerPriceDataService {
    enum EnergyDataError: Error {
        case missingServiceName
        case noRelatedHomeConsumption
        case noRelatedRefundingHomeConsumption
        case invalidRelatedHomeConsumptionType
        case multipleRelatedHomeConsumptions([String])
        case serviceClassNotFound(String)
        case invalidData(String)
        case invalidURL(String)
        case invalidResponse(String)
        case notFound(String)
        case cannotDetermineDuration
        case noLocation
        case cannotDetermineTime(String)
        
        // Provide localized error descriptions by conforming to LocalizedError and returning
        // NSLocalizedString keys. Add translations in your Localizable.strings / .xcstrings files.
        var errorDescription: String {
            switch self {
            case .missingServiceName:
                return NSLocalizedString("The location does not specify a power price service name.", comment: "")
            case .noRelatedHomeConsumption:
                return NSLocalizedString("No related home consumption found for the charging session.", comment: "")
            case .noRelatedRefundingHomeConsumption:
                return NSLocalizedString("No related refunding home consumption found for the charging session.", comment: "")
            case .invalidRelatedHomeConsumptionType:
                return NSLocalizedString("The related home consumption is not of the expected type total or home.", comment: "")
            case .multipleRelatedHomeConsumptions(let descriptions):
                let format = NSLocalizedString("Multiple related home consumptions found for the charging session: %@", comment: "")
                return String(format: format, descriptions.joined(separator: ", "))
            case .serviceClassNotFound(let name):
                let format = NSLocalizedString("No PowerPriceAPI class found with name '%@'.", comment: "")
                return String(format: format, name)
            case .invalidData(let description):
                let format = NSLocalizedString("Invalid data: '%@'.", comment: "")
                return String(format: format, description)
            case .invalidURL(let url):
                let format = NSLocalizedString("Invalid URL: '%@'.", comment: "")
                return String(format: format, url)
            case .invalidResponse(let response):
                let format = NSLocalizedString("Received an invalid response from the server: %@.", comment: "")
                return String(format: format, response)
            case .notFound(let item):
                let format = NSLocalizedString("%@ not found.", comment: "")
                return String(format: format, item)
            case .cannotDetermineDuration:
                return NSLocalizedString("Cannot determine duration from the provided data.", comment: "")
            case .noLocation:
                return NSLocalizedString("No location information available.", comment: "")
            case .cannotDetermineTime(let timeString):
                let format = NSLocalizedString("Cannot determine time from '%@'.", comment: "")
                return String(format: format, timeString)
            }
        }
    }
    
    /// Shared singleton instance
    static let shared = PowerPriceDataService()
    
    // The API client
    private var apiClient: PowerPriceAPIClient

    private let mysqlDatetimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss" // MySQL DATETIME format
        formatter.locale = Locale(identifier: "en_US_POSIX") // Ensures consistent parsing
        formatter.timeZone = TimeZone(secondsFromGMT: 0) // Adjust if needed
        return formatter
    }()
    
    // List of all available energy data providers (classes conforming to PowerPriceAPIProtocol)
    let availableProviders: [PowerPriceAPIProtocol] = [Energinet()]
    
    // Prevent external instantiation
    private init() {
        do {
            self.apiClient = try PowerPriceAPIClient(
                baseUrlString: "https://energydata.rueth.info/api.php/records",
                apiKey: Secrets.energyDataApiKey
            )
        } catch {
            fatalError("Failed to initialize EnergyDataService: \(error)")
        }
    }

    //
    // MARK: - PowerPrice
    //
    
    private let powerPriceTableName = "powerprice"
    
    private struct PowerPriceDBRecords: Codable {
        let records: [PowerPriceDBEntry]
    }
    
    fileprivate struct PowerPriceDBEntry: Codable {
        let serviceName: String
        let region: String
        let timeUTC: String
        let resolutionMinutes: Int
        let priceKwh: Double
        let currency: String
        
        enum CodingKeys: String, CodingKey {
            case serviceName = "servicename"
            case region
            case timeUTC = "time_utc"
            case resolutionMinutes = "resolution_minutes"
            case priceKwh = "price_kwh"
            case currency
        }
    }

    /// Returns the power prices for the given location and time range. Tries to read month JSON files
    /// from the configured webserver first. For any month file that is missing or does not contain
    /// data for the requested range, the corresponding PowerPrice provider's `fetchPowerPrices` is
    /// called for that month. Fetched data is written back (attempts HTTP PUT; falls back to local
    /// cache file) and the collected prices covering the requested range are returned.
    func dayAheadPrices(for location: Location, from start: Date, to end: Date) async throws -> [PowerPrice] {
        guard let serviceName = location.powerPriceServiceName, !serviceName.isEmpty else {
            throw EnergyDataError.missingServiceName
        }

        if end < start {
            throw EnergyDataError.invalidData("Start date must be before end date")
        }

        guard let providerType = findProviderType(named: serviceName) else {
            throw EnergyDataError.serviceClassNotFound(serviceName)
        }
        let region = location.powerPriceRegion
        var calendar = Calendar(identifier: .gregorian)
        guard let timeZone = TimeZone(identifier: providerType.timeZone) else {
            throw EnergyDataError.invalidData("Invalid timezone identifier: \(providerType.timeZone)")
        }
        calendar.timeZone = timeZone

        // Compute first day of start's month
        let startComps = calendar.dateComponents([.year, .month], from: start)
        guard let startOfFirstMonth = calendar.date(from: DateComponents(year: startComps.year, month: startComps.month, day: 1)) else {
            throw EnergyDataError.invalidData("Cannot determine start of first month")
        }

        var collected: [PowerPrice] = []
        
        var currentMonth = startOfFirstMonth
        while currentMonth <= end {
            let comps = calendar.dateComponents([.year, .month], from: currentMonth)
            guard let year = comps.year, let month = comps.month else { break }
            let monthString = String(format: "%04d-%02d", year, month)
            let filename = "\(serviceName)_\(monthString).json"
            
            // Try to load the prices from server
            var success = false
            do {
                if let prices = try await fetchPrices(path: powerPriceTableName, provider: serviceName, region: region, from: start, to: end) {
                    collected.append(contentsOf: prices)
                    success = true
                }
            } catch {
                debugPrint("Failed to load from \(powerPriceTableName): \(error)")
            }
            
            // If not successful, try to load from local cache before asking the provider
            if !success {
                if let cached = try? loadPricesFromLocalCache(filename, region: region, from: start, to: end) {
                    collected.append(contentsOf: cached)
                } else {
                    // Need to fetch from provider for this month
                    // Determine month range for provider call
                    guard let startOfMonth = calendar.date(from: DateComponents(year: year, month: month, day: 1)) else {
                        throw EnergyDataError.invalidData("Cannot determine start of month")
                    }
                    guard let startOfNextMonth = calendar.date(byAdding: .month, value: 1, to: startOfMonth) else {
                        throw EnergyDataError.invalidData("Cannot determine start of next month")
                    }
                    
                    let providerInstance: PowerPriceAPIProtocol = providerType.init()
                    let fetchedPrices = try await providerInstance.fetchPowerPrices(from: startOfMonth, to: startOfNextMonth, for: region != nil ? [region!] : nil, includingVAT: UserSettings.shared.displayGrossPrices)
                    collected.append(contentsOf: fetchedPrices)
                    
                    // Try to write back to remote; if it fails, write local cache
                    do {
                        try await writePrices(fetchedPrices, path: powerPriceTableName)
                    } catch {
                        debugPrint("Failed to write prices to remote, error: \(error)")
                        try writePricesToLocalCache(fetchedPrices, filename: filename)
                    }
                }
            }

            // advance to next month
            guard let next = calendar.date(byAdding: .month, value: 1, to: currentMonth) else { break }
            currentMonth = next
        }

        // Filter collected prices to the requested time window and region
        let filtered = filterPrices(collected, from: start, to: end, region: region)
        return filtered
    }

    private func findMatchingPrice(in prices: [PowerPrice], for time: Date, region: String?) -> PowerPrice? {
        // Compare the absolute UTC instant while interpreting calendar components in the
        // provider's timezone. A Date itself does not carry a timezone.
        for price in prices where (region == nil || price.region == region) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = price.timeZone
            if calendar.isDate(price.timeUTC, equalTo: time, toGranularity: price.granularity.granularity) {
                return price
            }
        }
        return nil
    }

    func findProviderType(named name: String) -> PowerPriceAPIProtocol.Type? {
        // Try module-prefixed name first, then bare name
        let candidates: [String]
        if let module = Bundle.main.infoDictionary?["CFBundleName"] as? String {
            candidates = ["\(module).\(name)", name]
        } else {
            candidates = [name]
        }

        for candidate in candidates {
            if let cls = NSClassFromString(candidate) as? PowerPriceAPIProtocol.Type {
                return cls
            }
        }

        return nil
    }

    private func filterPrices(_ prices: [PowerPrice], from start: Date, to end: Date, region: String?) -> [PowerPrice] {
        // First, restrict to the requested region (if any) then sort by timeLocal ascending
        let regionFiltered = prices.filter { price in
            if let r = region, price.region != r { return false }
            return true
        }

        let sorted = regionFiltered.sorted(by: { $0.timeUTC < $1.timeUTC })

        var result: [PowerPrice] = []

        // Include the last price element strictly before the start (if any)
        if let lastBefore = sorted.last(where: { $0.timeUTC < start }) {
            result.append(lastBefore)
        }

        // Then include all elements within [start, end)
        let inRange = sorted.filter { $0.timeUTC >= start && $0.timeUTC < end }
        result.append(contentsOf: inRange)

        return result
    }

    private func writePrices(_ prices: [PowerPrice], path: String) async throws {
        // Ignore if records are already in database
        let queryItem = URLQueryItem(name: "ignore", value: nil)
        
        // Convert PowerPrice array to PowerPriceDBEntry array
        let entries = prices.map({ PowerPriceDBEntry(from: $0) })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(entries)
        
        // Post data
        let _ = try await apiClient.request(path: path, method: "POST", queryItems: [queryItem], body: data)
    }

    private func fetchPrices(path: String, provider: String, region: String?, from: Date, to: Date) async throws -> [PowerPrice]? {
        let queryItems = filterRecords(provider: provider, region: region, from: from, to: to)
        let data = try await apiClient.request(path: path, method: "GET", queryItems: queryItems)
        
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let powerPriceDBRecords = try decoder.decode(PowerPriceDBRecords.self, from: data)
        
        guard let providerType = findProviderType(named: provider) else {
            throw EnergyDataError.serviceClassNotFound(provider)
        }
        guard let providerTimeZone = TimeZone(identifier: providerType.timeZone) else {
            throw EnergyDataError.invalidData("Invalid timezone identifier: \(providerType.timeZone)")
        }

        // Map database entries using the provider timezone, not the device timezone.
        let powerPrices = try powerPriceDBRecords.records.map {
            try PowerPrice(from: $0, timeZone: providerTimeZone)
        }
        
        if checkTimePeriodCoverage(powerPrices, for: region, from: from, to: to) {
            return powerPrices
        } else {
            return nil
        }
    }

    private func writePricesToLocalCache(_ prices: [PowerPrice], filename: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(prices)

        let fm = FileManager.default
        let cacheDir = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let dir = cacheDir.appending(path: "EnergyData", directoryHint: .isDirectory)
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let fileURL = dir.appendingPathComponent(filename)
        debugPrint("Writing energy data to local cache at \(fileURL.path)")
        try data.write(to: fileURL, options: .atomic)
    }

    private func loadPricesFromLocalCache(_ filename: String, region: String?, from: Date, to: Date) throws -> [PowerPrice]? {
        let fm = FileManager.default
        let cacheDir = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let dir = cacheDir.appendingPathComponent("EnergyData", isDirectory: true)
        let fileURL = dir.appendingPathComponent(filename)

        if !fm.fileExists(atPath: fileURL.path) {
            return nil
        }

        debugPrint("Loading energy data from local cache at \(fileURL.path)")
        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let powerPrices = try decoder.decode([PowerPrice].self, from: data)
        
        if checkTimePeriodCoverage(powerPrices, for: region, from: from, to: to) {
            return powerPrices
        } else {
            return nil
        }
    }
    
    /// Checks if the power price array contains covers the from-to range, otherwise the data might be outdated.
    /// - Parameters:
    ///   - powerPrices: The array of power prices to be checked.
    ///   - region: The region, nil if unknown or irrelevant.
    ///   - from: The start of the time period.
    ///   - to: The end of the time period.
    /// - Returns: True if power prices array is up-to-date, false otherwise.
    private func checkTimePeriodCoverage(_ powerPrices: [PowerPrice], for region: String?, from: Date, to: Date) -> Bool {
        let sortedPowerPrices = region != nil ? powerPrices.filter { $0.region == region! }.sorted(by: { $0.timeUTC < $1.timeUTC }) : powerPrices.sorted(by: { $0.timeUTC < $1.timeUTC })
        
        if let firstPrice = sortedPowerPrices.first, let lastPrice = sortedPowerPrices.last {
            let firstPriceTime = firstPrice.timeUTC
            
            // Advance the final interval using the provider calendar so monthly and DST-sensitive
            // intervals use calendar semantics instead of a fixed minute count.
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = lastPrice.timeZone
            guard let lastPriceTime = lastPrice.timeUTC.addingPeriod(lastPrice.granularity, calendar: calendar) else {
                return false
            }
            
            // The time of the last price needs to be later or equal than the current time
            if firstPriceTime <= from && to <= lastPriceTime {
                return true
            } else {
                return false
            }
        } else {
            return false
        }
    }
    
    /// Appends filters to the base URL according to https://github.com/mevdschee/php-crud-api
    /// - Parameters:
    ///   - baseUrl: The base URL to apply filters on
    ///   - provider: The provider
    ///   - region: The region
    ///   - from: Start date and time
    ///   - to: End date and time
    ///   - timeZone: The time zone the dates are in
    /// - Returns: A URL string with appended filters
    private func filterRecords(provider: String, region: String? = nil, from: Date? = nil, to: Date? = nil) -> [URLQueryItem] {
        var queryItems = [URLQueryItem]()
        
        // Filter servicename by provider
        queryItems.append(URLQueryItem(name: "filter", value: "servicename,eq,\(provider)"))
        
        // Filter by region
        if let region = region {
            queryItems.append(URLQueryItem(name: "filter", value: "region,eq,\(region)"))
        }
        
        // Filter entries later or equal than from
        if let from = from {
            queryItems.append(URLQueryItem(name: "filter", value: "time_utc,ge,\(PowerPriceDataService.shared.dateToMysqlDatetime(from))"))
        }
        
        // Filter entries strictly before the exclusive end
        if let to = to {
            queryItems.append(URLQueryItem(name: "filter", value: "time_utc,lt,\(PowerPriceDataService.shared.dateToMysqlDatetime(to))"))
        }
        
        return queryItems
    }
    
    //
    // MARK: - Seasonal Price
    //
    
    private let seasonalPriceGroupTableName = "seasonalpricegroup"
    private let seasonalPriceTableName = "seasonalprice"
    private let dayPriceTableName = "dayprice"
    
    private struct SeasonalPriceGroupDBRecords: Codable {
        let records: [SeasonalPriceGroupDBEntry]
    }
    
    fileprivate struct SeasonalPriceGroupDBEntry: Codable {
        let id: Int
        let name: String
        let countrycode: String
    }
    
    private struct SeasonalPriceDBRecords: Codable {
        let records: [SeasonalPriceDBEntry]
    }
    
    fileprivate struct SeasonalPriceDBEntry: Codable {
        let id: Int
        let seasonalPriceGroup: SeasonalPriceGroupDBEntry
        let name: String
        let validFrom: String
        let validTo: String
        let includingVAT: Int
        let dayPrices: [DayPriceDBEntry]
        
        enum CodingKeys: String, CodingKey {
            case id
            case seasonalPriceGroup = "seasonalpricegroup"
            case name
            case validFrom = "valid_from"
            case validTo = "valid_to"
            case includingVAT = "including_vat"
            case dayPrices = "dayprice"
        }
    }
    
    fileprivate struct DayPriceDBEntry: Codable {
        let seasonalPriceId: Int
        let validFrom: Double
        let amount: Double
        let currency: String
        
        enum CodingKeys: String, CodingKey {
            case seasonalPriceId = "seasonalprice_id"
            case validFrom = "valid_from"
            case amount
            case currency
        }
    }
    
    func seasonalPriceGroups() async throws -> [String: Int] {
        let data = try await apiClient.request(path: seasonalPriceGroupTableName, method: "GET")
        
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let seasonalPriceGroupDBRecords = try decoder.decode(SeasonalPriceGroupDBRecords.self, from: data)
        
        var result: [String: Int] = [:]
        for entry in seasonalPriceGroupDBRecords.records {
            result[entry.name] = entry.id
        }
        
        return result
    }
    
    func seasonalPrices(for group: SeasonalPriceGroup, at date: Date? = nil) async throws -> [PublicSeasonalPrice] {
        // Filter by date if provided
        var queryItems: [URLQueryItem] = []
        if let date = date {
            let dateString = dateToMysqlDatetime(date)
            queryItems.append(URLQueryItem(name: "filter", value: "valid_from,le,\(dateString)"))
            queryItems.append(URLQueryItem(name: "filter", value: "valid_to,ge,\(dateString)"))
        }
        
        // Join with dayprices
        queryItems.append(URLQueryItem(name: "join", value: "dayprice"))
        
        // Join with seasonalpricegroup
        queryItems.append(URLQueryItem(name: "join", value: "seasonalpricegroup"))
        
        // Get data and decode
        let data = try await apiClient.request(path: seasonalPriceTableName, method: "GET", queryItems: queryItems)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let seasonalPriceDBRecords = try decoder.decode(SeasonalPriceDBRecords.self, from: data)
        
        // Create the SeasonalPrice array
        return try seasonalPriceDBRecords.records.map { try PublicSeasonalPrice(from: $0) }
    }

    //
    // Mark: - Helper functions
    //
    
    // Function to convert MySQL DATETIME string to Swift Date
    fileprivate func mysqlDatetimeToDate(_ datetimeString: String) -> Date? {
        mysqlDatetimeFormatter.date(from: datetimeString)
    }
    
    // Function to convert Swift Date to MySQL DATETIME string
    fileprivate func dateToMysqlDatetime(_ dateUTC: Date) -> String {
        mysqlDatetimeFormatter.string(from: dateUTC)
    }
}

extension PowerPriceDataService.PowerPriceDBEntry {
    init(from price: PowerPrice) {
        self.serviceName = price.serviceName
        self.region = price.region
        self.timeUTC = PowerPriceDataService.shared.dateToMysqlDatetime(price.timeUTC)
        self.resolutionMinutes = price.granularity.resolutionMinutes
        self.priceKwh = price.pricePerKWh.amount
        self.currency = price.pricePerKWh.currency
    }
}

extension PowerPrice {
    fileprivate init(from dbEntry: PowerPriceDataService.PowerPriceDBEntry, timeZone: TimeZone) throws {
        guard let date = PowerPriceDataService.shared.mysqlDatetimeToDate(dbEntry.timeUTC) else {
            throw PowerPriceDataService.EnergyDataError.cannotDetermineTime(dbEntry.timeUTC)
        }
        
        self.serviceName = dbEntry.serviceName
        self.region = dbEntry.region
        self.timeUTC = date
        self.granularity = PowerDataGranularity(resolutionMinutes: dbEntry.resolutionMinutes) ?? .hour
        self.pricePerKWh = Cost(amount: dbEntry.priceKwh, currency: dbEntry.currency)
        self.timeZone = timeZone
    }
}

extension PublicSeasonalPrice {
    fileprivate init(from seasonalPrice: PowerPriceDataService.SeasonalPriceDBEntry) throws {
        guard let validFrom = PowerPriceDataService.shared.mysqlDatetimeToDate(seasonalPrice.validFrom) else {
            throw PowerPriceDataService.EnergyDataError.cannotDetermineTime(seasonalPrice.validFrom)
        }
        
        guard let validTo = PowerPriceDataService.shared.mysqlDatetimeToDate(seasonalPrice.validTo) else {
            throw PowerPriceDataService.EnergyDataError.cannotDetermineTime(seasonalPrice.validTo)
        }
        
        self.name = seasonalPrice.name
        self.groupName = seasonalPrice.seasonalPriceGroup.name
        self.groupCountryCode = seasonalPrice.seasonalPriceGroup.countrycode
        self.startDate = validFrom
        self.endDate = validTo
        self.includingVAT = seasonalPrice.includingVAT != 0
        self.prices = Dictionary(uniqueKeysWithValues: seasonalPrice.dayPrices.map { ($0.validFrom, Cost(amount: $0.amount, currency: $0.currency)) })
    }
}
