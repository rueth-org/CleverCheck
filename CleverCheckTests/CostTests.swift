import Foundation
import Testing
@testable import CleverCheck

@Suite("Cost struct")
struct CostTests {
    @Test("Initialization sets amount and currency")
    func testInit() {
        let cost = Cost(amount: 10.0, currency: "USD")
        #expect(cost.amount == 10.0)
        #expect(cost.currency == "USD")
    }

    @Test("Converted to same currency returns self")
    func testConversionToSameCurrency() {
        let cost = Cost(amount: 5.0, currency: "EUR")
        #expect(cost.converted(to: "EUR") == cost)
    }

    @Test("Converted to other currency uses service rate")
    func testConversionToOtherCurrency() async throws {
        try await UserSettings.shared.loadCurrencyConverterService(data: testXMLData)

        let converted = Cost(amount: 10.0, currency: "USD").converted(to: "EUR")

        #expect(converted?.amount == 10.0 / 1.2059)
        #expect(converted?.currency == "EUR")
    }

    @Test("Conversion returns nil if service unavailable")
    func testConversionNoService() {
        UserSettings.shared.currencyConverterService = nil
        #expect(Cost(amount: 7.0, currency: "USD").converted(to: "EUR") == nil)
    }

    @Test("Conversion returns nil if no rate available")
    func testConversionNoRate() async throws {
        try await UserSettings.shared.loadCurrencyConverterService(data: testXMLData)
        #expect(Cost(amount: 7.0, currency: "USD").converted(to: "ABC") == nil)
    }

    @Test("Formatted returns currency string")
    func testFormatted() {
        let result = Cost(amount: 12.5, currency: "USD").formatted()
        #expect(result.contains("$") || result.contains("USD"))
    }

    @Test("AdditiveArithmetic zero is zero")
    func testZero() {
        #expect(Cost.zero.amount == 0.0)
    }

    @Test("Addition adds amounts after conversion")
    func testAddition() async throws {
        UserSettings.shared.currencyIdentifier = "EUR"
        try await UserSettings.shared.loadCurrencyConverterService(data: testXMLData)

        let result = Cost(amount: 1, currency: "USD") + Cost(amount: 3, currency: "EUR")
        #expect(result.amount == 1 / 1.2059 + 3.0)
    }

    @Test("Subtraction subtracts amounts after conversion")
    func testSubtraction() async throws {
        UserSettings.shared.currencyIdentifier = "EUR"
        try await UserSettings.shared.loadCurrencyConverterService(data: testXMLData)

        let result = Cost(amount: 4, currency: "USD") - Cost(amount: 3, currency: "EUR")
        #expect(result.amount == 4 / 1.2059 - 3.0)
    }

    private let testXMLData = """
        <gesmes:Envelope xmlns:gesmes="http://www.gesmes.org/xml/2002-08-01" xmlns="https://expenses.cash/eurofxref">
        <gesmes:subject>Reference rates</gesmes:subject>
        <gesmes:Sender><gesmes:name>Expenses</gesmes:name></gesmes:Sender>
        <Cube><Cube time="2021-05-07">
        <Cube currency="USD" rate="1.2059"/>
        <Cube currency="JPY" rate="131.76"/>
        <Cube currency="DKK" rate="7.4361"/>
        <Cube currency="GBP" rate="0.86810"/>
        </Cube></Cube>
        </gesmes:Envelope>
        """.data(using: .utf8)!
}
