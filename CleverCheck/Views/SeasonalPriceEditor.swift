//
//  SeasonalPriceView.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 11/10/2026.
//

import SwiftUI
import SwiftData

struct SeasonalPriceEditor: View {
    @Environment(\.modelContext) private var modelContext
    @Binding var navigationPath: NavigationPath
    let seasonalPrice: SeasonalPrice?
    let homeConsumption: HomeConsumption?
    
    @State var name: String = ""
    @State var group: SeasonalPriceGroup? = nil
    @State var startDate: Date = Calendar.current.date(from: Calendar.current.dateComponents([.year], from: Date())) ?? Date()
    @State var endDate: Date = Calendar.current.date(byAdding: DateComponents(year: 1, day: -1), to: Calendar.current.date(from: Calendar.current.dateComponents([.year], from: Date())) ?? Date()) ?? Date()
    @State var includingVAT: Bool = false
    @State var prices: Dictionary<Double, Cost> = [0.0: Cost(amount: 0.0)]
    
    @State private var showingAlert: Bool = false
    @State private var activeAlert: SimpleAlert?
    
    @State private var editedTime: Double? = nil
    @State private var editingHour: Int? = nil
    @State private var editingMinute: Int? = nil
    @State private var showingPublicSeasonalPricePicker = false
    @State private var selectedPublicSeasonalPrice: PublicSeasonalPrice?
    
    @Query var seasonalPriceGroups: [SeasonalPriceGroup]
    
    private var isNewSeasonalPrice: Bool {
        seasonalPrice == nil
    }

    private struct PublicSeasonalPricePicker: View {
        @Environment(\.dismiss) private var dismiss

        let homeConsumption: HomeConsumption?
        let onSelect: (PublicSeasonalPrice) -> Void

        @State private var prices: [PublicSeasonalPrice] = []
        @State private var filterByValidity = true
        @State private var isLoading = false
        @State private var errorMessage: String?

        private var filteredPrices: [PublicSeasonalPrice] {
            guard filterByValidity,
                  let homeConsumption
            else {
                return prices
            }

            return prices.filter {
                $0.endDate >= homeConsumption.validFrom &&
                $0.startDate <= homeConsumption.validUntil
            }
        }

        var body: some View {
            NavigationStack {
                List {
                    if homeConsumption != nil {
                        Toggle("Only show prices valid for home consumption", isOn: $filterByValidity)
                    }

                    if isLoading {
                        ProgressView()
                    } else if filteredPrices.isEmpty {
                        Text("No public seasonal prices found.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(filteredPrices, id: \.self) { price in
                            Button {
                                onSelect(price)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(price.groupName) \(price.name)")
                                        .foregroundStyle(.primary)
                                    Text("\(price.startDate, format: UserSettings.shared.displayDateFormat) - \(price.endDate, format: UserSettings.shared.displayDateFormat)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .navigationTitle("Public Seasonal Prices")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            dismiss()
                        }
                    }
                }
                .task {
                    await loadPrices()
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
        }

        @MainActor
        private func loadPrices() async {
            isLoading = true
            defer { isLoading = false }

            do {
                let groups = try await PowerPriceDataService.shared.seasonalPriceGroups()
                var loadedPrices: [PublicSeasonalPrice] = []
                for group in groups {
                    loadedPrices.append(contentsOf: try await PowerPriceDataService.shared.seasonalPrices(for: group))
                }
                prices = loadedPrices.sorted { $0.startDate < $1.startDate }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
    
    private var editorTitle: String {
        seasonalPrice == nil ? NSLocalizedString("New Seasonal Price", comment: "") : NSLocalizedString("Edit Seasonal Price", comment: "")
    }
    
    var body: some View {
        Form {
            TextField("Name", text: $name)
            Picker("Group", selection: $group) {
                Text("- none -").tag(nil as SeasonalPriceGroup?)
                ForEach(seasonalPriceGroups, id: \.self) { group in
                    Text(group.name).tag(group)
                }
            }
            if homeConsumption != nil {
                Button("Select Public Seasonal Price") {
                    showingPublicSeasonalPricePicker = true
                }
                if let selectedPublicSeasonalPrice {
                    Text("Snapshot from \(selectedPublicSeasonalPrice.groupName) \(selectedPublicSeasonalPrice.name)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            DatePicker("Start date", selection: $startDate, displayedComponents: .date)
            DatePicker("End date", selection: $endDate, displayedComponents: .date)
            
            Toggle("Including VAT", isOn: $includingVAT)
            
            List {
                ForEach(prices.keys.sorted(), id: \.self) { time in
                    let cost = prices[time]!
                    HStack {
                        if editedTime == time {
                            HStack {
                                VStack {
                                    Text("\(editingHour ?? 0, specifier: "%02d")")
                                    Stepper("", value: Binding(
                                        get: { self.editingHour ?? 0 },
                                        set: { self.editingHour = $0 }
                                    ), in: 0...23).labelsHidden()
                                }
                                Text(":")
                                VStack {
                                    Text("\(editingMinute ?? 0, specifier: "%02d")")
                                    Stepper("", value: Binding(
                                        get: { self.editingMinute ?? 0 },
                                        set: { self.editingMinute = $0 }
                                    ), in: 0...45, step: 15).labelsHidden()
                                }
                                Spacer()
                                TextField("Cost", value: Binding(get: {
                                    cost.amount
                                }, set: { newValue in
                                    prices[time]?.amount = newValue
                                }), format: .number)
                                .keyboardType(.decimalPad)
                                .textFieldStyle(RoundedBorderTextFieldStyle())
                                .frame(width: 100)
                                Button {
                                    let newTime = Double(editingHour ?? 0) + Double(editingMinute ?? 0) / 60.0
                                    if newTime != time && prices[newTime] != nil {
                                        activeAlert = SimpleAlert(type: .error(message: "A price already exists at that time."))
                                        showingAlert = true
                                        return
                                    }
                                    withAnimation {
                                        let newCost = prices[time]!
                                        prices.removeValue(forKey: time)
                                        prices[newTime] = newCost
                                        editedTime = nil
                                        editingHour = nil
                                        editingMinute = nil
                                    }
                                } label: {
                                    Image(systemName: "checkmark.circle")
                                }
                                Button {
                                    withAnimation {
                                        // Cancel the edit
                                        editedTime = nil
                                        editingHour = nil
                                        editingMinute = nil
                                    }
                                } label: {
                                    Image(systemName: "xmark.circle")
                                }
                            }
                        } else {
                            let hour = Int(time)
                            let minute = Int((time - Double(hour)) * 60)
                            HStack {
                                Text("\(hour, specifier: "%02d"):\(minute, specifier: "%02d")")
                                Spacer()
                                Text(cost.formatted())
                            }
                            .onTapGesture {
                                editedTime = time
                                editingHour = hour
                                editingMinute = minute
                            }
                        }
                    }
                    .swipeActions(edge: .leading) {
                        if time + 1 <= 23.75 {
                            Button {
                                let newCost = Cost(amount: 0.0)
                                let newTime = time + 1
                                prices[newTime] = newCost
                                editedTime = newTime
                                editingHour = Int(newTime)
                                editingMinute = Int((newTime - Double(editingHour ?? 0)) * 60)
                            } label: {
                                Label("Add", systemImage: "plus")
                            }.tint(.green)
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        if canDelete(time) {
                            Button(role: .destructive) {
                                prices.removeValue(forKey: time)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        } else {
                            Button(role: .destructive) {
                                // no action
                            } label: {
                                Label("Cannot delete", systemImage: "trash")
                            }
                            .tint(.secondary)
                            .disabled(true)
                        }
                    }
                }
                Text("24:00")
            }
        }
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(editorTitle)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    saveAndExit()
                }
            }
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", role: .cancel) {
                    cancelAndExit()
                }
            }
        }
        .onAppear {
            if let seasonalPrice {
                // Edit the incoming seasonal price
                name = seasonalPrice.name
                group = seasonalPrice.group
                startDate = seasonalPrice.startDate
                endDate = seasonalPrice.endDate
                includingVAT = seasonalPrice.includingVAT
                prices = seasonalPrice.prices
            }
        }
        .sheet(isPresented: $showingPublicSeasonalPricePicker) {
            PublicSeasonalPricePicker(homeConsumption: homeConsumption) { publicPrice in
                selectedPublicSeasonalPrice = publicPrice
                name = publicPrice.name
                startDate = publicPrice.startDate
                endDate = publicPrice.endDate
                includingVAT = publicPrice.includingVAT
                prices = publicPrice.prices
                showingPublicSeasonalPricePicker = false
            }
        }
        .alert(
            activeAlert?.title() ?? "Notice",
            isPresented: $showingAlert,
            presenting: activeAlert
        ) { activeAlert in
            activeAlert.actionButtons()
        } message: { activeAlert in
            activeAlert.message()
        }
    }
    
    init(
        navigationPath: Binding<NavigationPath>,
        seasonalPrice: SeasonalPrice? = nil,
        homeConsumption: HomeConsumption? = nil
    ) {
        self._navigationPath = navigationPath
        self.seasonalPrice = seasonalPrice
        self.homeConsumption = homeConsumption
    }
    
    private func cancelAndExit() {
        navigationPath.removeLast()
    }
    
    private func saveAndExit() {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            activeAlert = SimpleAlert(type: .error(message: "Please enter a name for the seasonal price."))
            showingAlert = true
            return
        }
        if endDate < startDate {
            activeAlert = SimpleAlert(type: .error(message: "The end date must not be before the start date."))
            showingAlert = true
            return
        }
        if prices[0.0] == nil {
            activeAlert = SimpleAlert(type: .error(message: "A price at 00:00 is required."))
            showingAlert = true
            return
        }
        
        let groupToSave: SeasonalPriceGroup?
        if let selectedPublicSeasonalPrice {
            do {
                groupToSave = try selectedPublicSeasonalPrice.seasonalPriceGroup(context: modelContext)
            } catch {
                activeAlert = SimpleAlert(type: .error(message: "Could not create the seasonal price group."))
                showingAlert = true
                return
            }
        } else {
            groupToSave = group
        }

        if isNewSeasonalPrice {
            let newSeasonalPrice = SeasonalPrice(
                name: name,
                group: groupToSave,
                startDate: startDate,
                endDate: endDate,
                includingVAT: includingVAT
            )
            
            newSeasonalPrice.prices = prices
            
            // Insert into database
            modelContext.insert(newSeasonalPrice)
        } else {
            if let seasonalPrice {
                seasonalPrice.name = name
                seasonalPrice.group = groupToSave
                seasonalPrice.startDate = startDate
                seasonalPrice.endDate = endDate
                seasonalPrice.includingVAT = includingVAT
                seasonalPrice.prices = prices
            } else {
                activeAlert = SimpleAlert(type: .fatalError(message: "Could not find the seasonal price to edit."))
                showingAlert = true
                return
            }
        }
        
        do {
            try modelContext.save()
            navigationPath.removeLast()
        } catch {
            activeAlert = SimpleAlert(type: .error(message: "Could not save the seasonal price."))
            showingAlert = true
        }
    }
    
    private func canDelete(_ time: Double) -> Bool {
        if prices.count == 1 {
            return false
        }
        
        // Check that time is not 0:00
        let hour = Int(time)
        let minute = Int((time - Double(hour)) * 60)
        if hour == 0 && minute == 0 {
            return false
        }
        
        return true
    }
}
