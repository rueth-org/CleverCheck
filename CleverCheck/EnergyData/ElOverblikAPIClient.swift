//
//  ElOverblikAPIClient.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 29/11/2026.
//

import Foundation

struct ElOverblikAPIClient {
    enum APIError: Error {
        case emptyRefreshToken
        case invalidResponse
        case httpStatus(Int)
        case decodingFailed
    }

    static let shared = ElOverblikAPIClient()

    private let base = "https://api.eloverblik.dk/customerapi/api"

    private struct TokenResponse: Decodable {
        let result: String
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
        to: Date
    ) async throws -> Data {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: "Europe/Copenhagen")!
        formatter.dateFormat = "yyyy-MM-dd"

        let fromString = formatter.string(from: from)
        let toString = formatter.string(from: to)
        guard fromString < toString else { throw APIError.invalidResponse }

        let url = URL(string: "\(base)/MeterData/GetTimeSeries/\(fromString)/\(toString)/Hour")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            MeteringPointsBody(meteringPoints: .init(meteringPoint: [meteringPoint]))
        )
        return try await send(request)
    }
}
