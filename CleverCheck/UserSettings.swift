//
//  UserSettings.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 23/11/2025.
//

import Foundation
import SwiftUI
import SwiftData

final class UserSettings: ObservableObject {
    static let shared = UserSettings()
    
    enum EnergyUnit: String, CaseIterable, Identifiable {
        case kWh
        case cal
        case J
        case kJ
        case kCal
        
        var id: String { rawValue }
        
        var unit: UnitEnergy {
            switch self {
            case .kWh: return .kilowattHours
            case .cal: return .calories
            case .J: return .joules
            case .kJ: return .kilojoules
            case .kCal: return .kilocalories
            }
        }
        
        var symbol: String { rawValue }
    }
    
    enum PowerUnit: String, CaseIterable, Identifiable {
        case TW
        case GW
        case MW
        case kW
        case W
        case mW
        case µW
        case nW
        case pW
        case fW
        case hp
        
        var id: String { rawValue }
        
        var unit: UnitPower {
            switch self {
            case .TW: return .terawatts
            case .GW: return .gigawatts
            case .MW: return .megawatts
            case .kW: return .kilowatts
            case .W: return .watts
            case .mW: return .milliwatts
            case .µW: return .microwatts
            case .nW: return .nanowatts
            case .pW: return .picowatts
            case .fW: return .femtowatts
            case .hp: return .horsepower
            }
        }
        
        var symbol: String { rawValue }
    }
    
    enum FuelConsumptionUnit: String, CaseIterable, Identifiable, Codable {
        case litersPer100km
        case milesPerGallonUS
        case milesPerGallonImperial
        case kilometersPerLiter
        
        var id: String { rawValue }
        
        var symbol: String {
            switch self {
            case .litersPer100km: return "l/100km"
            case .milesPerGallonUS: return "mpg US"
            case .milesPerGallonImperial: return "mpg Imp"
            case .kilometersPerLiter: return "km/l"
            }
        }
        
        var fuelCostUnit: FuelCostUnit {
            switch self {
            case .litersPer100km: return .costPerLiter
            case .milesPerGallonUS: return .costPerGallonUS
            case .milesPerGallonImperial: return .costPerGallonImperial
            case .kilometersPerLiter: return .costPerLiter
            }
        }
        
        /// Failable initializer that accepts either the `symbol` (like "l/100km") or the enum `rawValue`
        /// and returns the corresponding `FuelConsumptionUnit`.
        init?(symbol: String) {
            let normalized = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
            if let match = Self.allCases.first(where: { $0.symbol == normalized || $0.rawValue == normalized }) {
                self = match
            } else {
                return nil
            }
        }
    }
    
    enum FuelCostUnit: String, CaseIterable, Identifiable {
        case costPerLiter
        case costPerGallonUS
        case costPerGallonImperial
        
        var id: String { rawValue }
        
        var unitExtension: String {
            switch self {
            case .costPerLiter: return "/l"
            case .costPerGallonUS: return "/gal US"
            case .costPerGallonImperial: return "/gal Imp"
            }
        }
    }
    
    @AppStorage("measurementSystem") var measurementSystemIdentifier: String = Locale.current.measurementSystem.identifier
    @AppStorage("currencyIdentifier") var currencyIdentifier: String = Locale.current.currency?.identifier ?? "EUR"
    @AppStorage("energyUnitSymbol") var energyUnitSymbol: String = "kWh"
    @AppStorage("powerUnitSymbol") var powerUnitSymbol: String = "kW"
    @AppStorage("energyOverDistance") var energyOverDistance: Bool = true
    @AppStorage("distanceMultiplier") var distanceMultiplier: Int = 100
    @AppStorage("vatRate") var vatRate: Double = 0.25
    @AppStorage("displayGrossPrices") var displayGrossPrices: Bool = true
    @AppStorage("referenceSOC") var referenceSOC: Double = 0.8
    @AppStorage("disableCache") var disableCache: Bool = false
    
    // TODO: Remove
    @AppStorage("useRelatedConsumptions") private var useRelatedConsumptionsRaw: Bool = true {
        didSet {
            // If AppStorage (UserDefaults) changed externally, reflect the change to the published property
            if useRelatedConsumptions != useRelatedConsumptionsRaw {
                useRelatedConsumptions = useRelatedConsumptionsRaw
            }
        }
    }
    @Published var useRelatedConsumptions: Bool = true {
        didSet {
            // Sync to AppStorage backing value when changed from code
            if useRelatedConsumptionsRaw != useRelatedConsumptions {
                useRelatedConsumptionsRaw = useRelatedConsumptions
            }
        }
    }

    // TODO: Remove
    @AppStorage("useCalculatedValues") private var useCalculatedValuesRaw: Bool = true {
        didSet {
            // If AppStorage (UserDefaults) changed externally, reflect the change to the published property
            if useCalculatedValues != useCalculatedValuesRaw {
                useCalculatedValues = useCalculatedValuesRaw
            }
        }
    }
    @Published var useCalculatedValues: Bool = true {
        didSet {
            // Sync to AppStorage backing value when changed from code
            if useCalculatedValuesRaw != useCalculatedValues {
                useCalculatedValuesRaw = useCalculatedValues
            }
        }
    }
    
    @AppStorage("valueSource") private var valueSourceRaw: String = "automatic" {
        didSet {
            // If AppStorage (UserDefaults) changed externally, reflect the change to the published property
            let newValue = HomeConsumption.ValueSource.init(rawValue: valueSourceRaw) ?? .automatic
            if valueSource != newValue {
                valueSource = newValue
            }
        }
    }
    @Published var valueSource: HomeConsumption.ValueSource = .automatic {
        didSet {
            // Sync to AppStorage backing value when changed from code
            if valueSourceRaw != valueSource.rawValue {
                valueSourceRaw = valueSource.rawValue
            }
        }
    }

    @AppStorage("selectedCarId") private var selectedCarIdRaw: String = ""
    var selectedCarId: String? {
        get { selectedCarIdRaw.isEmpty ? nil : selectedCarIdRaw }
        set { selectedCarIdRaw = newValue ?? "" }
    }
    
    @AppStorage("selectedLocationId") private var selectedLocationIdRaw: String = ""
    var selectedLocationId: String? {
        get { selectedLocationIdRaw.isEmpty ? nil : selectedLocationIdRaw }
        set { selectedLocationIdRaw = newValue ?? "" }
    }
    
    @AppStorage("preferredCurrencies") private var preferredCurrenciesRaw: String = "DKK,PLN,RON,SEK,CZK,HUF,GBP,CHF,NOK,BAM,RSD,ALL"
    @Published var preferredCurrencies: [String] = [] {
        didSet {
            // Sync to AppStorage string when changed
            preferredCurrenciesRaw = preferredCurrencies.joined(separator: ",")
        }
    }
    
    @AppStorage("referenceFuelConsumption") var referenceFuelConsumption: Double = 7.0
    
    @AppStorage("fuelConsumptionUnitRaw") private var fuelConsumptionUnitRaw: String = "l/100km" {
        didSet {
            // If AppStorage (UserDefaults) changed externally, reflect the change to the published property
            if let newValue = FuelConsumptionUnit(symbol: fuelConsumptionUnitRaw), newValue != fuelConsumptionUnit {
                fuelConsumptionUnit = newValue
            }
        }
    }

    @Published var fuelConsumptionUnit: FuelConsumptionUnit = .litersPer100km {
        didSet {
            // Sync to AppStorage string when changed from code
            if fuelConsumptionUnitRaw != fuelConsumptionUnit.symbol {
                fuelConsumptionUnitRaw = fuelConsumptionUnit.symbol
            }
        }
    }
    
    /// Stores the instance of CurrencyConverterService after async initialization
    var currencyConverterService: CurrencyConverterService?
    
    // MARK: - Async Initializers
    /// Call this method to asynchronously and safely initialize the currencyConverterService property
    @MainActor
    func loadCurrencyConverterService(data: Data? = nil) async throws {
        self.currencyConverterService = try await CurrencyConverterService.makeService(data: data)
    }
    
    // TODO make Show Archived Cars/Plans... persistent
    
    var consumptionUnitSymbol: String {
        if energyOverDistance {
            "\(energyUnit.symbol)/\(distanceMultiplier != 1 ? String(distanceMultiplier) : "")\(distanceUnit.symbol)"
        } else {
            "\(distanceMultiplier != 1 ? String(distanceMultiplier) : "")\(distanceUnit.symbol)/\(energyUnit.symbol)"
        }
    }
    
    var distanceUnit: UnitLength {
        switch measurementSystemIdentifier {
        case Locale.MeasurementSystem.metric.identifier:
            return .kilometers
        case Locale.MeasurementSystem.us.identifier, Locale.MeasurementSystem.uk.identifier:
            return .miles
        default:
            fatalError()
        }
    }
    
    /// Returns the energy unit derived from the user setting for energy unit symbol, defaults to kWh
    var energyUnit: UnitEnergy {
        if let unit = UnitEnergy.fromKnownSymbol(energyUnitSymbol) {
            return unit
        } else {
            return .kilowattHours
        }
    }
    
    /// Returns the power unit derived from the user setting for power unit symbol, defaults to kW
    var powerUnit: UnitPower {
        if let unit = UnitPower.fromKnownSymbol(powerUnitSymbol) {
            return unit
        } else {
            return .kilowatts
        }
    }
    
    var currency: Locale.Currency {
        Locale.Currency.init(currencyIdentifier)
    }
    
    var groupingDateFormatter: DateFormatter {
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM"
        return dateFormatter
    }
    
    var shortDateFormatter: DateFormatter {
        let dateFormatter = DateFormatter()
        dateFormatter.setLocalizedDateFormatFromTemplate("yyyy/MM/dd")
        return dateFormatter
    }
    
    var displayDateFormat: Date.FormatStyle {
        Date.FormatStyle().year().month(.twoDigits).day(.twoDigits)
    }
    
    var displayDateFormatInSection: Date.FormatStyle {
        Date.FormatStyle().year().month(.wide)
    }
    
    // Constants
    let elOverblikRefreshTokenAccount = "ElOverblikRefreshToken"
    
    private init() {
        // Initialize published property from stored string
        preferredCurrencies = preferredCurrenciesRaw.split(separator: ",").map { String($0) }

        // Initialize published property from AppStorage backing value
        useRelatedConsumptions = useRelatedConsumptionsRaw

        // Initialize fuelConsumptionUnit from stored AppStorage string
        if let stored = FuelConsumptionUnit(symbol: fuelConsumptionUnitRaw) {
            fuelConsumptionUnit = stored
        }
    }
    
    func format(_ value: Double, withSignificantDigits: Int) -> String {
        if !value.isFinite || value == .greatestFiniteMagnitude || value.isNaN { return "-" }
        let integerPart = Int(floor(value)) // Get the whole number part
        let digitCount = String(integerPart.magnitude).count // Count digits in the magnitude
        let digits = withSignificantDigits < digitCount ? digitCount : withSignificantDigits
        let style = Decimal.FormatStyle(locale: Locale.current)
            .rounded(rule: .toNearestOrAwayFromZero)
            .precision(.significantDigits(1...digits))
        return style.format(Decimal(value))
    }
    
    func formatAsCurrencyNoSymbol(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = .current
        formatter.minimumFractionDigits = value < 10 ? 2 : 0
        formatter.maximumFractionDigits = value < 10 ? 2 : 0
        return formatter.string(from: NSNumber(value: value)) ?? "-"
    }
    
    /// Converts a specific energy price (e.g., EUR/kWh) to a different energy unit.
    /// See https://developer.apple.com/documentation/foundation/unitenergy for more details on energy units.
    /// - Parameters:
    ///   - amount: The monetary value of the specific price to be converted.
    ///   - initialUnit: The initial energy unit.
    ///   - targetUnit: The target energy unit.
    /// - Returns: The converted price.
    func convertEnergyPrice(amount: Double, from initialUnit: UnitEnergy, to targetUnit: UnitEnergy) -> Double {
        let conversionFactor = 1 / Measurement<UnitEnergy>(value: 1, unit: initialUnit).converted(to: targetUnit).value
        return amount * conversionFactor
    }
    
    /// Converts a specific energy price (e.g., EUR/kWh) to a different energy unit.
    /// Only supports symbols listed in https://developer.apple.com/documentation/foundation/unitenergy
    /// - Parameters:
    ///   - amount: The monetary value of the specific price to be converted.
    ///   - initialUnitSymbol: The current symbol of the energy unit (e.g., kWh).
    ///   - targetUnitSymbol: The target symbol of the energy unit.
    /// - Returns: The converted price, nil if the symbol is not in the list of symbols.
    func convertEnergyPrice(amount: Double, from initialUnitSymbol: String, to targetUnitSymbol: String) -> Double? {
        if let initialUnit = UnitEnergy.fromKnownSymbol(initialUnitSymbol), let targetUnit = UnitEnergy.fromKnownSymbol(targetUnitSymbol) {
            return convertEnergyPrice(amount: amount, from: initialUnit, to: targetUnit)
        } else {
            return nil
        }
    }
}

extension UnitEnergy {
    static func fromKnownSymbol(_ raw: String) -> UnitEnergy? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        switch s {
        case "kwh":
            return .kilowattHours
        case "j":
            return .joules
        case "kj":
            return .kilojoules
        case "cal":
            return .calories
        case "kcal":
            return .kilocalories
        default:
            return nil
        }
    }
}

extension UnitPower {
    static func fromKnownSymbol(_ raw: String) -> UnitPower? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines) // We can't do lowercased() here as MW and mW are different units, so we need to preserve case for those.

        switch s {
        case "GW", "gw", "gW", "Gw": return .gigawatts
        case "MW", "Mw": return .megawatts
        case "kW", "kw", "Kw", "KW": return .kilowatts
        case "W", "w": return .watts
        case "mW", "mw": return .milliwatts
        case "µW", "µw": return .microwatts
        case "nW", "nw", "Nw", "NW": return .nanowatts
        case "pW", "pw", "Pw", "PW": return .picowatts
        case "fW", "fw", "Fw", "FW": return .femtowatts
        case "hp", "HP", "hP", "Hp": return .horsepower
        default: return nil
        }
    }
}
