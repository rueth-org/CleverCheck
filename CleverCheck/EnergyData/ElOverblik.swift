//
//  ElOverblikAPIClient.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 29/11/2026.
//

import Foundation

extension PowerDataGranularity {
    init?(elOverblikSymbol: String) {
        switch elOverblikSymbol.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "p1m":
            self = .month
        case "pt15m":
            self = .quarterHour
        case "pt1h":
            self = .hour
        default:
            return nil
        }
    }
    
    var elOverblikSymbol: String {
        switch self {
        case .quarterHour: return "PT15M"
        case .hour: return "PT1H"
        case .day: return "ANDET" // Not defined in API, so we return "ANDET"
        case .month: return "P1M"
        }
    }
    
    var elOverblikAggregation: String {
        switch self {
        case .quarterHour: return "Quarter"
        case .hour: return "Hour"
        case .day: return "Actual" // Not defined in API, so we use the actually available aggregation
        case .month: return "Month"
        }
    }
}

final class ElOverblik: PowerConsumptionAPIProtocol {
    static let currentDataModelVersion: String = "1"
    var name: String { "ElOverblik" }
    var timeZone: String { "Europe/Copenhagen" }
    var websiteURL: URL? { URL(string: "https://www.eloverblik.dk/")! }
    var apiDocumentationURL: URL? { URL(string: "https://api.eloverblik.dk/customerapi/index.html")! }
    var supportsHistoricalConsumptions: Bool { true }
    
    // The API only supports the current year plus the 5 years before
    var earliestAvailableDate: Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZone)!
        let startOfCurrentYear = calendar.date(from: calendar.dateComponents([.year], from: Date()))
        return startOfCurrentYear.flatMap { calendar.date(byAdding: .year, value: -5, to: $0) }
    }
    var latestAvailableDate: Date? { nil }
    var requestURL: URL { URL(string: "https://api.eloverblik.dk/customerapi/api")! }
    var refreshTokenAccount: String { "ElOverblikRefreshToken" }
    
    static let shared = ElOverblik()
    init() {}
    
    private struct TokenResponse: Decodable {
        let result: String
    }

    // MARK: - TimeSeries DTOs

    struct TimeSeriesResponseDTO: Decodable {
        let result: [TimeSeriesResultDTO]
    }

    struct TimeSeriesResultDTO: Decodable {
        let success: Bool
        let errorCode: Int
        let errorText: String?
        let id: String?
        let stackTrace: String?
        let marketDocument: MarketDocumentDTO?

        private enum CodingKeys: String, CodingKey {
            case success
            case errorCode
            case errorText
            case id
            case stackTrace
            case marketDocument = "MyEnergyData_MarketDocument"
        }
    }

    struct MarketDocumentDTO: Decodable {
        let mRID: String?
        let createdDateTime: String?
        let senderMarketParticipantName: String?
        let senderMarketParticipantMRID: ParticipantMRIDDTO?
        let periodTimeInterval: TimeIntervalDTO?
        let timeSeries: [TimeSeriesEntryDTO]

        private enum CodingKeys: String, CodingKey {
            case mRID
            case createdDateTime
            case senderMarketParticipantName = "sender_MarketParticipant.name"
            case senderMarketParticipantMRID = "sender_MarketParticipant.mRID"
            case periodTimeInterval = "period.timeInterval"
            case timeSeries = "TimeSeries"
        }
    }

    struct ParticipantMRIDDTO: Decodable {
        let codingScheme: String?
        let name: String?
    }

    struct TimeIntervalDTO: Decodable {
        let start: String?
        let end: String?
    }

    struct TimeSeriesEntryDTO: Decodable {
        let mRID: String?
        let businessType: String?
        let curveType: String?
        let measurementUnitName: String?
        let marketEvaluationPoint: MarketEvaluationPointDTO?
        let periods: [PeriodDTO]

        private enum CodingKeys: String, CodingKey {
            case mRID
            case businessType
            case curveType
            case measurementUnitName = "measurement_Unit.name"
            case marketEvaluationPoint = "MarketEvaluationPoint"
            case periods = "Period"
        }
    }

    struct MarketEvaluationPointDTO: Decodable {
        let mRID: ParticipantMRIDDTO?
    }

    struct PeriodDTO: Decodable {
        let resolution: String?
        let timeInterval: TimeIntervalDTO?
        let points: [PointDTO]

        private enum CodingKeys: String, CodingKey {
            case resolution
            case timeInterval
            case points = "Point"
        }
    }

    struct PointDTO: Decodable {
        let position: String?
        let outQuantity: String?
        let outQuantityQuality: String?

        private enum CodingKeys: String, CodingKey {
            case position
            case outQuantity = "out_Quantity.quantity"
            case outQuantityQuality = "out_Quantity.quality"
        }
    }

    // MARK: - MeteringPoints DTOs
    
    struct MeteringPointsResponseDTO: Decodable {
        let result: [MeteringPointDTO]
    }

    struct MeteringPointDTO: Decodable {
        let meteringPointId: String
        let typeOfMP: String?
        let balanceSupplierName: String?
        let postcode: String?
        let cityName: String?
        let hasRelation: Bool?
        let consumerCVR: String?
        let dataAccessCVR: String?
        let childMeteringPoints: [ChildMeteringPointDTO]?
        let streetCode: String?
        let streetName: String?
        let buildingNumber: String?
        let floorId: String?
        let roomId: String?
        let citySubDivisionName: String?
        let municipalityCode: String?
        let locationDescription: String?
        let settlementMethod: String?
        let meterReadingOccurrence: String?
        let firstConsumerPartyName: String?
        let secondConsumerPartyName: String?
        let meterNumber: String?
        let consumerStartDate: String?
        let isMovedOut: Bool?
        
        var readableDescription: String {
            var description = ""
            if let streetName = streetName {
                description += streetName
            }
            if let buildingNumber = buildingNumber {
                description += " \(buildingNumber)"
            }
            if let floorId = floorId {
                description += " \(NSLocalizedString("Floor", comment: "")) \(floorId)"
            }
            if let roomId = roomId {
                description += " \(NSLocalizedString("Room", comment: "")) \(roomId)"
            }
            if let postcode = postcode {
                description += " \(postcode)"
            }
            if let cityName = cityName {
                description += " \(cityName)"
            }
            return description.isEmpty ? NSLocalizedString("Unknown location", comment: "") : description
        }
    }

    struct ChildMeteringPointDTO: Decodable {
        let parentMeteringPointId: String?
        let meteringPointId: String
        let typeOfMP: String?
        let meterReadingOccurrence: String?
        let meterNumber: String?
    }

    private struct MeteringPointsBody: Encodable {
        struct Points: Encodable {
            let meteringPoint: [String]
        }

        let meteringPoints: Points
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)

        guard let http = response as? HTTPURLResponse else {
            throw PowerConsumptionDataService.ConsumptionDataError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw PowerConsumptionDataService.ConsumptionDataError.httpStatus(http.statusCode)
        }
        return data
    }

    func accessToken(refreshToken: String) async throws -> String {
        let token = refreshToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw PowerConsumptionDataService.ConsumptionDataError.emptyRefreshToken }

        var request = URLRequest(url: URL(string: "\(requestURL)/Token")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data = try await send(request)
        return try JSONDecoder().decode(TokenResponse.self, from: data).result
    }

    func meteringPoints(accessToken: String) async throws -> [MeteringPointDTO] {
        let url = URL(string: "\(requestURL)/MeteringPoints/MeteringPoints?includeAll=false")!
        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data = try await send(request)
        let decoded = try JSONDecoder().decode(MeteringPointsResponseDTO.self, from: data)
        return decoded.result
    }

    func datesAreValid(start: Date, end: Date) throws {
        // The API requires distinct calendar dates and does not accept end dates in the future.
        var calendar = Calendar(identifier: .gregorian)
        guard let timeZone = TimeZone(identifier: self.timeZone) else {
            throw PowerConsumptionDataService.ConsumptionDataError.invalidTimezone
        }
        calendar.timeZone = timeZone
        guard
            start < end,
            !calendar.isDate(start, inSameDayAs: end)
                else {
            throw PowerConsumptionDataService.ConsumptionDataError.invalidDates
        }
    }
    
    /// Retrieves the power consumptions for the specified metering point and time range at the granularity supported by the metering point. The returned consumptions are in local time (Copenhagen) and must be converted to UTC for storage.
    /// - Parameters:
    ///   - from: The start date of the time range.
    ///   - to: The end date of the time range.
    ///   - meteringPoint: The metering point identifier.
    ///   - requestedGranularity: The requested granularity (quarter-hour, hour, day, month). It needs to match the granularity supported by the metering point.
    ///   - accessToken: The access token for authentication.
    /// - Returns: An array of PowerConsumption objects.
    func fetchPowerConsumptions(
        from: Date,
        to: Date?,
        meteringPoint: String,
        requestedGranularity: PowerDataGranularity,
        accessToken: String?
    ) async throws -> [PowerConsumption] {
        guard let to else { throw PowerConsumptionDataService.ConsumptionDataError.endDateMissing }
        guard let accessToken else { throw PowerConsumptionDataService.ConsumptionDataError.missingAccessToken }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Europe/Copenhagen")!
        formatter.dateFormat = "yyyy-MM-dd"

        let fromString = formatter.string(from: from)
        let toString = formatter.string(from: to)
        guard fromString < toString else { throw PowerConsumptionDataService.ConsumptionDataError.invalidResponse }

        let url = URL(string: "\(requestURL)/MeterData/GetTimeSeries/\(fromString)/\(toString)/\(requestedGranularity.elOverblikAggregation)")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            MeteringPointsBody(meteringPoints: .init(meteringPoint: [meteringPoint]))
        )
        let data = try await send(request)
        let decoded = try JSONDecoder().decode(TimeSeriesResponseDTO.self, from: data)
        guard let marketDocument = decoded.result.first?.marketDocument else {
            throw PowerConsumptionDataService.ConsumptionDataError.decodingFailed
        }
        
        // Create an array of PowerConsumption
        // ElOverblik timestamps use ISO8601, e.g. 2026-12-04T15:58:29Z.
        let iso8601Formatter = ISO8601DateFormatter()
        iso8601Formatter.formatOptions = [.withInternetDateTime]
        var result: [PowerConsumption] = []
        for timeSeries in marketDocument.timeSeries {
            // Get unit.
            guard
                let apiValueUnitString = timeSeries.measurementUnitName,
                let apiValueUnit = UnitEnergy.fromKnownSymbol(apiValueUnitString) else {
                continue
            }
            for period in timeSeries.periods {
                // Get the start time and granularity of the period
                guard
                    let periodStart = period.timeInterval?.start,
                    let periodStartDate = iso8601Formatter.date(from: periodStart),
                    let returnedGranularity = PowerDataGranularity(elOverblikSymbol: period.resolution ?? "")
                else {
                    continue
                }

                // Iterate through the points in the period and import values. The first value (point.position = 1) corresponds to the consumption at periodStart, the second value (point.position = 2) corresponds to periodStart + 1 * returnedGranularity, and so on.
                for point in period.points {
                    guard
                        let position = point.position,
                        let positionDouble = Double(position),
                        let quantity = point.outQuantity,
                        let quantityDouble = Double(quantity)
                    else {
                        continue
                    }
                    let timestamp = periodStartDate.addingTimeInterval((positionDouble - 1) * Double(returnedGranularity.resolutionMinutes) * 60)
                    
                    // The API timestamp contains `Z`, so ISO8601 parsing already returns the UTC instant.
                    // Keep the Copenhagen timezone as metadata for display and calendar operations.
                    let timeZone = TimeZone(identifier: "Europe/Copenhagen")!
                    let timeUTC = timestamp
                    
                    // Convert to kWh using Measurement<UnitEnergy>
                    let measurement = Measurement<UnitEnergy>(value: quantityDouble, unit: apiValueUnit)
                    result.append(PowerConsumption(
                        serviceName: name,
                        timeUTC: timeUTC,
                        timeZone: timeZone,
                        granularity: returnedGranularity,
                        consumption: measurement
                    ))
                }
            }
        }
        return result.sorted()
    }
    
    class func classString() -> String {
        return NSStringFromClass(self)
    }
}
