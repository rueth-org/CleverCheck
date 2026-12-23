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

    let location: Location
    let apiClient = ElOverblik.shared

    @State private var accessToken: String?
    @State private var refreshTokenInput = ""
    @State private var selectedMeteringPointID: String?
    @State private var meteringPoints: [ElOverblik.MeteringPointDTO] = []

    @State private var isLoadingMeteringPoints = false
    @State private var isSavingMeteringPoint = false
    @State private var hasSavedRefreshToken = false

    @State private var errorMessage: String?
    @State private var successMessage: String?

    var body: some View {
        Form {
            Section("ElOverblik") {
                SecureField("Paste refresh token", text: $refreshTokenInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                Button(hasSavedRefreshToken ? "Replace token" : "Save token") {
                    saveRefreshToken()
                }
                .disabled(refreshTokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if hasSavedRefreshToken {
                    Button("Remove token", role: .destructive) {
                        clearRefreshToken()
                    }
                    Text("Token saved in iOS Keychain")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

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
                                Text(point.readableDescription).tag(point.meteringPointId as String?)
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
                    Text("Save your ElOverblik refresh token above before selecting a metering point.")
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
            loadRefreshToken()
            selectedMeteringPointID = location.powerConsumptionConfiguration?.meteringPointID

            if hasSavedRefreshToken, let selectedMeteringPointID, !selectedMeteringPointID.isEmpty {
                Task { await loadMeteringPoints(preferredMeteringPointID: selectedMeteringPointID) }
            }
        }
    }

    private func loadRefreshToken() {
        refreshTokenInput = CredentialsStore.read(account: apiClient.refreshTokenAccount) ?? ""
        hasSavedRefreshToken = !refreshTokenInput.isEmpty
    }

    private func saveRefreshToken() {
        let token = refreshTokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            errorMessage = NSLocalizedString("Refresh token cannot be empty.", comment: "")
            return
        }

        do {
            try CredentialsStore.save(token, account: apiClient.refreshTokenAccount)
            refreshTokenInput = token
            hasSavedRefreshToken = true
            accessToken = nil
            errorMessage = nil
            successMessage = NSLocalizedString("ElOverblik refresh token saved.", comment: "")
        } catch {
            errorMessage = "\(NSLocalizedString("Failed to save refresh token:", comment: "")) \(error.localizedDescription)"
        }
    }

    private func clearRefreshToken() {
        do {
            try CredentialsStore.clear(account: apiClient.refreshTokenAccount)
            refreshTokenInput = ""
            hasSavedRefreshToken = false
            accessToken = nil
            meteringPoints = []
            selectedMeteringPointID = nil
            errorMessage = nil
            successMessage = NSLocalizedString("ElOverblik refresh token removed.", comment: "")
        } catch {
            errorMessage = "\(NSLocalizedString("Failed to remove refresh token:", comment: "")) \(error.localizedDescription)"
        }
    }

    private func loadMeteringPoints(preferredMeteringPointID: String? = nil) async {
        isLoadingMeteringPoints = true
        defer { isLoadingMeteringPoints = false }

        errorMessage = nil
        successMessage = nil

        guard let refresh = CredentialsStore.read(account: apiClient.refreshTokenAccount), !refresh.isEmpty else {
            errorMessage = NSLocalizedString("Save your ElOverblik refresh token first.", comment: "")
            return
        }

        do {
            if accessToken == nil {
                accessToken = try await apiClient.accessToken(refreshToken: refresh)
            }
            guard let accessToken else {
                errorMessage = NSLocalizedString("Could not obtain an ElOverblik access token.", comment: "")
                return
            }

            let points = try await apiClient.meteringPoints(accessToken: accessToken)
            meteringPoints = points

            let availableIDs = Set(points.map(\.meteringPointId))
            if let preferredMeteringPointID,
               availableIDs.contains(preferredMeteringPointID) {
                selectedMeteringPointID = preferredMeteringPointID
            } else if let selectedMeteringPointID,
                      availableIDs.contains(selectedMeteringPointID) {
                self.selectedMeteringPointID = selectedMeteringPointID
            } else {
                selectedMeteringPointID = points.first?.meteringPointId
            }

            successMessage = points.isEmpty
                ? NSLocalizedString("No metering points found.", comment: "")
                : NSLocalizedString("Metering points loaded.", comment: "")
        } catch {
            errorMessage = "\(NSLocalizedString("Failed to load metering points:", comment: "")) \(error.localizedDescription)"
        }
    }

    private func saveSelectedMeteringPoint() {
        isSavingMeteringPoint = true
        defer { isSavingMeteringPoint = false }

        errorMessage = nil
        successMessage = nil

        guard let selectedMeteringPointID, !selectedMeteringPointID.isEmpty else {
            errorMessage = NSLocalizedString("Select a metering point first.", comment: "")
            return
        }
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

        let oldConfiguration = location.powerConsumptionConfiguration
        let configuration = Location.PowerConsumptionConfiguration(
            meteringPointID: selectedMeteringPointID,
            granularity: granularity,
            timeZone: timeZone
        )
        location.powerConsumptionServiceName = apiClient.name
        location.powerConsumptionConfiguration = configuration

        if oldConfiguration?.meteringPointID != configuration.meteringPointID
            || oldConfiguration?.granularity != configuration.granularity {
            for homeConsumption in location.associatedHomeConsumptions ?? [] {
                homeConsumption.consumptions = nil
            }
        }

        do {
            try modelContext.save()
            successMessage = NSLocalizedString("Metering point saved.", comment: "")
        } catch {
            errorMessage = "\(NSLocalizedString("Failed to save metering point:", comment: "")) \(error.localizedDescription)"
        }
    }
}
