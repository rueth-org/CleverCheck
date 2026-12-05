//
//  ElOverblikAPIClient.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 29/11/2026.
//

import Foundation

enum PowerConsumptionGranularity: String, Codable {
    init?(rawValue: String) {
        switch rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "p1m", "monthly":
            self = .monthly
        case "pt15m", "quarterly", "15min", "15m":
            self = .quarterly
        case "pt1h", "hourly", "hour":
            self = .hourly
        case "andet", "other":
            self = .other
        default:
            return nil
        }
    }
    
    // Keep raw values aligned with the API so persisted values stay stable.
    case monthly = "P1M"
    case quarterly = "PT15M"
    case hourly = "PT1H"
    case other = "ANDET"
    
    // Returns the number of seconds represented by the granularity.
    var seconds: TimeInterval {
        switch self {
        case .monthly:
            return 30 * 24 * 60 * 60 // Approximate month as 30 days
        case .quarterly:
            return 15 * 60 // 15 minutes
        case .hourly:
            return 60 * 60 // 1 hour
        case .other:
            return 0 // Unknown duration
        }
    }
    
    var aggregation: String {
        switch self {
        case .quarterly: return "Quarter"
        case .hourly: return "Hour"
        case .monthly: return "Month"
        case .other: return "Actual"
        }
    }
}

struct ElOverblikAPIClient {
    enum APIError: Error {
        case emptyRefreshToken
        case invalidResponse
        case httpStatus(Int)
        case decodingFailed
        case missingMeteringPointID
    }

    static let shared = ElOverblikAPIClient()

    private let base = "https://api.eloverblik.dk/customerapi/api"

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
            throw APIError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.httpStatus(http.statusCode)
        }
        return data
    }

    func accessToken(refreshToken: String) async throws -> String {
        let token = refreshToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw APIError.emptyRefreshToken }

        var request = URLRequest(url: URL(string: "\(base)/Token")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data = try await send(request)
        return try JSONDecoder().decode(TokenResponse.self, from: data).result
    }

    func meteringPoints(accessToken: String) async throws -> [MeteringPointDTO] {
        let url = URL(string: "\(base)/MeteringPoints/MeteringPoints?includeAll=false")!
        var request = URLRequest(url: url)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data = try await send(request)
        let decoded = try JSONDecoder().decode(MeteringPointsResponseDTO.self, from: data)
        return decoded.result
    }

    // Dates are calendar dates in Denmark; `to` is exclusive.
    func timeSeries(
        accessToken: String,
        meteringPoint: String,
        from: Date,
        to: Date,
        granularity: PowerConsumptionGranularity
    ) async throws -> MarketDocumentDTO {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Europe/Copenhagen")!
        formatter.dateFormat = "yyyy-MM-dd"

        let fromString = formatter.string(from: from)
        let toString = formatter.string(from: to)
        guard fromString < toString else { throw APIError.invalidResponse }

        let url = URL(string: "\(base)/MeterData/GetTimeSeries/\(fromString)/\(toString)/\(granularity.aggregation)")!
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
            throw APIError.decodingFailed
        }
        return marketDocument
    }
}
