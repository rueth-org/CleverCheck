import Foundation

extension HomeConsumption {
    enum Aggregation: CaseIterable {
        case minute
        case quarter
        case hour
        case day
        case month
    }

    /// Calculates absolute costs by period and component from the stored consumption and price time series.
    /// Variable components are multiplied by consumption; fixed components are prorated over each source period.
    /// If the requested aggregation is broader than the available data, all available data is returned in one bucket.
    func absoluteCost(
        for aggregation: Aggregation,
        in requestedPeriod: (start: Date, end: Date)? = nil
    ) -> [Date: [String: Cost]] {
        guard validUntil > validFrom else { return [:] }
        guard let prices else { return [:] }

        let calendar = Calendar.current
        let calculationStart = max(validFrom, requestedPeriod?.start ?? validFrom)
        let calculationEnd = min(validUntil, requestedPeriod?.end ?? validUntil)
        guard calculationEnd > calculationStart else { return [:] }

        let consumptionPeriods: [Period<Double>]
        if let consumptions {
            consumptionPeriods = consumptions.consumptionsKWh.compactMap { date, value in
                guard
                    let end = date.addingPeriod(consumptions.granularity, calendar: calendar),
                    end > date,
                    end > calculationStart,
                    date < calculationEnd
                else {
                    return nil
                }
                return Period(start: date, end: end, value: value)
            }
            .sorted { $0.start < $1.start }
        } else {
            consumptionPeriods = []
        }

        let fixedStartBeforeRange = prices.fixedPrices.keys.filter { $0 <= calculationStart }.max()
        let variableStartBeforeRange = prices.variablePrices.keys.filter { $0 <= calculationStart }.max()
        let priceStarts = Set(
            [fixedStartBeforeRange, variableStartBeforeRange].compactMap { $0 }
                + prices.fixedPrices.keys.filter { $0 >= calculationStart }
                + prices.variablePrices.keys.filter { $0 >= calculationStart }
        ).sorted()
        var currentFixedPrices: [String: Double] = [:]
        var currentVariablePrices: [String: Double] = [:]
        let includingVAT = UserSettings.shared.displayGrossPrices
        let convertPrice: (Double) -> Double = { price in
            if includingVAT && !prices.pricesIncludeVAT {
                return price * UserSettings.shared.vatRate
            } else if !includingVAT && prices.pricesIncludeVAT {
                return price / UserSettings.shared.vatRate
            } else {
                return price
            }
        }
        let pricePeriods = priceStarts.compactMap { date -> Period<(fixed: [String: Double], variable: [String: Double])>? in
            if let fixedPrices = prices.fixedPrices[date] {
                currentFixedPrices = fixedPrices.mapValues(convertPrice)
            }
            if let variablePrices = prices.variablePrices[date] {
                currentVariablePrices = variablePrices.mapValues(convertPrice)
            }

            guard
                let end = date.addingPeriod(prices.granularity, calendar: calendar),
                end > date,
                end > calculationStart,
                date < calculationEnd
            else {
                return nil
            }
            return Period(
                start: date,
                end: end,
                value: (fixed: currentFixedPrices, variable: currentVariablePrices)
            )
        }
        guard !pricePeriods.isEmpty else { return [:] }

        let rangeStart = calculationStart
        let rangeEnd = calculationEnd

        var result: [Date: [String: Double]] = [:]
        var current = rangeStart
        var consumptionIndex = 0
        var priceIndex = 0

        while current < rangeEnd {
            while consumptionIndex < consumptionPeriods.count && consumptionPeriods[consumptionIndex].end <= current {
                consumptionIndex += 1
            }
            while priceIndex < pricePeriods.count && pricePeriods[priceIndex].end <= current {
                priceIndex += 1
            }

            let consumptionPeriod = consumptionPeriods.indices.contains(consumptionIndex)
                && consumptionPeriods[consumptionIndex].start <= current
                ? consumptionPeriods[consumptionIndex]
                : nil
            let pricePeriod = pricePeriods.indices.contains(priceIndex)
                && pricePeriods[priceIndex].start <= current
                ? pricePeriods[priceIndex]
                : nil

            let nextSourceStart = [
                consumptionPeriod == nil && consumptionPeriods.indices.contains(consumptionIndex)
                    ? consumptionPeriods[consumptionIndex].start
                    : nil,
                pricePeriod == nil && pricePeriods.indices.contains(priceIndex)
                    ? pricePeriods[priceIndex].start
                    : nil
            ].compactMap { $0 }.min()
            let nextSourceBoundary = [
                consumptionPeriod?.end,
                pricePeriod?.end,
                nextSourceStart,
                nextAggregationBoundary(after: current, aggregation: aggregation, calendar: calendar)
            ].compactMap { $0 }.min() ?? rangeEnd
            let segmentEnd = min(nextSourceBoundary, rangeEnd)
            let segmentDuration = segmentEnd.timeIntervalSince(current)

            if segmentDuration > 0, let pricePeriod {
                let bucket = aggregation.start(of: current, calendar: calendar)
                let fixedProportion = segmentDuration / pricePeriod.duration
                let consumption = consumptionPeriod.map {
                    $0.value * segmentDuration / $0.duration
                } ?? 0

                for (label, price) in pricePeriod.value.fixed {
                    result[bucket, default: [:]][label, default: 0] += price * fixedProportion
                }
                for (label, price) in pricePeriod.value.variable {
                    result[bucket, default: [:]][label, default: 0] += consumption * price
                }
            }
            current = segmentEnd
        }

        return result.mapValues { components in
            components.mapValues { Cost(amount: $0, currency: prices.currency) }
        }
    }

    private struct Period<Value> {
        let start: Date
        let end: Date
        let value: Value

        var duration: TimeInterval { end.timeIntervalSince(start) }
    }

    private func nextAggregationBoundary(after date: Date, aggregation: Aggregation, calendar: Calendar) -> Date? {
        switch aggregation {
        case .minute:
            return calendar.date(byAdding: .minute, value: 1, to: aggregation.start(of: date, calendar: calendar))
        case .quarter:
            return calendar.date(byAdding: .minute, value: 15, to: aggregation.start(of: date, calendar: calendar))
        case .hour:
            return calendar.date(byAdding: .hour, value: 1, to: aggregation.start(of: date, calendar: calendar))
        case .day:
            return calendar.date(byAdding: .day, value: 1, to: aggregation.start(of: date, calendar: calendar))
        case .month:
            return calendar.date(byAdding: .month, value: 1, to: aggregation.start(of: date, calendar: calendar))
        }
    }
}

private extension HomeConsumption.Aggregation {
    func start(of date: Date, calendar: Calendar) -> Date {
        switch self {
        case .minute:
            return calendar.dateInterval(of: .minute, for: date)?.start ?? date
        case .quarter:
            let hourStart = calendar.dateInterval(of: .hour, for: date)?.start ?? date
            let minute = calendar.component(.minute, from: date)
            return calendar.date(byAdding: .minute, value: (minute / 15) * 15, to: hourStart) ?? date
        case .hour:
            return calendar.dateInterval(of: .hour, for: date)?.start ?? date
        case .day:
            return calendar.startOfDay(for: date)
        case .month:
            return calendar.dateInterval(of: .month, for: date)?.start ?? date
        }
    }
}

extension Date {
    func addingPeriod(_ granularity: PowerConsumptionGranularity, calendar: Calendar) -> Date? {
        switch granularity {
        case .monthly:
            return calendar.date(byAdding: .month, value: 1, to: self)
        case .daily:
            return calendar.date(byAdding: .day, value: 1, to: self)
        case .hourly:
            return calendar.date(byAdding: .hour, value: 1, to: self)
        case .quarterHourly:
            return calendar.date(byAdding: .minute, value: 15, to: self)
        case .other:
            return nil
        }
    }
}

extension Date {
    func addingPeriod(_ granularity: PowerPriceGranularity, calendar: Calendar) -> Date? {
        calendar.date(byAdding: .minute, value: granularity.resolutionMinutes, to: self)
    }
}
