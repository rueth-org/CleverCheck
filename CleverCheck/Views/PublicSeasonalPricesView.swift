import SwiftUI

struct PublicSeasonalPricesView: View {
    @State private var groups: [PublicSeasonalPriceGroup] = []
    @State private var selectedCountryCode: String?
    @State private var selectedGroupID: Int?
    @State private var prices: [PublicSeasonalPrice] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    private var countryCodes: [String] {
        Array(Set(groups.map(\.countryCode))).sorted()
    }

    private var filteredGroups: [PublicSeasonalPriceGroup] {
        guard let selectedCountryCode else { return groups }
        return groups.filter { $0.countryCode == selectedCountryCode }
    }

    var body: some View {
        Form {
            Picker("Country", selection: $selectedCountryCode) {
                Text("All countries").tag(nil as String?)
                ForEach(countryCodes, id: \.self) { countryCode in
                    Text(countryCode).tag(countryCode as String?)
                }
            }

            Picker("Group", selection: $selectedGroupID) {
                Text("Select a group").tag(nil as Int?)
                ForEach(filteredGroups) { group in
                    Text(group.name).tag(group.id as Int?)
                }
            }

            if isLoading {
                ProgressView()
            } else if selectedGroupID != nil && prices.isEmpty {
                Text("No public seasonal prices found for this group.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(prices, id: \.self) { price in
                    priceRow(price)
                }
            }
        }
        .navigationTitle("Public Seasonal Prices")
        .task {
            await loadGroups()
        }
        .onChange(of: selectedCountryCode) { _, _ in
            updateSelectedGroup()
        }
        .onChange(of: selectedGroupID) { _, _ in
            Task {
                await loadPrices()
            }
        }
        .alert("Could not load public seasonal prices", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {
                errorMessage = nil
            }
        } message: {
            Text(errorMessage ?? "Unknown error")
        }
    }

    @ViewBuilder
    private func priceRow(_ price: PublicSeasonalPrice) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(price.name)
                .font(.headline)
            Text("\(price.startDate, format: UserSettings.shared.displayDateFormat) - \(price.endDate, format: UserSettings.shared.displayDateFormat)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(price.includingVAT ? "Including VAT" : "Excluding VAT")
                .font(.caption)
                .foregroundStyle(.secondary)

            ForEach(price.prices.keys.sorted(), id: \.self) { time in
                if let cost = price.prices[time] {
                    HStack {
                        Text("\(Int(time), specifier: "%02d"):\(Int((time - Double(Int(time))) * 60), specifier: "%02d")")
                        Spacer()
                        Text(cost.formatted())
                    }
                    .font(.caption)
                }
            }
        }
        .padding(.vertical, 4)
    }

    @MainActor
    private func loadGroups() async {
        isLoading = true
        defer { isLoading = false }

        do {
            groups = try await PowerPriceDataService.shared.seasonalPriceGroups()
                .sorted { $0.name == $1.name ? $0.countryCode < $1.countryCode : $0.name < $1.name }
            updateSelectedGroup()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func updateSelectedGroup() {
        if let selectedGroupID, filteredGroups.contains(where: { $0.id == selectedGroupID }) {
            return
        }
        selectedGroupID = filteredGroups.first?.id
    }

    @MainActor
    private func loadPrices() async {
        guard let selectedGroupID,
              let group = groups.first(where: { $0.id == selectedGroupID }) else {
            prices = []
            return
        }

        isLoading = true
        defer { isLoading = false }

        do {
            prices = try await PowerPriceDataService.shared.seasonalPrices(for: group, at: Date())
                .sorted { $0.startDate < $1.startDate }
        } catch {
            prices = []
            errorMessage = error.localizedDescription
        }
    }
}
