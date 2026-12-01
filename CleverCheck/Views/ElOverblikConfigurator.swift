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
    let apiClient = ElOverblikAPIClient.shared

    @State private var refreshTokenInput: String = ""
    @State private var selectedMeteringPointID: String? = nil
    @State private var meteringPoints: [ElOverblikAPIClient.MeteringPointDTO] = []

    @State private var isSavingToken = false
    @State private var isLoadingMeteringPoints = false
    @State private var isSavingMeteringPoint = false

    @State private var errorMessage: String?
    @State private var successMessage: String?

    var hasSavedToken: Bool {
        !(homeConsumption.elOverblikAPIRefreshToken?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    var body: some View {
        Form {
            Section("ElOverblik Refresh Token") {
                SecureField("Paste refresh token", text: $refreshTokenInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                
                Button(hasSavedToken ? "Replace token" : "Save token") {
                    Task { await saveRefreshToken() }
                }
                .disabled(refreshTokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSavingToken)

                if hasSavedToken {
                    Text("Token saved")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if hasSavedToken {
                Section("Metering Point") {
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
            refreshTokenInput = homeConsumption.elOverblikAPIRefreshToken ?? ""
            selectedMeteringPointID = homeConsumption.consumptions?.meteringPointID

            // Auto-load metering points when we already have both:
            // - a saved refresh token
            // - a previously saved metering point ID
            let hasRefresh = !(homeConsumption.elOverblikAPIRefreshToken?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty ?? true)
            let hasSavedMeteringPoint = !(homeConsumption.consumptions?.meteringPointID
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty ?? true)

            if hasRefresh && hasSavedMeteringPoint {
                Task { await loadMeteringPoints(preferredMeteringPointID: homeConsumption.consumptions?.meteringPointID) }
            }
        }
    }

    private func saveRefreshToken() async {
        isSavingToken = true
        defer { isSavingToken = false }

        errorMessage = nil
        successMessage = nil

        let token = refreshTokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            errorMessage = NSLocalizedString("Refresh token cannot be empty.", comment: "")
            return
        }

        homeConsumption.elOverblikAPIRefreshToken = token

        do {
            try modelContext.save()
            successMessage = NSLocalizedString("Refresh token saved.", comment: "")
        } catch {
            errorMessage = "\(NSLocalizedString("Failed to save token:", comment: "")) \(error.localizedDescription)"
        }
    }

    private func loadMeteringPoints(preferredMeteringPointID: String? = nil) async {
        isLoadingMeteringPoints = true
        defer { isLoadingMeteringPoints = false }

        errorMessage = nil
        successMessage = nil

        guard let refresh = homeConsumption.elOverblikAPIRefreshToken, !refresh.isEmpty else {
            errorMessage = NSLocalizedString("Save a refresh token first.", comment: "")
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

        // If consumptions does not exist yet, create a default container.
        if homeConsumption.consumptions == nil {
            homeConsumption.consumptions = HomeConsumption.PowerConsumptions(
                meteringPointID: selectedMeteringPointID,
                granularity: .hour, // adjust if your enum differs
                consumptionsKWh: [:]
            )
        } else {
            homeConsumption.consumptions?.meteringPointID = selectedMeteringPointID
        }

        do {
            try modelContext.save()
            successMessage = NSLocalizedString("Metering point saved.", comment: "")
        } catch {
            errorMessage = "\(NSLocalizedString("Failed to save metering point:", comment: "")) \(error.localizedDescription)"
        }
    }
}
