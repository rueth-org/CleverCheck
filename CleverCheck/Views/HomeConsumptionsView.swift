//
//  ContentView.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 22/11/2025.
//

import SwiftUI
import SwiftData

struct HomeConsumptionsView: View {
    enum NavigationDestination: Hashable {
        case NewConsumption(location: Location?)
        case EditConsumption(homeConsumption: HomeConsumption)
    }
    
    @Environment(\.modelContext) private var modelContext
    @Binding var navigationPath: NavigationPath
    @Binding var selectedLocation: Location?
    
    @State private var timeBox: TimeBox
    
    @Query(filter: #Predicate<Location> { location in
        location.isArchived == false
    }, sort: \Location.name) private var locations: [Location]
    
    @Query(sort: [SortDescriptor(\HomeConsumption.validUntil), SortDescriptor(\HomeConsumption.name)]) private var homeConsumptions: [HomeConsumption]
    
    @State private var showingAlert: Bool = false
    @State private var activeAlert: SimpleAlert?
    
    private var homeConsumptionsInTimeBox: [HomeConsumption] {
        guard
            let start = timeBox.timePeriod?.start,
            let end = timeBox.timePeriod?.end
        else {
            return []
        }
        
        // Filter home consumptions for the selected location (if any) and time box
        let consumptionsToUpdate = homeConsumptions.filter { consumption in
            (selectedLocation == nil || consumption.associatedLocation == selectedLocation) &&
            consumption.validUntil >= start && consumption.validFrom <= end
        }
        
        return consumptionsToUpdate
    }
    
    var body: some View {
        VStack {
            Text(selectedLocation?.name ?? NSLocalizedString("All locations", comment: ""))
                .font(.headline)
            VStack {
                TimeBoxPicker(timeBox: timeBox)
                    .padding(.horizontal)
            }
            HomeConsumptionsList(navigationPath: $navigationPath, timeBox: timeBox, associatedLocation: selectedLocation)
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    // Update HomeConsumption.prices for all home consumptions in timeBox
                    Button(action: {
                        updateHomeConsumptionPrices()
                    }) {
                        Text("Update prices for all home consumptions")
                    }
                    
                    // Update HomeConsumption.consumptions for all home consumptions in timeBox
                    Button(action: {
                        updateHomeConsumptionConsumptions()
                    }) {
                        Text("Update consumptions for all home consumptions")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
            }
            ToolbarItem(placement: .principal) {
                Text("Home Consumptions")
            }
            // Filter menu
            ToolbarItemGroup(placement: .topBarTrailing) {
                // TODO: Sorting of months
                
                // Filter by location
                Menu {
                    MenuHomeSelector(selectedHome: $selectedLocation, allHomes: locations)
                } label: {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .foregroundColor(selectedLocation == nil ? .primary : .blue)
                }
                
                // Add home consumption (or location if none available)
                Button(action: locations.isEmpty ? addLocation : addHomeConsumption) {
                    Image(systemName: "plus")
                }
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
        selectedLocation: Binding<Location?>,
        timeBox: TimeBox
    ) {
        self._navigationPath = navigationPath
        self._selectedLocation = selectedLocation
        self._timeBox = State(initialValue: timeBox)
    }
    
    private func addHomeConsumption() {
        if locations.isEmpty {
            activeAlert = SimpleAlert(type: .warning(message: "Please add a location first"))
            showingAlert = true
        } else {
            navigationPath.append(NavigationDestination.NewConsumption(location: selectedLocation))
        }
    }
    
    private func addLocation() {
        navigationPath.append(LocationsView.NavigationDestination.NewLocation(location: selectedLocation))
    }
    
    private func updateHomeConsumptionPrices() {
        for homeConsumption in homeConsumptionsInTimeBox {
            Task {
                try? await homeConsumption.refreshPrices()
            }
        }
    }
    
    private func updateHomeConsumptionConsumptions() {
        for homeConsumption in homeConsumptionsInTimeBox {
            Task {
                try? await homeConsumption.refreshConsumptions()
            }
        }
    }
}
