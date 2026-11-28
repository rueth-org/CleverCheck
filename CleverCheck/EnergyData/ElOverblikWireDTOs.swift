//
//  ElOverblikWireDTOs.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 27/11/2026.
//

import Foundation

// Request payload
struct TimeSeriesRequestDTO: Encodable {
    let meteringPoints: [String]
    let fromDate: Date
    let toDate: Date
    let aggregation: String
}

// Metering points response
struct MeteringPointsResponseDTO: Decodable {
    let result: [MeteringPointDTO]
}

struct MeteringPointDTO: Decodable {
    let meteringPointId: String
    let typeOfMP: String?
    let streetName: String?
    let gridAreaCode: String?
}

// Time-series response (skeleton; keep extendable as you validate real payloads)
struct TimeSeriesResponseDTO: Decodable {
    let result: [TimeSeriesEnvelopeDTO]
}

struct TimeSeriesEnvelopeDTO: Decodable {
    let myEnergyDataMarketDocument: [MarketDocumentDTO]
}

struct MarketDocumentDTO: Decodable {
    let timeSeries: [TimeSeriesDTO]
}

struct TimeSeriesDTO: Decodable {
    let measureUnit: String?
    let periods: [PeriodDTO]
}

struct PeriodDTO: Decodable {
    let points: [PointDTO]
}

struct PointDTO: Decodable {
    let positionStartDateUTC: Date?
    let positionEndDateUTC: Date?
    let outQuantity: Double?
}
