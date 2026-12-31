//
//  PowerConsumptionAPIProtocol.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 20/12/2026.
//

import Foundation

/// Protocol that power consumption provider classes must conform to.
protocol PowerConsumptionAPIProtocol {
    /// Version of the data model used by the provider implementation
    static var currentDataModelVersion: String { get }
    static var timeZone: String { get }
    /// Default initializer requirement so implementations can be instantiated by name
    init()
    var name: String { get }
    var websiteURL: URL? { get }
    var apiDocumentationURL: URL? { get }
    var supportsHistoricalConsumptions: Bool { get }
    var earliestAvailableDate: Date? { get }
    var latestAvailableDate: Date? { get }
    var requestURL: URL { get }
    var refreshTokenAccount: String { get }
    func accessToken(refreshToken: String) async throws -> String
    func datesAreValid(start: Date, end: Date) throws
    func fetchPowerConsumptions(from: Date, to: Date?, meteringPoint: String, requestedGranularity: PowerDataGranularity, accessToken: String?) async throws -> [PowerConsumption]
    static func classString() -> String
}
