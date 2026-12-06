//
//  HomeConsumptionEditor.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 30/11/2025.
//

import SwiftUI
import SwiftData

struct HomeConsumptionEditor: View {
    enum NavigationDestination: Hashable {
        case NewPriceElement(homeConsumption: HomeConsumption, energyUnitSymbol: String)
        case EditPriceElement(homeConsumption: HomeConsumption, priceElement: PriceElement, energyUnitSymbol: String)
    }
    
    static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()
    
    @Environment(\.modelContext) private var modelContext
    @Binding var navigationPath: NavigationPath
    @State private var homeConsumption: HomeConsumption?
    @State private var selectedLocation: Location?
    
    @State private var name: String = ""
    @State private var validFrom: Date = Date.now.startOfMonth
    @State private var validUntil: Date = Date.now.endOfMonth
    @State private var consumption: Measurement<UnitEnergy> = .init(value: 0.0, unit: .kilowattHours)
    @State private var consumptionType: HomeConsumption.ConsumptionType = .total
    @State private var defaultToEnteredConsumption: Bool = true
    @State private var comment: String = ""
    
    @State private var accessToken: String? = nil
    @State private var hasSavedRefreshToken: Bool = false

    @State private var showingChargingSessionPicker: Bool = false
    @State private var showingRefundedChargingSessionPicker: Bool = false
    @State private var showingConsumptionConfig: Bool = false
    
    @State private var showingAlert: Bool = false
    @State private var activeAlert: SimpleAlert?
    
    @Query(sort: \Location.name) private var locations: [Location]
    
    private var editorTitle: String {
        homeConsumption == nil ? NSLocalizedString("New Home Consumption", comment: "") : NSLocalizedString("Edit Home Consumption", comment: "")
    }
    
    private var energyUnitSymbol: String {
        homeConsumption?.consumption.unit.symbol ?? UserSettings.shared.energyUnit.symbol
    }
    
    private var dataFromRelatedSessions: (consumption: Measurement<UnitEnergy>, directCost: Cost, estimatedRealCost: Cost) {
        homeConsumption?.dataFromRelatedChargingSessions ?? (.init(value: 0.0, unit: UserSettings.shared.energyUnit), .init(amount: 0.0), .init(amount: 0.0))
    }
    
    private var dataFromRelatedRefundedSessions: (consumption: Measurement<UnitEnergy>, directCost: Cost, estimatedRealCost: Cost) {
        homeConsumption?.dataFromRelatedRefundedChargingSessions ?? (.init(value: 0.0, unit: UserSettings.shared.energyUnit), .init(amount: 0.0), .init(amount: 0.0))
    }
    
    private var elOverblikIsConfigured: Bool {
        hasSavedRefreshToken
    }
    
    var body: some View {
        let dataFromRelatedSessions = self.dataFromRelatedSessions
        let dataFromRelatedRefundedSessions = self.dataFromRelatedRefundedSessions
        Form {
            TextField("Name", text: $name)
            Picker("Type", selection: $consumptionType) {
                ForEach(HomeConsumption.ConsumptionType.allCases, id: \.self) { type in
                    Text(type.description).tag(type)
                }
            }
            DatePicker("Valid from", selection: $validFrom, displayedComponents: .date)
            DatePicker("Valid until", selection: $validUntil, displayedComponents: .date)
            Picker("Location", selection: $selectedLocation) {
                Text("- none -").tag(nil as Location?)
                ForEach(locations, id: \.id) { location in
                    Text(location.name).tag(location as Location?)
                }
            }
            HStack {
                Text("Consumption")
                TextField("", value: $consumption.value, format: .number)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                Text(consumption.unit.symbol)
            }
            VStack {
                Toggle("Default to entered consumption", isOn: $defaultToEnteredConsumption)
                Text("If enabled, the entered consumption will be used for calculation if 'Use related consumption' is enabled in the settings and no related consumptions are found.").font(.caption).italic()
            }
            
            Section(header: Text("Real-time consumption")) {
                // Connect to ElOverblik and get the data from the API
                HStack {
                    Button("Update consumption") {
                        Task {
                            if accessToken == nil || accessToken?.isEmpty == true {
                                await setAccessToken()
                            }
                            await updateConsumptionFromElOverblik()
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(elOverblikIsConfigured ? .blue : .gray)
                    .disabled(!elOverblikIsConfigured)
                    
                    Spacer()
                    
                    Button {
                        showingConsumptionConfig = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.blue)
                    .sheet(isPresented: $showingConsumptionConfig) {
                        if let homeConsumption {
                            ElOverblikConfigurator(
                                homeConsumption: homeConsumption,
                                accessToken: $accessToken
                            )
                        } else {
                            Text("Please save your changes before selecting a charging session.")
                                .italic()
                                .padding()
                        }
                    }
                }
            }
            
            // Related directly linked charging sessions
            HStack {
                Text("\(homeConsumption?.chargingSessions?.count ?? 0) related charging sessions: \(dataFromRelatedSessions.consumption.formatted())")
                Spacer()
                if homeConsumption != nil {
                    Button {
                        showingChargingSessionPicker = true
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .sheet(isPresented: $showingChargingSessionPicker) {
                        if let homeConsumption {
                            ChargingSessionPicker(isShowing: $showingChargingSessionPicker, homeConsumption: homeConsumption, showRefundedSessions: false)
                        } else {
                            Text("Please save your changes before selecting a charging session.")
                                .italic()
                                .padding()
                        }
                    }
                }
            }
            
            // Related charging sessions, where this home consumption is being refunded
            HStack {
                Text("\(homeConsumption?.refundedChargingSessions?.count ?? 0) related refunded charging sessions: \(dataFromRelatedRefundedSessions.consumption.formatted())")
                Spacer()
                if homeConsumption != nil {
                    Button(action: {
                        showingRefundedChargingSessionPicker = true
                    }) {
                        Image(systemName: "chevron.right")
                    }
                    .sheet(isPresented: $showingRefundedChargingSessionPicker) {
                        if let homeConsumption {
                            ChargingSessionPicker(isShowing: $showingRefundedChargingSessionPicker, homeConsumption: homeConsumption, showRefundedSessions: true)
                        } else {
                            Text("Please save your changes before selecting a charging session.")
                                .italic()
                                .padding()
                        }
                    }
                }
            }
            
            HStack {
                Text("Home consumption")
                Spacer()
                let homeConsumption = consumption - dataFromRelatedSessions.consumption - dataFromRelatedRefundedSessions.consumption
                Text(homeConsumption.formatted())
            }
            
            // Comments
            TextField("Comments", text: $comment, axis: .vertical)
                .lineLimit(3)
            
            Section(header: Text("Results")) {
                let totalCost = homeConsumption?.totalCost(
                    includingVAT: UserSettings.shared.displayGrossPrices,
                    useRelatedConsumptions: UserSettings.shared.useRelatedConsumptions,
                    reduceTotalBy: nil,
                    valueSource: UserSettings.shared.useCalculatedValues ? .calculated : .invoice
                )
                HStack {
                    Text("Home cost")
                    Spacer()
                    Text(totalCost?.home.formatted() ?? "-")
                        .multilineTextAlignment(.trailing)
                }
                HStack {
                    Text("Charging cost")
                    Spacer()
                    Text(totalCost?.charging.formatted() ?? "-")
                        .multilineTextAlignment(.trailing)
                }
                if dataFromRelatedSessions.directCost.amount != 0.0 {
                    HStack {
                        Text("Direct cost from related charging sessions")
                        Spacer()
                        Text(dataFromRelatedSessions.directCost.formatted())
                            .multilineTextAlignment(.trailing)
                    }
                }
                if dataFromRelatedSessions.estimatedRealCost.amount != 0.0 {
                    HStack {
                        Text("Estimated real cost from related charging sessions")
                        Spacer()
                        Text(dataFromRelatedSessions.estimatedRealCost.formatted())
                            .multilineTextAlignment(.trailing)
                    }
                }
                if dataFromRelatedRefundedSessions.directCost.amount != 0.0 {
                    HStack {
                        Text("Direct cost from refunded charging sessions")
                        Spacer()
                        Text(dataFromRelatedRefundedSessions.directCost.formatted())
                            .multilineTextAlignment(.trailing)
                    }
                }
                if dataFromRelatedRefundedSessions.estimatedRealCost.amount != 0.0 {
                    HStack {
                        Text("Estimated real cost from refunded charging sessions")
                        Spacer()
                        Text(dataFromRelatedRefundedSessions.estimatedRealCost.formatted())
                            .multilineTextAlignment(.trailing)
                    }
                }
            }
            
            Section(header: Text("Price Elements")) {
                if let homeConsumption {
                    // Add new price element
                    Button("Add", systemImage: "plus.circle") {
                        navigationPath.append(NavigationDestination.NewPriceElement(homeConsumption: homeConsumption, energyUnitSymbol: energyUnitSymbol))
                    }
                } else {
                    Text("Please save your changes before adding price elements.")
                        .italic()
                    Button("Save now", systemImage: "checkmark.circle") {
                        withAnimation {
                            save(andExit: false)
                        }
                    }
                }
                
                // The existing price elements
                if let homeConsumption {
                    ForEach(homeConsumption.priceElements ?? [], id: \.id) { priceElement in
                        NavigationLink(value: NavigationDestination.EditPriceElement(
                            homeConsumption: homeConsumption,
                            priceElement: priceElement,
                            energyUnitSymbol: energyUnitSymbol
                        )) {
                            HStack {
                                Text(priceElement.label)
                                Spacer()
                                Text(priceElement.amountDescription)
                                Text(priceElement.netGrossDescription)
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                delete(for: priceElement)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            
            if let homeConsumption {
                Button("Delete home consumption", systemImage: "trash", role: .destructive) {
                    activeAlert = SimpleAlert(
                        type: .warning(message: "This will delete the home consumption including all related price elements. Are you sure?"),
                        customButtons: [
                            SimpleAlertButton(title: NSLocalizedString("Cancel", comment: ""), role: .cancel) { },
                            SimpleAlertButton(title: NSLocalizedString("Delete", comment: ""), role: .destructive) {
                                delete(homeConsumption)
                            }
                        ]
                    )
                    showingAlert = true
                }
            }
        }
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(editorTitle)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    withAnimation {
                        save(andExit: true)
                    }
                }
            }
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", role: .cancel) {
                    cancelAndExit()
                }
            }
        }
        .onAppear {
            hasSavedRefreshToken = CredentialsStore.read(account: UserSettings.shared.elOverblikRefreshTokenAccount) != nil
            if let homeConsumption {
                self.name = homeConsumption.name
                self.validFrom = homeConsumption.validFrom
                self.validUntil = homeConsumption.validUntil
                self.consumption = homeConsumption.consumption
                self.consumptionType = homeConsumption.consumptionType
                self.selectedLocation = homeConsumption.associatedLocation
                self.defaultToEnteredConsumption = homeConsumption.defaultToEnteredConsumption
                self.comment = homeConsumption.comment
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
        homeConsumption: HomeConsumption? = nil,
        selectedLocation: Location? = nil
    ) {
        self._navigationPath = navigationPath
        self._homeConsumption = State(initialValue: homeConsumption)
        self._selectedLocation = State(initialValue: selectedLocation)
    }
    
    private func delete(for priceElement: PriceElement) {
        // Delete it from the context
        withAnimation {
            modelContext.delete(priceElement)
        }
        try? modelContext.save()
    }
    
    private func cancelAndExit() {
        navigationPath.removeLast()
    }
    
    private func save(andExit: Bool) {
        // Check for valid name
        let name = self.name.trimmingCharacters(in: .whitespaces)
        if name.isEmpty {
            activeAlert = SimpleAlert(type: .error(message: "Name is required."))
            showingAlert = true
            return
        }
        
        // Check dates
        if self.validFrom >= self.validUntil {
            activeAlert = SimpleAlert(type: .error(message: "'Valid from' date must be before 'valid until' date."))
            showingAlert = true
            return
        }
        
        let savedHomeConsumption: HomeConsumption
        if let homeConsumption {
            // Updating an existing home consumption
            homeConsumption.name = name
            homeConsumption.validFrom = self.validFrom.startOfDay
            homeConsumption.validUntil = self.validUntil.endOfDay
            homeConsumption.consumption = self.consumption
            homeConsumption.consumptionType = self.consumptionType
            homeConsumption.associatedLocation = self.selectedLocation
            homeConsumption.defaultToEnteredConsumption = self.defaultToEnteredConsumption
            homeConsumption.comment = self.comment
            savedHomeConsumption = homeConsumption
        } else {
            // Create new home consumption
            let newHomeConsumption = HomeConsumption(
                name: name,
                validFrom: self.validFrom.startOfDay,
                validUntil: self.validUntil.endOfDay,
                consumption: self.consumption,
                consumptionType: self.consumptionType
            )
            newHomeConsumption.associatedLocation = self.selectedLocation
            newHomeConsumption.defaultToEnteredConsumption = self.defaultToEnteredConsumption
            newHomeConsumption.comment = self.comment
            
            modelContext.insert(newHomeConsumption)
            self.homeConsumption = newHomeConsumption
            savedHomeConsumption = newHomeConsumption
        }
        
        do {
            try modelContext.save()
        } catch {
            activeAlert = SimpleAlert(type: .error(message: LocalizedStringKey(error.localizedDescription)))
            showingAlert = true
            return
        }
        
        // Refresh configured external data without delaying the save or navigation.
        Task { @MainActor in
            await refreshExternalData(for: savedHomeConsumption)
        }
        
        if andExit {
            navigationPath.removeLast()
        }
    }

    @MainActor
    private func refreshExternalData(for homeConsumption: HomeConsumption) async {
        await refreshPrices(for: homeConsumption)
        await refreshConsumptions(for: homeConsumption)
    }

    @MainActor
    private func refreshPrices(for homeConsumption: HomeConsumption) async {
        guard
            let location = homeConsumption.associatedLocation,
            let serviceName = location.powerPriceServiceName,
            let serviceType = PowerPriceDataService.shared.findProviderType(named: serviceName)
        else {
            return
        }
        
        var prices = homeConsumption.prices ?? HomeConsumption.PowerPrices(
            currency: UserSettings.shared.currencyIdentifier,
            includingVAT: serviceType.includingVAT,
            granularity: serviceType.granularity,
            fixedPrices: [:],
            variablePrices: [:]
        )
        
        do {
            try await prices.updatePrices(
                for: homeConsumption,
                resolutionMinutes: serviceType.granularity.resolutionMinutes
            )
            homeConsumption.prices = prices
            try modelContext.save()
        } catch {
            debugPrint("Failed to update prices for '\(homeConsumption.name)': \(error.localizedDescription)")
        }
    }

    @MainActor
    private func refreshConsumptions(for homeConsumption: HomeConsumption) async {
        guard
            homeConsumption.consumptions != nil,
            let refreshToken = CredentialsStore.read(account: UserSettings.shared.elOverblikRefreshTokenAccount),
            !refreshToken.isEmpty
        else {
            return
        }
        
        do {
            let accessToken = try await ElOverblikAPIClient.shared.accessToken(refreshToken: refreshToken)
            guard let granularity = homeConsumption.consumptions?.granularity else {
                return
            }
            try await homeConsumption.updateConsumptions(
                accessToken: accessToken,
                granularity: granularity,
                mergePolicy: .replaceInRange
            )
            try modelContext.save()
        } catch {
            debugPrint("Failed to update consumptions for '\(homeConsumption.name)': \(error.localizedDescription)")
        }
    }
    
    private func delete(_ homeConsumption: HomeConsumption) {
        navigationPath.removeLast()
        modelContext.delete(homeConsumption)
        try? modelContext.save()
    }
    
    private func setAccessToken() async {
        guard homeConsumption != nil else {
            activeAlert = SimpleAlert(type: .error(message: "Please save your changes before connecting to ElOverblik."))
            showingAlert = true
            return
        }
        
        guard let elOverblikAPIRefreshToken = CredentialsStore.read(account: UserSettings.shared.elOverblikRefreshTokenAccount), !elOverblikAPIRefreshToken.isEmpty else {
            activeAlert = SimpleAlert(type: .error(message: "No ElOverblik refresh token found."))
            showingAlert = true
            return
        }

        do {
            accessToken = try await ElOverblikAPIClient.shared.accessToken(refreshToken: elOverblikAPIRefreshToken)
        } catch {
            activeAlert = SimpleAlert(type: .error(message: LocalizedStringKey(error.localizedDescription)))
            showingAlert = true
            return
        }
    }

    private func updateConsumptionFromElOverblik() async {
        guard let homeConsumption else {
            activeAlert = SimpleAlert(type: .error(message: "Please save your changes before updating consumption."))
            showingAlert = true
            return
        }

        guard let token = accessToken, !token.isEmpty else {
            activeAlert = SimpleAlert(type: .error(message: "No ElOverblik access token found. Please connect first."))
            showingAlert = true
            return
        }
        
        guard let granularity = homeConsumption.consumptions?.granularity else {
            activeAlert = SimpleAlert(type: .error(message: "No granularity found for this home consumption."))
            showingAlert = true
            return
        }
        
        do {
            try await homeConsumption.updateConsumptions(
                accessToken: token,
                granularity: granularity,
                mergePolicy: .appendIfMissing
            )
            
            // Save
            try? modelContext.save()
        } catch {
            activeAlert = SimpleAlert(type: .error(message: LocalizedStringKey(error.localizedDescription)))
            showingAlert = true
        }
    }
}
