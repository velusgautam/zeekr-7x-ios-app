import SwiftUI

// MARK: - EU Cloud & API Diagnostics Screen

public struct ConnectionSettingsView: View {
    @Environment(VehicleStore.self) private var store
    @Environment(\.nordicPalette) private var palette

    @State private var draftProfile = ZeekrConnectionProfile(mode: .liveEU)
    @State private var hasLoadedProfile = false
    @State private var expandedDiagnosticIDs: Set<UUID> = []
    @State private var showSignOutConfirmation = false
    @State private var showWipeAllConfirmation = false
    @State private var showOverwriteSecretsConfirmation = false

    private var hasUnsavedChanges: Bool {
        guard hasLoadedProfile else { return false }
        var normalizedStore = store.connectionProfile
        normalizedStore.mode = .liveEU
        var normalizedDraft = draftProfile
        normalizedDraft.mode = .liveEU
        return normalizedDraft != normalizedStore
    }

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            NordicNavHeader(title: "EU Cloud", backTitle: "Settings") {
                if hasUnsavedChanges {
                    Button("Save") {
                        store.saveConnectionProfile(draftProfile)
                    }
                    .font(NordicFont.scaled(.subheadline, weight: .semibold))
                    .foregroundStyle(palette.accentPine)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: NordicSpacing.lg) {
                    euCloudStatusCard

                    secondaryAccountSection

                    signingKeysSection

                    diagnosticsSection
                }
                .nordicReadableWidth()
                .padding(.horizontal, NordicSpacing.horizontalMargin)
                .padding(.top, NordicSpacing.xs)
                .padding(.bottom, NordicSpacing.bottomSafeScroll)
            }
            .refreshable {
                await store.refreshStatusAsync(forceFresh: true)
            }
        }
        .background(palette.bgPrimary.ignoresSafeArea())
        .nordicHideNavigationBar()
        .onAppear {
            if !hasLoadedProfile {
                var loaded = store.connectionProfile
                loaded.mode = .liveEU
                draftProfile = loaded
                hasLoadedProfile = true
            }
        }
        .onChange(of: store.connectionProfile) { oldValue, updated in
            var normalizedOld = oldValue
            normalizedOld.mode = .liveEU
            var normalizedDraft = draftProfile
            normalizedDraft.mode = .liveEU
            // Only auto-sync if the user has no unsaved edits relative to the prior store snapshot.
            guard normalizedDraft == normalizedOld else { return }
            var normalized = updated
            normalized.mode = .liveEU
            draftProfile = normalized
        }
        .confirmationDialog(
            "Sign Out of Zeekr EU Cloud?",
            isPresented: $showSignOutConfirmation,
            titleVisibility: .visible
        ) {
            Button("Sign Out", role: .destructive) {
                store.signOut()
                draftProfile.password = ""
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This clears your active bearer session, saved password, cached telemetry, and diagnostics. Signing keys remain in Keychain.")
        }
        .confirmationDialog(
            "Wipe All Saved Keys & Credentials?",
            isPresented: $showWipeAllConfirmation,
            titleVisibility: .visible
        ) {
            Button("Wipe Everything", role: .destructive) {
                store.wipeAllSavedCredentialsAndKeys()
                var reset = store.connectionProfile
                reset.mode = .liveEU
                draftProfile = reset
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently deletes your email, password, VIN, bearer session, and all extracted signing keys from Keychain.")
        }
        .confirmationDialog(
            "Overwrite Existing Signing Keys?",
            isPresented: $showOverwriteSecretsConfirmation,
            titleVisibility: .visible
        ) {
            Button("Overwrite Keys", role: .destructive) {
                if store.importSecretsFromBundle() {
                    var imported = store.connectionProfile
                    imported.mode = .liveEU
                    draftProfile = imported
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Loading keys from xcconfig/bundle will replace the HMAC and encryption keys currently saved in Keychain.")
        }
    }

    // MARK: - 1. EU Cloud Status Card

    private var euCloudStatusCard: some View {
        VStack(alignment: .leading, spacing: NordicSpacing.md) {
            // Status & Host Row
            VStack(alignment: .leading, spacing: NordicSpacing.sm) {
                HStack(spacing: NordicSpacing.sm) {
                    Circle()
                        .fill(statusIndicatorColor)
                        .frame(width: 8, height: 8)

                    Text(store.connectionStatusLabel)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)

                    Spacer(minLength: NordicSpacing.sm)

                    if let session = store.activeSession {
                        Text(session.isExpired ? "Expired" : "Bearer Active")
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(session.isExpired ? palette.sentryRed : palette.accentPine)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(session.isExpired ? palette.sentryRed.opacity(0.14) : palette.accentPineSoft)
                            )
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "person.badge.key.fill")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(palette.textTertiary)
                            .frame(width: 14, alignment: .center)

                        Text("Auth Host")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(palette.textTertiary)

                        Spacer(minLength: 4)

                        Text(activeAuthDisplayHost)
                            .font(.system(size: 11, weight: .regular, design: .monospaced))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    HStack(spacing: 6) {
                        Image(systemName: "globe.europe.africa.fill")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(palette.textTertiary)
                            .frame(width: 14, alignment: .center)

                        Text("Vehicle Gateway")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(palette.textTertiary)

                        Spacer(minLength: 4)

                        Text(activeGatewayDisplayHost)
                            .font(.system(size: 11, weight: .regular, design: .monospaced))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                if let errorText = store.lastConnectionError, !errorText.isEmpty {
                    HStack(alignment: .top, spacing: NordicSpacing.sm) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.sentryRed)
                            .padding(.top, 1)

                        Text(errorText)
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(palette.sentryRed)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                            .fill(palette.sentryRed.opacity(0.10))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                            .strokeBorder(palette.sentryRed.opacity(0.28), lineWidth: 1)
                    )
                }
            }

            // Action Row
            VStack(spacing: NordicSpacing.sm) {
                Button {
                    var updated = draftProfile
                    updated.mode = .liveEU
                    draftProfile = updated
                    store.saveConnectionProfile(updated)
                    store.signInAndDiscoverVehicles()
                } label: {
                    HStack(spacing: NordicSpacing.sm) {
                        if store.isAuthenticating {
                            ProgressView()
                                .controlSize(.small)
                                .tint(palette.accentPine)
                        } else {
                            Image(systemName: "bolt.horizontal.circle.fill")
                                .font(.system(size: 14, weight: .semibold))
                        }

                        Text(store.isAuthenticating ? "Authenticating EU Cloud…" : "Test Login & Fetch Vehicles")
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .foregroundStyle(palette.accentPine)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(
                        Capsule(style: .continuous)
                            .fill(palette.accentPineSoft)
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(palette.accentPineBorder, lineWidth: 1)
                    )
                }
                .buttonStyle(NordicPressScaleStyle())
                .disabled(store.isAuthenticating)

                HStack(spacing: NordicSpacing.sm) {
                    Button {
                        store.refreshStatus()
                    } label: {
                        HStack(spacing: 6) {
                            if store.isSyncing {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(palette.textPrimary)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            Text("Refresh")
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(palette.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(
                            Capsule(style: .continuous)
                                .fill(palette.bgSurface)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(palette.borderHairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(NordicPressScaleStyle())
                    .disabled(store.isSyncing)

                    if store.activeSession != nil || store.connectionProfile.hasCredentials {
                        Button {
                            showSignOutConfirmation = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "rectangle.portrait.and.arrow.right")
                                    .font(.system(size: 12, weight: .semibold))
                                Text("Sign Out")
                                    .font(.system(size: 13, weight: .medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(palette.sentryRed)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(palette.sentryRed.opacity(0.10))
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(palette.sentryRed.opacity(0.28), lineWidth: 1)
                            )
                        }
                        .buttonStyle(NordicPressScaleStyle())
                    }
                }

                if store.connectionProfile.hasCredentials || store.connectionProfile.hasSigningKeys || store.activeSession != nil {
                    Button(role: .destructive) {
                        showWipeAllConfirmation = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "trash")
                                .font(.system(size: 12, weight: .semibold))
                            Text("Wipe Saved Keys & Credentials")
                                .font(.system(size: 12.5, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(palette.sentryRed)
                        .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(NordicSpacing.md)
        .nordicCard()
    }

    private var statusIndicatorColor: Color {
        if store.isLiveCloudConnected {
            return palette.accentPine
        }
        if store.activeSession?.isExpired == true || store.lastConnectionError != nil {
            return palette.sentryRed
        }
        return palette.warningAmber
    }

    private var activeAuthDisplayHost: String {
        store.connectionProfile.authGatewayURL.host ?? "gateway-pub-azure.zeekr.eu"
    }

    private var activeGatewayDisplayHost: String {
        store.connectionProfile.gatewayURL.host ?? "eu-snc-tsp-api-gw.zeekrlife.com"
    }

    // MARK: - 2. Secondary Zeekr Account Card

    private var secondaryAccountSection: some View {
        VStack(alignment: .leading, spacing: NordicSpacing.sm) {
            NordicSectionHeader(
                title: "SECONDARY ZEEKR ACCOUNT",
                trailing: draftProfile.hasCredentials ? "Ready" : "Required"
            )

            VStack(alignment: .leading, spacing: NordicSpacing.md) {
                Text("Use a secondary shared account to avoid official Zeekr app session kickouts. Stored only in iOS Keychain.")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                NordicTextFieldRow(
                    label: "Email",
                    placeholder: "shared-account@example.com",
                    text: $draftProfile.email,
                    isEmail: true
                )
                .privacySensitive()

                NordicSecureFieldRow(
                    label: "Password",
                    placeholder: "Secondary account password",
                    text: $draftProfile.password,
                    isPassword: true
                )

                HStack(spacing: NordicSpacing.sm) {
                    NordicTextFieldRow(
                        label: "Country",
                        placeholder: "SE",
                        text: $draftProfile.countryCode,
                        isMonospaced: true,
                        isUppercase: true
                    )
                    .frame(width: 88)

                    NordicTextFieldRow(
                        label: "Auth Host",
                        placeholder: "gateway-pub-azure.zeekr.eu",
                        text: $draftProfile.authGatewayHost,
                        isURL: true,
                        isMonospaced: true
                    )
                }

                NordicTextFieldRow(
                    label: "Vehicle Gateway",
                    placeholder: "eu-snc-tsp-api-gw.zeekrlife.com",
                    text: $draftProfile.gatewayHost,
                    isURL: true,
                    isMonospaced: true
                )

                NordicTextFieldRow(
                    label: "Vehicle VIN",
                    placeholder: "LVYZEEKR7X26EU001",
                    text: $draftProfile.vin,
                    isMonospaced: true,
                    isUppercase: true
                )
                .privacySensitive()

                if !store.discoveredVehicles.isEmpty {
                    VStack(alignment: .leading, spacing: NordicSpacing.sm) {
                        NordicSectionHeader(title: "DISCOVERED VEHICLES")

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: NordicSpacing.sm) {
                                ForEach(store.discoveredVehicles) { vehicle in
                                    discoveredVehiclePill(vehicle)
                                }
                            }
                        }
                    }
                }
            }
            .padding(NordicSpacing.md)
            .nordicCard()
        }
    }

    private func discoveredVehiclePill(_ vehicle: DiscoveredVehicle) -> some View {
        let isSelected = draftProfile.vin.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(vehicle.vin) == .orderedSame

        return Button {
            draftProfile.vin = vehicle.vin
            store.saveConnectionProfile(draftProfile)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(isSelected ? palette.accentPine : palette.textTertiary.opacity(0.5))
                        .frame(width: 6, height: 6)

                    Text(vehicle.modelName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)

                    if let plate = vehicle.plateNumber, !plate.isEmpty {
                        Text(plate)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(palette.textSecondary)
                            .privacySensitive()
                    }
                }

                Text(vehicle.vin)
                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                    .foregroundStyle(isSelected ? palette.accentPine : palette.textSecondary)
                    .privacySensitive()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                    .fill(isSelected ? palette.accentPineSoft : palette.bgSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                    .strokeBorder(isSelected ? palette.accentPineBorder : palette.borderHairline, lineWidth: 1)
            )
        }
        .buttonStyle(NordicPressScaleStyle())
    }

    // MARK: - 3. Local Signing Keys Card

    private var signingKeysSection: some View {
        VStack(alignment: .leading, spacing: NordicSpacing.sm) {
            NordicSectionHeader(
                title: "LOCAL HMAC & CRYPTO KEYS",
                trailing: draftProfile.hasSigningKeys ? "Configured" : "Missing"
            )

            VStack(alignment: .leading, spacing: NordicSpacing.md) {
                Text("Extracted locally from the EU Zeekr APK — never committed to git.")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                NordicSecureFieldRow(
                    label: "App ID",
                    placeholder: "ZEEKR_APP_ID",
                    text: $draftProfile.appId,
                    isMonospaced: true
                )

                NordicSecureFieldRow(
                    label: "HMAC Access Key",
                    placeholder: "ZEEKR_HMAC_ACCESS_KEY",
                    text: $draftProfile.hmacAccessKey,
                    isMonospaced: true
                )

                NordicSecureFieldRow(
                    label: "HMAC Secret Key",
                    placeholder: "ZEEKR_HMAC_SECRET_KEY",
                    text: $draftProfile.hmacSecretKey,
                    isMonospaced: true
                )

                NordicSecureFieldRow(
                    label: "Prod Secret (X-SIGNATURE)",
                    placeholder: "Optional X-SIGNATURE prod secret",
                    text: $draftProfile.prodSecret,
                    isMonospaced: true
                )

                NordicSecureFieldRow(
                    label: "Password RSA Public Key",
                    placeholder: "Optional PEM / Base64 public key",
                    text: $draftProfile.passwordPublicKey,
                    isMonospaced: true
                )

                NordicSecureFieldRow(
                    label: "VIN AES Key",
                    placeholder: "16/32-byte key",
                    text: $draftProfile.vinKey,
                    isMonospaced: true
                )

                NordicSecureFieldRow(
                    label: "VIN AES IV",
                    placeholder: "16-byte IV",
                    text: $draftProfile.vinIV,
                    isMonospaced: true
                )

                HStack(spacing: NordicSpacing.sm) {
                    Button {
                        store.saveConnectionProfile(draftProfile)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "key.fill")
                                .font(.system(size: 12, weight: .semibold))
                            Text(hasUnsavedChanges ? "Save Changes" : "Save to Keychain")
                                .font(NordicFont.scaled(.footnote, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .foregroundStyle(palette.accentPine)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(
                            Capsule(style: .continuous)
                                .fill(palette.accentPineSoft)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(palette.accentPineBorder, lineWidth: 1)
                        )
                    }
                    .buttonStyle(NordicPressScaleStyle())

                    Button {
                        if draftProfile.hasSigningKeys || store.connectionProfile.hasSigningKeys {
                            showOverwriteSecretsConfirmation = true
                        } else if store.importSecretsFromBundle() {
                            var imported = store.connectionProfile
                            imported.mode = .liveEU
                            draftProfile = imported
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.badge.gearshape")
                                .font(.system(size: 12, weight: .semibold))
                            Text("Load xcconfig")
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .foregroundStyle(palette.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(
                            Capsule(style: .continuous)
                                .fill(palette.bgSurface)
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(palette.borderHairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(NordicPressScaleStyle())
                }
                .padding(.top, NordicSpacing.xs)
            }
            .padding(NordicSpacing.md)
            .nordicCard()
        }
    }

    // MARK: - 4. Live API Diagnostics Console

    private var diagnosticsSection: some View {
        VStack(alignment: .leading, spacing: NordicSpacing.sm) {
            HStack(alignment: .center, spacing: NordicSpacing.sm) {
                NordicSectionHeader(
                    title: "LIVE API DIAGNOSTICS",
                    trailing: "\(store.diagnostics.count)"
                )

                if !store.diagnostics.isEmpty {
                    Button {
                        withAnimation(NordicAnimation.nordicEase(duration: 0.25)) {
                            expandedDiagnosticIDs.removeAll()
                            store.clearDiagnostics()
                        }
                    } label: {
                        Text("Clear")
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(palette.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(palette.bgSurface)
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(palette.borderHairline, lineWidth: 1)
                            )
                            .padding(.vertical, 10)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(NordicPressScaleStyle())
                    .padding(.vertical, -10)
                    .accessibilityLabel("Clear API diagnostics")
                }
            }

            let failingEndpoints = store.endpointHealth.values
                .filter { $0.consecutiveFailures > 0 }
                .sorted { $0.path < $1.path }
            if !failingEndpoints.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("ENDPOINT HEALTH")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.8)
                        .foregroundStyle(palette.warningAmber)

                    ForEach(failingEndpoints) { record in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.path)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(
                                record.lastTSPCode == "079001"
                                    ? "Refused (079001 · owner account required)"
                                    : "\(record.consecutiveFailures)x failing · \(record.lastSummary)"
                            )
                            .font(.system(size: 11))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(2)
                            .privacySensitive()
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                        .fill(palette.warningAmber.opacity(0.10))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                        .strokeBorder(palette.warningAmber.opacity(0.28), lineWidth: 1)
                )
            }

            if store.diagnostics.isEmpty {
                VStack(alignment: .leading, spacing: NordicSpacing.sm) {
                    HStack(spacing: NordicSpacing.sm) {
                        Image(systemName: "terminal.fill")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.textTertiary)

                        Text("Awaiting Live EU Traffic")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                    }

                    Text("Tap Test Login or send a command in Live EU mode to inspect HTTP requests, status codes, and raw TSP responses.")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(NordicSpacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .nordicCard()
            } else {
                VStack(spacing: 0) {
                    let lastID = store.diagnostics.last?.id
                    ForEach(store.diagnostics) { entry in
                        diagnosticRow(entry)

                        if entry.id != lastID {
                            NordicHairline()
                        }
                    }
                }
                .nordicCard()
            }
        }
    }

    private func diagnosticRow(_ entry: APIDiagnosticEntry) -> some View {
        let isExpanded = expandedDiagnosticIDs.contains(entry.id)
        let statusText = entry.statusCode.map(String.init) ?? "ERR"
        let pillColor = entry.isSuccess ? palette.accentPine : palette.sentryRed
        let pillBg = entry.isSuccess ? palette.accentPineSoft : palette.sentryRed.opacity(0.14)
        let pillBorder = entry.isSuccess ? palette.accentPineBorder : palette.sentryRed.opacity(0.32)

        return VStack(alignment: .leading, spacing: NordicSpacing.sm) {
            Button {
                withAnimation(NordicAnimation.nordicEase(duration: 0.24)) {
                    if isExpanded {
                        expandedDiagnosticIDs.remove(entry.id)
                    } else {
                        expandedDiagnosticIDs.insert(entry.id)
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: NordicSpacing.sm) {
                        Text(statusText)
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(pillColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(pillBg)
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(pillBorder, lineWidth: 1)
                            )

                        Text(entry.method.uppercased())
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(palette.textPrimary)

                        if !isExpanded {
                            Text(entry.path)
                                .font(.system(size: 11, weight: .regular, design: .monospaced))
                                .foregroundStyle(palette.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer(minLength: 4)

                        Text("\(entry.durationMs) ms")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(palette.textTertiary)
                            .nordicTabular()
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    if isExpanded {
                        Text(entry.path)
                            .font(.system(size: 11, weight: .regular, design: .monospaced))
                            .foregroundStyle(palette.textSecondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    HStack(spacing: NordicSpacing.sm) {
                        Text(entry.summary)
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(isExpanded ? nil : 2)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 4)

                        Text(formattedTimestamp(entry.timestamp))
                            .font(.system(size: 10, weight: .regular, design: .monospaced))
                            .foregroundStyle(palette.textTertiary)
                            .nordicTabular()
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)

                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.textTertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")

            if isExpanded {
                VStack(alignment: .leading, spacing: NordicSpacing.sm) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(entry.responsePreview.isEmpty ? "(empty response body)" : entry.responsePreview)
                            .font(.system(size: 11, weight: .regular, design: .monospaced))
                            .foregroundStyle(palette.textPrimary)
                            .textSelection(.enabled)
                            .privacySensitive()
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                            .fill(palette.bgSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                            .strokeBorder(palette.borderHairline, lineWidth: 1)
                    )

                    HStack {
                        Spacer()

                        Button {
                            copyDiagnostic(entry)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 11, weight: .medium))
                                Text("Copy")
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(palette.accentPine)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 30)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(palette.accentPineSoft)
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(palette.accentPineBorder, lineWidth: 1)
                            )
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(NordicPressScaleStyle())
                        .padding(.vertical, -7)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(NordicSpacing.md)
    }

    // MARK: - Helpers

    private func formattedTimestamp(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
    }

    private func copyDiagnostic(_ entry: APIDiagnosticEntry) {
        let status = entry.statusCode.map(String.init) ?? "ERR"
        let payload = """
        [\(formattedTimestamp(entry.timestamp))] \(entry.method.uppercased()) \(entry.path)
        Status: \(status) · Duration: \(entry.durationMs) ms
        Summary: \(entry.summary)

        \(entry.responsePreview)
        """
        NordicPasteboard.copy(payload, localOnly: true, expiresAfter: 120)
        store.showToast("Diagnostic Copied (Local · 2 min)")
    }
}

// MARK: - Nordic Form Input Components

private struct NordicTextFieldRow: View {
    @Environment(\.nordicPalette) private var palette

    let label: String
    let placeholder: String
    @Binding var text: String
    var isEmail: Bool = false
    var isURL: Bool = false
    var isMonospaced: Bool = false
    var isUppercase: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.textSecondary)

            styledField
                .font(
                    isMonospaced
                        ? .system(size: 13, weight: .regular, design: .monospaced)
                        : .system(size: 14, weight: .regular)
                )
                .foregroundStyle(palette.textPrimary)
                .textFieldStyle(.plain)
                .autocorrectionDisabled(true)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                        .fill(palette.bgSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                        .strokeBorder(palette.borderHairline, lineWidth: 1)
                )
        }
    }

    @ViewBuilder
    private var styledField: some View {
        #if os(iOS)
        TextField(placeholder, text: $text)
            .keyboardType(isURL ? .URL : (isEmail ? .emailAddress : .asciiCapable))
            .textInputAutocapitalization(isUppercase ? .characters : .never)
            .textContentType(isEmail ? .emailAddress : (isURL ? .URL : nil))
        #else
        TextField(placeholder, text: $text)
        #endif
    }
}

private struct NordicSecureFieldRow: View {
    @Environment(\.nordicPalette) private var palette
    @Environment(\.scenePhase) private var scenePhase

    let label: String
    let placeholder: String
    @Binding var text: String
    var isMonospaced: Bool = false
    var isPassword: Bool = false

    @State private var isRevealed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.textSecondary)

            HStack(spacing: NordicSpacing.sm) {
                Group {
                    if isRevealed {
                        plainInput
                            .privacySensitive()
                    } else {
                        secureInput
                    }
                }
                .font(
                    isMonospaced
                        ? .system(size: 13, weight: .regular, design: .monospaced)
                        : .system(size: 14, weight: .regular)
                )
                .foregroundStyle(palette.textPrimary)
                .textFieldStyle(.plain)
                .autocorrectionDisabled(true)

                Button {
                    isRevealed.toggle()
                } label: {
                    Image(systemName: isRevealed ? "eye.slash.fill" : "eye.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.textTertiary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, -10)
                .padding(.trailing, -10)
                .accessibilityLabel(isRevealed ? "Hide \(label)" : "Show \(label)")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                    .fill(palette.bgSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                    .strokeBorder(palette.borderHairline, lineWidth: 1)
            )
        }
        .onDisappear {
            isRevealed = false
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase != .active {
                isRevealed = false
            }
        }
    }

    @ViewBuilder
    private var secureInput: some View {
        #if os(iOS)
        SecureField(placeholder, text: $text)
            .textContentType(isPassword ? .password : nil)
        #else
        SecureField(placeholder, text: $text)
        #endif
    }

    @ViewBuilder
    private var plainInput: some View {
        #if os(iOS)
        TextField(placeholder, text: $text)
            .textInputAutocapitalization(.never)
            .textContentType(isPassword ? .password : nil)
        #else
        TextField(placeholder, text: $text)
        #endif
    }
}
