import SwiftUI

// MARK: - Settings Hub Screen

/// Centralized Settings screen housing live Vehicle Info & 2026 Privilege AWD specs,
/// the EU Cloud Connection submenu, Appearance (Nordic Night / Nordic Frost), and telemetry sync.
public struct SettingsView: View {
    @Environment(VehicleStore.self) private var store
    @Environment(\.nordicPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("zeekr7x.weatherAtmosphereEnabled") private var weatherAtmosphereEnabled = true
    @State private var pendingAuthTask: Task<Void, Never>?

    public let onNavigate: (AppRoute) -> Void

    public init(onNavigate: @escaping (AppRoute) -> Void) {
        self.onNavigate = onNavigate
    }

    public var body: some View {
        VStack(spacing: 0) {
            NordicNavHeader(title: "Settings")

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: NordicSpacing.lg) {
                    vehicleInfoSection

                    serverAndAccountSection

                    appearanceSection

                    securitySection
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
    }

    // MARK: - 1. Vehicle Info Section

    private var vehicleInfoSection: some View {
        let specs = store.state.specs
        let formattedOdo: String = {
            if let odo = store.state.odometerKm {
                let num = odo.formatted(.number.grouping(.automatic))
                return "\(num) km"
            }
            return "—"
        }()
        let formatted12V: String = {
            if let v = store.state.twelveVoltBatteryV {
                return String(format: "%.2f V", v)
            }
            return "—"
        }()
        let osLabel: String = {
            if let os = store.state.osVersion?.trimmingCharacters(in: .whitespacesAndNewlines), !os.isEmpty {
                return os.lowercased().contains("zeekr") ? os : "Zeekr OS \(os)"
            }
            return "—"
        }()

        return VStack(alignment: .leading, spacing: 10) {
            NordicSectionHeader(title: "Vehicle")

            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(specs.modelYear) \(specs.modelName) \(specs.trimName)")
                        .font(NordicFont.scaled(.subheadline, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    Text(specs.paintName.replacingOccurrences(of: " · ", with: ", "))
                        .font(NordicFont.scaled(.caption, weight: .regular))
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)

                NordicHairline(inset: 14)

                Button {
                    NordicPasteboard.copy(store.activeVIN, localOnly: true, expiresAfter: 120)
                    store.showToast("VIN Copied")
                } label: {
                    HStack(spacing: 10) {
                        Text("VIN")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)

                        Spacer(minLength: 8)

                        Text(store.activeVIN)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .truncationMode(.middle)
                            .privacySensitive()

                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(palette.textTertiary)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NordicRowButtonStyle(highlightColor: palette.bgSurface))
                #if os(macOS)
                .accessibilityHint("Tap to copy VIN to this Mac")
                #else
                .accessibilityHint("Tap to copy VIN for 2 minutes")
                #endif

                if let plate = store.state.plateNumber, !plate.isEmpty {
                    NordicHairline(inset: 14)
                    infoRow(label: "License Plate", value: plate, monospaced: true)
                        .privacySensitive()
                }

                NordicHairline(inset: 14)
                infoRow(label: "Software", value: osLabel)

                NordicHairline(inset: 14)
                infoRow(label: "Odometer", value: formattedOdo, tabular: true)

                NordicHairline(inset: 14)
                infoRow(label: "12V Battery", value: formatted12V, tabular: true)

                NordicHairline(inset: 14)
                infoRow(
                    label: "Battery",
                    value: String(format: "%.0f kWh %@", specs.grossBatteryKWh, specs.batteryChemistry),
                    tabular: true
                )

                NordicHairline(inset: 14)
                infoRow(label: "Tires", value: specs.tireSize, tabular: true)
            }
            .nordicCard()
        }
    }

    // MARK: - 2. Connection Section

    private var serverAndAccountSection: some View {
        let statusColor: Color = {
            if store.isLiveCloudConnected { return palette.accentPine }
            if store.activeSession?.isExpired == true || store.lastConnectionError != nil {
                return palette.sentryRed
            }
            return palette.textSecondary
        }()

        return VStack(alignment: .leading, spacing: 10) {
            NordicSectionHeader(title: "Connection")

            VStack(spacing: 0) {
                Button {
                    onNavigate(.connection)
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("EU Cloud")
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)

                            Text(store.connectionStatusLabel)
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(statusColor)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }

                        Spacer(minLength: 8)

                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.textTertiary)
                    }
                    .padding(14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NordicRowButtonStyle(highlightColor: palette.bgSurface))

                NordicHairline(inset: 14)

                Button {
                    store.refreshStatus(silent: false, forceFresh: true)
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sync Telemetry")
                                .font(NordicFont.scaled(.subheadline, weight: .medium))
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)

                            if let synced = store.lastSyncedAt {
                                Text("Last synced \(synced, style: .relative)")
                                    .font(NordicFont.scaled(.caption, weight: .regular))
                                    .nordicTabular()
                                    .foregroundStyle(palette.textSecondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                        }

                        Spacer(minLength: 8)

                        if store.isSyncing {
                            ProgressView()
                                .controlSize(.small)
                                .tint(palette.accentPine)
                        } else {
                            Text("Sync Now")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(palette.accentPine)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .padding(14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NordicRowButtonStyle(highlightColor: palette.bgSurface))
                .disabled(store.isSyncing)
            }
            .nordicCard()
        }
    }

    // MARK: - 3. Appearance Section

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            NordicSectionHeader(title: "Appearance")

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    let isSystemSelected = !store.hasManualThemeOverride
                    Button {
                        store.clearThemeOverride(systemColorScheme: colorScheme)
                    } label: {
                        Text("System")
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                            .foregroundStyle(isSystemSelected ? palette.accentPine : palette.textSecondary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(
                                RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                                    .fill(isSystemSelected ? palette.accentPineSoft : palette.bgSurface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                                    .strokeBorder(
                                        isSystemSelected ? palette.accentPineBorder : palette.borderHairline,
                                        lineWidth: 1
                                    )
                            )
                    }
                    .buttonStyle(NordicPressScaleStyle())
                    .accessibilityAddTraits(isSystemSelected ? .isSelected : [])

                    ForEach(NordicThemeMode.allCases, id: \.self) { mode in
                        let isSelected = store.hasManualThemeOverride && (store.themeMode == mode)
                        Button {
                            store.setTheme(mode)
                        } label: {
                            Text(mode.rawValue.replacingOccurrences(of: "Nordic ", with: ""))
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                                .foregroundStyle(isSelected ? palette.accentPine : palette.textSecondary)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(
                                    RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                                        .fill(isSelected ? palette.accentPineSoft : palette.bgSurface)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: NordicRadii.control, style: .continuous)
                                        .strokeBorder(
                                            isSelected ? palette.accentPineBorder : palette.borderHairline,
                                            lineWidth: 1
                                        )
                                )
                        }
                        .buttonStyle(NordicPressScaleStyle())
                        .accessibilityLabel(mode.rawValue)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }

                NordicHairline()

                Toggle("Weather atmosphere", isOn: $weatherAtmosphereEnabled)
                    .font(NordicFont.scaled(.subheadline, weight: .medium))
                    .foregroundStyle(palette.textPrimary)
                    .tint(palette.accentPine)

                if weatherAtmosphereEnabled {
                    HStack(spacing: 6) {
                        Text("Weather data by  Weather")
                            .foregroundStyle(palette.textTertiary)

                        Spacer(minLength: 4)

                        Link(
                            "Legal",
                            destination: store.weatherAttribution?.legalPageURL ?? WeatherAttributionInfo.fallbackLegalURL
                        )
                        .foregroundStyle(palette.textSecondary)
                    }
                    .font(NordicFont.scaled(.caption, weight: .regular))
                }
            }
            .padding(14)
            .nordicCard()
        }
    }

    // MARK: - 4. Security Section

    private var securitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            NordicSectionHeader(title: "Security")

            Toggle(
                "Require Face ID for sensitive controls",
                isOn: Binding(
                    get: { store.automationSettings.requireDeviceAuthForSensitiveActions },
                    set: { enabled in
                        if enabled {
                            store.setRequireDeviceAuthForSensitiveActions(true)
                        } else if store.isDeviceAuthAvailable {
                            pendingAuthTask?.cancel()
                            pendingAuthTask = store.performDeviceAuthenticatedAction(
                                reason: "Authenticate to disable Face ID / Passcode protection."
                            ) {
                                store.setRequireDeviceAuthForSensitiveActions(false)
                            }
                        } else {
                            store.setRequireDeviceAuthForSensitiveActions(false)
                        }
                    }
                )
            )
            .font(NordicFont.scaled(.subheadline, weight: .medium))
            .foregroundStyle(palette.textPrimary)
            .tint(palette.accentPine)
            .onDisappear {
                pendingAuthTask?.cancel()
                pendingAuthTask = nil
            }
            .padding(14)
            .nordicCard()
        }
    }

    // MARK: - Helpers

    private func infoRow(
        label: String,
        value: String,
        monospaced: Bool = false,
        tabular: Bool = false
    ) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(NordicFont.scaled(.footnote, weight: .medium))
                .foregroundStyle(palette.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            Spacer(minLength: 8)

            Group {
                if monospaced {
                    Text(value)
                        .font(NordicFont.scaled(.caption, weight: .semibold, design: .monospaced))
                } else if tabular {
                    Text(value)
                        .font(NordicFont.scaled(.footnote, weight: .medium))
                        .nordicTabular()
                } else {
                    Text(value)
                        .font(NordicFont.scaled(.footnote, weight: .medium))
                }
            }
            .foregroundStyle(palette.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11.5)
    }
}
