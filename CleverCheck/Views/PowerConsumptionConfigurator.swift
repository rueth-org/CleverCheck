//
//  PowerConsumptionConfigurator.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 23/12/2026.
//

import SwiftUI

struct PowerConsumptionConfigurator: View {
    let location: Location

    var body: some View {
        Group {
            if let serviceName = location.powerConsumptionServiceName {
                switch serviceName {
                case ElOverblik.classString(), ElOverblik().name:
                    ElOverblikConfigurator(location: location)
                default:
                    ContentUnavailableView(
                        "Unsupported service",
                        systemImage: "exclamationmark.triangle",
                        description: Text(serviceName)
                    )
                }
            } else {
                ContentUnavailableView(
                    "No service selected",
                    systemImage: "bolt.slash",
                    description: Text("Select a power consumption service for this location first.")
                )
            }
        }
        .navigationTitle("Power Consumption")
    }
}
