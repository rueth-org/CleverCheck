import Foundation

struct HomeConsumptionChartData: Identifiable, Comparable {
    let id = UUID()
    let date: Date
    let consumption: Measurement<UnitEnergy>
    let costComponents: [String: Cost]

    var cost: Cost {
        costComponents.values.reduce(.zero, +)
    }

    static func < (lhs: HomeConsumptionChartData, rhs: HomeConsumptionChartData) -> Bool {
        lhs.date < rhs.date
    }
}

extension TimeBox {
    var homeConsumptionAggregation: HomeConsumption.Aggregation? {
        switch selectedResolution {
        case .yearly:
            return .month
        case .monthly:
            return .day
        case .daily:
            return .hour
        case .none:
            return nil
        }
    }
}

extension Location {
    @MainActor
    func detailedData(in timeBox: TimeBox) -> [HomeConsumptionChartData] {
        guard
            let timePeriod = timeBox.timePeriod,
            let aggregation = timeBox.homeConsumptionAggregation,
            let associatedHomeConsumptions
        else {
            return []
        }

        let records = associatedHomeConsumptions.filter {
            $0.validFrom <= timePeriod.end && $0.validUntil >= timePeriod.start
        }

        var consumptionsByDate: [Date: Double] = [:]
        var costsByDate: [Date: [String: Cost]] = [:]

        for homeConsumption in records {
            aggregateConsumption(
                from: homeConsumption,
                into: &consumptionsByDate,
                within: timePeriod,
                aggregation: aggregation
            )

            for (date, components) in homeConsumption.absoluteCost(
                for: aggregation,
                in: timePeriod
            )
            where date >= timePeriod.start && date <= timePeriod.end {
                for (label, cost) in components {
                    costsByDate[date, default: [:]][label] =
                        (costsByDate[date, default: [:]][label] ?? .zero) + cost
                }
            }
        }

        let dates = Set(consumptionsByDate.keys).union(costsByDate.keys).sorted()
        return dates.map { date in
            HomeConsumptionChartData(
                date: date,
                consumption: Measurement(value: consumptionsByDate[date] ?? 0, unit: .kilowattHours),
                costComponents: costsByDate[date] ?? [:]
            )
        }
    }

    private func aggregateConsumption(
        from homeConsumption: HomeConsumption,
        into result: inout [Date: Double],
        within timePeriod: (start: Date, end: Date),
        aggregation: HomeConsumption.Aggregation
    ) {
        guard let consumptions = homeConsumption.consumptions else { return }
        let calendar = Calendar.current

        for (start, value) in consumptions.consumptionsKWh {
            guard let end = periodEnd(for: consumptions.granularity, start: start, calendar: calendar) else { continue }
            let clippedStart = max(start, max(homeConsumption.validFrom, timePeriod.start))
            let clippedEnd = min(end, min(homeConsumption.validUntil, timePeriod.end))
            guard clippedEnd > clippedStart else { continue }

            let periodDuration = end.timeIntervalSince(start)
            let clippedValue = value * clippedEnd.timeIntervalSince(clippedStart) / periodDuration
            let bucket = bucketStart(for: clippedStart, aggregation: aggregation, calendar: calendar)
            result[bucket, default: 0] += clippedValue
        }
    }

    private func periodEnd(
        for granularity: PowerConsumptionGranularity,
        start: Date,
        calendar: Calendar
    ) -> Date? {
        switch granularity {
        case .monthly:
            return calendar.date(byAdding: .month, value: 1, to: start)
        case .quarterly:
            return calendar.date(byAdding: .minute, value: 15, to: start)
        case .hourly:
            return calendar.date(byAdding: .hour, value: 1, to: start)
        case .other:
            return nil
        }
    }

    private func bucketStart(
        for date: Date,
        aggregation: HomeConsumption.Aggregation,
        calendar: Calendar
    ) -> Date {
        switch aggregation {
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
