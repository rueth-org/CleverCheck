//
//  PowerConsumptionAPIClient.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 27/11/2026.
//

import Foundation

final class ElOverblikAPIClient: PowerConsumptionAPIProtocol {
    private let session: URLSession
    private let baseURL: URL
    private let authProvider: PowerConsumptionAuthProviding
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    init(
        session: URLSession = .shared,
        baseURL: URL,
        authProvider: PowerConsumptionAuthProviding
    ) {
        self.session = session
        self.baseURL = baseURL
        self.authProvider = authProvider

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder
    }

    func meteringPoints() async throws -> [PowerConsumptionMeteringPoint] {
        let request = try await makeRequest(
            path: "/customerapi/api/meteringpoints/meteringpoints",
            method: "GET"
        )

        let response: MeteringPointsResponseDTO = try await send(request)
        return response.result.map {
            PowerConsumptionMeteringPoint(
                id: $0.meteringPointId,
                type: $0.typeOfMP,
                address: $0.streetName,
                gridArea: $0.gridAreaCode
            )
        }
    }

    func consumption(
        for meteringPointID: String,
        from start: Date,
        to end: Date,
        resolution: PowerConsumptionResolution
    ) async throws -> PowerConsumptionSeries {
        let body = TimeSeriesRequestDTO(
            meteringPoints: [meteringPointID],
            fromDate: start,
            toDate: end,
            aggregation: resolution.rawValue
        )

        let request = try await makeRequest(
            path: "/customerapi/api/meterdata/gettimeseries/\(meteringPointID)",
            method: "POST",
            body: body
        )

        let response: TimeSeriesResponseDTO = try await send(request)
        let intervals = response.result.flatMap(\.myEnergyDataMarketDocument).flatMap { document in
            document.timeSeries.flatMap { series in
                series.periods.flatMap { period in
                    period.points.compactMap { point -> PowerConsumptionInterval? in
                        guard let startUTC = point.positionStartDateUTC else { return nil }
                        guard let endUTC = point.positionEndDateUTC else { return nil }
                        guard let value = point.outQuantity else { return nil }

                        // Keep this normalization hook in one place if API unit changes.
                        let kWh = Self.normalizeToKWh(value: value, unit: series.measureUnit)
                        return PowerConsumptionInterval(
                            startUTC: startUTC,
                            endUTC: endUTC,
                            valueKWh: kWh
                        )
                    }
                }
            }
        }

        return PowerConsumptionSeries(
            meteringPointID: meteringPointID,
            resolution: resolution,
            unit: "kWh",
            intervals: intervals.sorted { $0.startUTC < $1.startUTC }
        )
    }

    // MARK: - Networking

    private func makeRequest(
        path: String,
        method: String
    ) async throws -> URLRequest {
        let url = baseURL.appendingPathComponent(path)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let token = try await authProvider.accessToken()
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        return request
    }

    private func makeRequest<T: Encodable>(
        path: String,
        method: String,
        body: T? = nil
    ) async throws -> URLRequest {
        let url = baseURL.appendingPathComponent(path)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let token = try await authProvider.accessToken()
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        if let body {
            request.httpBody = try encoder.encode(body)
        }
        return request
    }

    private func send<Response: Decodable>(_ request: URLRequest) async throws -> Response {
        let (data, response) = try await session.data(for: request)

        guard let http = response as? HTTPURLResponse else {
            throw PowerConsumptionAPIError.invalidResponse
        }

        switch http.statusCode {
        case 200...299:
            break
        case 401, 403:
            throw PowerConsumptionAPIError.authenticationFailed(statusCode: http.statusCode)
        case 404:
            throw PowerConsumptionAPIError.notFound
        case 429:
            throw PowerConsumptionAPIError.rateLimited(retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
        default:
            throw PowerConsumptionAPIError.httpStatus(code: http.statusCode, payload: data)
        }

        do {
            return try decoder.decode(Response.self, from: data)
        } catch {
            throw PowerConsumptionAPIError.decodingFailed(underlying: error)
        }
    }

    private static func normalizeToKWh(value: Double, unit: String?) -> Double {
        switch unit?.lowercased() {
        case "kwh", nil:
            return value
        case "wh":
            return value / 1000.0
        case "mwh":
            return value * 1000.0
        default:
            return value
        }
    }
}

// MARK: - Auth abstraction

protocol PowerConsumptionAuthProviding {
    func accessToken() async throws -> String
}

// MARK: - Errors

enum PowerConsumptionAPIError: Error {
    case invalidResponse
    case authenticationFailed(statusCode: Int)
    case notFound
    case rateLimited(retryAfter: String?)
    case httpStatus(code: Int, payload: Data)
    case decodingFailed(underlying: Error)
}
