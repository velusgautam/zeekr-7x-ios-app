import SwiftUI

// MARK: - Settings Hub Screen

/// Centralized Settings screen housing live Vehicle Info & 2026 Privilege AWD specs,
/// the EU Cloud Connection submenu, Appearance (Nordic Night / Nordic Frost), and telemetry sync.
public struct SettingsView: View {
    @Environment(VehicleStore.self) private var store
    @Environment(\.nordicPalette) private var palette
    @Environment(\.colorScheme) private var colorScheme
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

                    preferencesSection

                    appFooter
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
            NordicSectionHeader(title: "VEHICLE INFO")

            VStack(spacing: 0) {
                // Vehicle Identity Header
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(palette.accentPineSoft)
                            .frame(width: 44, height: 44)
                        Image(systemName: "car.side.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(palette.accentPine)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(specs.modelYear) \(specs.modelName) \(specs.trimName)")
                            .font(NordicFont.scaled(.subheadline, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        Text(specs.paintName)
                            .font(NordicFont.scaled(.caption, weight: .regular))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }

                    Spacer(minLength: 4)
                }
                .padding(14)

                NordicHairline(inset: 14)

                // Interactive VIN Row (tap to copy)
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
                infoRow(label: "12V Auxiliary Battery", value: formatted12V, tabular: true)

                NordicHairline(inset: 14)
                infoRow(
                    label: "Battery Pack",
                    value: String(format: "%.0f kWh %@ (%.0f kWh usable)", specs.grossBatteryKWh, specs.batteryChemistry, specs.usableBatteryKWh),
                    tabular: true
                )

                NordicHairline(inset: 14)
                infoRow(
                    label: "Powertrain",
                    value: "\(specs.maxPowerKW) kW (\(specs.maxHorsepower) hk) · \(specs.maxTorqueNm) Nm",
                    tabular: true
                )

                NordicHairline(inset: 14)
                infoRow(label: "Wheels & Tires", value: specs.tireSize, tabular: true)

                NordicHairline(inset: 14)
                infoRow(label: "Interior", value: specs.interiorName)
            }
            .nordicCard()
        }
    }

    // MARK: - 2. Server & Account Submenu

    private var serverAndAccountSection: some View {
        let indicatorColor: Color = {
            if store.isLiveCloudConnected { return palette.accentPine }
            if store.activeSession?.isExpired == true || store.lastConnectionError != nil {
                return palette.sentryRed
            }
            return palette.warningAmber
        }()

        return VStack(alignment: .leading, spacing: 10) {
            NordicSectionHeader(title: "CONNECTIVITY")

            VStack(spacing: 0) {
                Button {
                    onNavigate(.connection)
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(store.isLiveCloudConnected ? palette.accentPineSoft : palette.bgSurface)
                                .frame(width: 34, height: 34)
                            Image(systemName: "antenna.radiowaves.left.and.right")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(store.isLiveCloudConnected ? palette.accentPine : palette.textSecondary)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text("EU Cloud Connection")
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)

                            HStack(spacing: 6) {
                                Circle()
                                    .fill(indicatorColor)
                                    .frame(width: 6, height: 6)
                                Text(store.connectionStatusLabel)
                                    .font(.system(size: 12, weight: .regular))
                                    .foregroundStyle(palette.textSecondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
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

                // Manual Live Telemetry Sync Row
                Button {
                    store.refreshStatus(silent: false, forceFresh: true)
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(palette.bgSurface)
                                .frame(width: 34, height: 34)
                            if store.isSyncing {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(palette.accentPine)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(palette.textSecondary)
                            }
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Sync Vehicle Telemetry")
                                .font(NordicFont.scaled(.subheadline, weight: .medium))
                                .foregroundStyle(palette.textPrimary)
                                .lineLimit(1)

                            lastSyncSubtitleView
                                .font(NordicFont.scaled(.caption, weight: .regular))
                                .nordicTabular()
                                .foregroundStyle(palette.textSecondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }

                        Spacer(minLength: 8)

                        Text(store.isSyncing ? "Syncing…" : "Sync Now")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.accentPine)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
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

    // MARK: - 3. App Preferences (Appearance)

    private var preferencesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            NordicSectionHeader(title: "APPEARANCE")

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    let isSystemSelected = !store.hasManualThemeOverride
                    Button {
                        store.clearThemeOverride(systemColorScheme: colorScheme)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "circle.lefthalf.filled")
                                .font(.system(size: 12, weight: .semibold))
                            Text("System")
                                .font(.system(size: 12.5, weight: isSystemSelected ? .semibold : .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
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
                            HStack(spacing: 5) {
                                Image(systemName: mode == .night ? "moon.stars.fill" : "sun.max.fill")
                                    .font(.system(size: 12, weight: .semibold))
                                Text(mode.rawValue.replacingOccurrences(of: "Nordic ", with: ""))
                                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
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

                Text("System follows your device Light/Dark appearance. Manual selection persists across restarts.")
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                NordicHairline()

                Toggle(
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
                ) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Require Face ID / Passcode")
                            .font(NordicFont.scaled(.footnote, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)
                        Text("Protects unlock, frunk, tailgate, windows, and Sentry disarm in Live EU mode.")
                            .font(.system(size: 11))
                            .foregroundStyle(palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(palette.accentPine)
            }
            .onDisappear {
                pendingAuthTask?.cancel()
                pendingAuthTask = nil
            }
            .padding(14)
            .nordicCard()
        }
    }

    // MARK: - Footer

    private var appFooter: some View {
        Text("Zeekr 7X Companion · EU TSP Gateway · Personal Build")
            .font(.system(size: 11, weight: .regular))
            .foregroundStyle(palette.textTertiary)
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
    }

    // MARK: - Helpers

    @ViewBuilder
    private var lastSyncSubtitleView: some View {
        if let synced = store.lastSyncedAt {
            Text("Last synced \(synced, style: .relative)")
        } else {
            Text("Pull fresh live state from EU cloud")
        }
    }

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
