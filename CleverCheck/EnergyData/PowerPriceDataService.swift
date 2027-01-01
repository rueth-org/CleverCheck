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

    private let mysqlDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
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

    /// Returns the power prices for the requested time range. Existing records are loaded from
    /// the API client's database first; only missing provider intervals are fetched and persisted.
    func dayAheadPrices(for location: Location, from start: Date, to end: Date) async throws -> [PowerPrice] {
        guard let serviceName = location.powerPriceServiceName, !serviceName.isEmpty else {
            throw EnergyDataError.missingServiceName
        }
        guard end >= start else {
            throw EnergyDataError.invalidData("Start date must be before end date")
        }
        guard let providerType = findProviderType(named: serviceName) else {
            throw EnergyDataError.serviceClassNotFound(serviceName)
        }
        guard let timeZone = TimeZone(identifier: providerType.timeZone) else {
            throw EnergyDataError.invalidData("Invalid timezone identifier: \(providerType.timeZone)")
        }

        let region = location.powerPriceRegion
        let existingPrices = try await fetchPrices(
            path: powerPriceTableName,
            provider: serviceName,
            region: region,
            from: start,
            to: end
        )
        let provider = providerType.init()
        let missingRanges = missingPriceRanges(
            in: existingPrices,
            from: start,
            to: end,
            region: region,
            providerRegions: provider.regions,
            granularity: providerType.granularity,
            timeZone: timeZone
        )

        var fetchedPrices: [PowerPrice] = []
        for range in missingRanges {
            fetchedPrices.append(contentsOf: try await provider.fetchPowerPrices(
                from: range.from,
                to: range.to,
                for: range.region.map { [$0] },
                includingVAT: UserSettings.shared.displayGrossPrices
            ))
        }

        if !fetchedPrices.isEmpty {
            try await writePrices(fetchedPrices, path: powerPriceTableName)
        }

        return filterPrices(existingPrices + fetchedPrices, from: start, to: end, region: region)
    }

    private struct MissingPriceRange {
        let from: Date
        let to: Date
        let region: String?
    }

    private func missingPriceRanges(
        in prices: [PowerPrice],
        from start: Date,
        to end: Date,
        region: String?,
        providerRegions: [String],
        granularity: PowerDataGranularity,
        timeZone: TimeZone
    ) -> [MissingPriceRange] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let regions = region.map { [$0] } ?? providerRegions
        var ranges: [MissingPriceRange] = []

        for requestedRegion in regions {
            var missingStart: Date?
            var slot = start
            while slot < end {
                let hasPrice = prices.contains { price in
                    price.region == requestedRegion &&
                    calendar.isDate(price.timeUTC, equalTo: slot, toGranularity: granularity.granularity)
                }

                if !hasPrice, missingStart == nil {
                    missingStart = slot
                }

                let nextSlot = calendar.date(byAdding: granularity.granularity, value: granularity == .quarterHour ? 15 : 1, to: slot) ?? end
                if hasPrice, let rangeStart = missingStart {
                    ranges.append(MissingPriceRange(from: rangeStart, to: slot, region: requestedRegion))
                    missingStart = nil
                }
                slot = min(nextSlot, end)
            }
            if let rangeStart = missingStart {
                ranges.append(MissingPriceRange(from: rangeStart, to: end, region: requestedRegion))
            }
        }

        return ranges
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

    private func fetchPrices(path: String, provider: String, region: String?, from: Date, to: Date) async throws -> [PowerPrice] {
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
        
        return powerPrices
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
        let seasonalPriceGroupID: Int?
        let seasonalPriceGroup: SeasonalPriceGroupDBEntry?
        let name: String
        let validFrom: String
        let validTo: String
        let includingVAT: Bool
        let currency: String
        let reference: String
        let dayPrices: [DayPriceDBEntry]
        
        enum CodingKeys: String, CodingKey {
            case id
            case seasonalPriceGroupID = "seasonalpricegroup_id"
            case seasonalPriceGroup = "seasonalpricegroup"
            case name
            case validFrom = "valid_from"
            case validTo = "valid_to"
            case includingVAT = "including_vat"
            case currency
            case reference
            case dayPrices = "dayprice"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(Int.self, forKey: .id)

            let decodedGroupID: Int?
            if let groupID = try? container.decodeIfPresent(Int.self, forKey: .seasonalPriceGroupID) {
                decodedGroupID = groupID
            } else if let group = try? container.decodeIfPresent(SeasonalPriceGroupDBEntry.self, forKey: .seasonalPriceGroupID) {
                decodedGroupID = group.id
            } else {
                decodedGroupID = nil
            }

            let joinedGroup = try container.decodeIfPresent(
                SeasonalPriceGroupDBEntry.self,
                forKey: .seasonalPriceGroup
            )
            seasonalPriceGroup = joinedGroup
            seasonalPriceGroupID = decodedGroupID ?? joinedGroup?.id
            name = try container.decode(String.self, forKey: .name)
            validFrom = try container.decode(String.self, forKey: .validFrom)
            validTo = try container.decode(String.self, forKey: .validTo)
            includingVAT = try container.decode(Bool.self, forKey: .includingVAT)
            currency = try container.decode(String.self, forKey: .currency)
            reference = try container.decode(String.self, forKey: .reference)
            dayPrices = try container.decodeIfPresent([DayPriceDBEntry].self, forKey: .dayPrices) ?? []
        }
    }
    
    fileprivate struct DayPriceDBEntry: Codable {
        let seasonalPriceId: Int
        let validFrom: Double
        let amount: Double
        
        enum CodingKeys: String, CodingKey {
            case seasonalPriceId = "seasonalprice_id"
            case validFrom = "valid_from"
            case amount
        }
    }
    
    func seasonalPriceGroups() async throws -> [PublicSeasonalPriceGroup] {
        let data = try await apiClient.request(path: seasonalPriceGroupTableName, method: "GET")
        
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let records = try decoder.decode(SeasonalPriceGroupDBRecords.self, from: data).records
        return records.map {
            PublicSeasonalPriceGroup(id: $0.id, name: $0.name, countryCode: $0.countrycode)
        }
    }
    
    func seasonalPrices(for group: PublicSeasonalPriceGroup, at date: Date? = nil) async throws -> [PublicSeasonalPrice] {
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
        
        return try seasonalPriceDBRecords.records
            .filter { record in
                record.seasonalPriceGroupID == nil || record.seasonalPriceGroupID == group.id
            }
            .map { try PublicSeasonalPrice(from: $0, fallbackGroup: group) }
    }

    //
    // Mark: - Helper functions
    //
    
    // Function to convert MySQL DATETIME string to Swift Date
    fileprivate func mysqlDatetimeToDate(_ datetimeString: String) -> Date? {
        mysqlDatetimeFormatter.date(from: datetimeString)
            ?? mysqlDateFormatter.date(from: datetimeString)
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
    fileprivate init(
        from seasonalPrice: PowerPriceDataService.SeasonalPriceDBEntry,
        fallbackGroup: PublicSeasonalPriceGroup
    ) throws {
        guard let validFrom = PowerPriceDataService.shared.mysqlDatetimeToDate(seasonalPrice.validFrom) else {
            throw PowerPriceDataService.EnergyDataError.cannotDetermineTime(seasonalPrice.validFrom)
        }
        
        guard let validTo = PowerPriceDataService.shared.mysqlDatetimeToDate(seasonalPrice.validTo) else {
            throw PowerPriceDataService.EnergyDataError.cannotDetermineTime(seasonalPrice.validTo)
        }
        
        self.name = seasonalPrice.name
        self.groupName = seasonalPrice.seasonalPriceGroup?.name ?? fallbackGroup.name
        self.groupCountryCode = seasonalPrice.seasonalPriceGroup?.countrycode ?? fallbackGroup.countryCode
        self.startDate = validFrom
        self.endDate = validTo
        self.includingVAT = seasonalPrice.includingVAT
        self.reference = seasonalPrice.reference
        self.prices = Dictionary(uniqueKeysWithValues: seasonalPrice.dayPrices.map { ($0.validFrom, Cost(amount: $0.amount, currency: seasonalPrice.currency)) })
    }
}
