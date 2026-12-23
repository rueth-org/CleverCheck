//
//  ElOverblikConfigurator.swift
//  CleverCheck
//
//  Created by Ulrich Rüth on 01/12/2026.
//

import SwiftUI
import SwiftData

struct ElOverblikConfigurator: View {
    @Environment(\.modelContext) private var modelContext

    let homeConsumption: HomeConsumption
    @Binding var accessToken: String?
    let apiClient = ElOverblik.shared

    @State private var selectedMeteringPointID: String? = nil
    @State private var meteringPoints: [ElOverblik.MeteringPointDTO] = []

    @State private var isLoadingMeteringPoints = false
    @State private var isSavingMeteringPoint = false
    @State private var hasSavedRefreshToken = false

    @State private var errorMessage: String?
    @State private var successMessage: String?

    var body: some View {
        Form {
            Section("Metering Point") {
                if hasSavedRefreshToken {
                    Button("Load metering points") {
                        Task { await loadMeteringPoints() }
                    }
                    .disabled(isLoadingMeteringPoints)

                    if isLoadingMeteringPoints {
                        ProgressView("Loading…")
                    }

                    if !meteringPoints.isEmpty {
                        Picker("Metering Point", selection: $selectedMeteringPointID) {
                            Text("- Select -").tag(nil as String?)
                            ForEach(meteringPoints, id: \.meteringPointId) { point in
                                Text("\(point.readableDescription)").tag(point.meteringPointId as String?)
                            }
                        }

                        Button("Save metering point") {
                            saveSelectedMeteringPoint()
                        }
                        .disabled(selectedMeteringPointID?.isEmpty ?? true || isSavingMeteringPoint)
                    } else if !isLoadingMeteringPoints {
                        Text("No metering points loaded yet.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Set your ElOverblik refresh token in Settings before selecting a metering point.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if let errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }

            if let successMessage {
                Section {
                    Text(successMessage).foregroundStyle(.green)
                }
            }
        }
        .onAppear {
            hasSavedRefreshToken = CredentialsStore.read(account: ElOverblik.shared.refreshTokenAccount) != nil
            selectedMeteringPointID = homeConsumption.consumptions?.meteringPointID

            // Auto-load metering points when we already have both:
            // - a saved refresh token
            // - a previously saved metering point ID
            let hasSavedMeteringPoint = !(homeConsumption.consumptions?.meteringPointID
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty ?? true)

            if hasSavedRefreshToken && hasSavedMeteringPoint {
                Task { await loadMeteringPoints(preferredMeteringPointID: homeConsumption.consumptions?.meteringPointID) }
            }
        }
    }

    private func loadMeteringPoints(preferredMeteringPointID: String? = nil) async {
        isLoadingMeteringPoints = true
        defer { isLoadingMeteringPoints = false }

        errorMessage = nil
        successMessage = nil

        guard let refresh = CredentialsStore.read(account: ElOverblik.shared.refreshTokenAccount), !refresh.isEmpty else {
            errorMessage = NSLocalizedString("Set your ElOverblik refresh token in Settings first.", comment: "")
            return
        }

        do {
            if accessToken == nil {
                accessToken = try await apiClient.accessToken(refreshToken: refresh)
            }

            let points = try await apiClient.meteringPoints(accessToken: accessToken!)
            meteringPoints = points

            let availableIDs = Set(points.map(\.meteringPointId))

            // Priority:
            // 1) preferred ID (from persisted model)
            // 2) current selection if still valid
            // 3) first returned point
            if let preferredMeteringPointID,
               !preferredMeteringPointID.isEmpty,
               availableIDs.contains(preferredMeteringPointID) {
                selectedMeteringPointID = preferredMeteringPointID
            } else if let selectedMeteringPointID,
                      !selectedMeteringPointID.isEmpty,
                      availableIDs.contains(selectedMeteringPointID) {
                // keep current selection
            } else {
                selectedMeteringPointID = points.first?.meteringPointId
            }

            successMessage = points.isEmpty ? NSLocalizedString("No metering points found.", comment: "") : NSLocalizedString("Metering points loaded.", comment: "")
        } catch {
            errorMessage = "\(NSLocalizedString("Failed to load metering points:", comment: "")) \(error.localizedDescription)"
        }
    }

    private func saveSelectedMeteringPoint() {
        isSavingMeteringPoint = true
        defer { isSavingMeteringPoint = false }

        errorMessage = nil
        successMessage = nil

        guard let selectedMeteringPointID = selectedMeteringPointID, !selectedMeteringPointID.isEmpty else {
            errorMessage = NSLocalizedString("Select a metering point first.", comment: "")
            return
        }
        
        // Determine granularity for the selected metering point
        guard let meteringPointGranularity = meteringPoints.first(where: { $0.meteringPointId == selectedMeteringPointID })?.meterReadingOccurrence else {
            errorMessage = NSLocalizedString("Could not determine granularity for the selected metering point.", comment: "")
            return
        }
        guard let granularity = PowerDataGranularity(elOverblikSymbol: meteringPointGranularity) else {
            errorMessage = NSLocalizedString("Invalid granularity for the selected metering point: \(meteringPointGranularity)", comment: "")
            return
        }
        guard let timeZone = TimeZone(identifier: ElOverblik.timeZone) else {
            errorMessage = NSLocalizedString("Invalid timezone for the selected metering point: \(ElOverblik.timeZone)", comment: "")
            return
        }

        // If consumptions does not exist yet, create a default container. If consumptions already exists, but the metering point ID or granularity has changed, the data might be invalid and we need to replace them with a new one.
        if homeConsumption.consumptions == nil || (homeConsumption.consumptions?.meteringPointID != selectedMeteringPointID && homeConsumption.consumptions?.granularity != granularity) {
            homeConsumption.consumptions = HomeConsumption.PowerConsumptions(
                serviceName: ElOverblik.classString(),
                meteringPointID: selectedMeteringPointID,
                granularity: granularity,
                timeZone: timeZone,
                consumptionsKWh: [:]
            )
        }

        do {
            try modelContext.save()
            successMessage = NSLocalizedString("Metering point saved.", comment: "")
        } catch {
            errorMessage = "\(NSLocalizedString("Failed to save metering point:", comment: "")) \(error.localizedDescription)"
        }
    }
}
