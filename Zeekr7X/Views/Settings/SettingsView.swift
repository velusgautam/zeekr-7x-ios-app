import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Settings Hub Screen

/// Centralized Settings screen housing live Vehicle Info & 2026 Privilege AWD specs,
/// the EU Cloud Connection submenu, Appearance (Nordic Night / Nordic Frost), and telemetry sync.
public struct SettingsView: View {
    @Environment(VehicleStore.self) private var store
    @Environment(\.nordicPalette) private var palette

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
                let num = odo.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US")))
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
            if let os = store.state.osVersion, !os.isEmpty {
                return os.lowercased().contains("zeekr") ? os : "Zeekr OS \(os)"
            }
            return "Zeekr OS 2.2"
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
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.textPrimary)

                        Text(specs.paintName)
                            .font(.system(size: 11.5, weight: .regular))
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)
                }
                .padding(14)

                hairline

                // Interactive VIN Row (tap to copy)
                Button {
                    copyToClipboard(store.activeVIN)
                    store.showToast("VIN Copied")
                } label: {
                    HStack(spacing: 10) {
                        Text("VIN")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.textSecondary)

                        Spacer(minLength: 8)

                        Text(store.activeVIN)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(1)

                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(palette.textTertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if let plate = store.state.plateNumber, !plate.isEmpty {
                    hairline
                    infoRow(label: "License Plate", value: plate, monospaced: true)
                }

                hairline
                infoRow(label: "Software", value: osLabel)

                hairline
                infoRow(label: "Odometer", value: formattedOdo, tabular: true)

                hairline
                infoRow(label: "12V Auxiliary Battery", value: formatted12V, tabular: true)

                hairline
                infoRow(
                    label: "Battery Pack",
                    value: String(format: "%.0f kWh %@ (%.0f kWh usable)", specs.grossBatteryKWh, specs.batteryChemistry, specs.usableBatteryKWh)
                )

                hairline
                infoRow(
                    label: "Powertrain",
                    value: "\(specs.maxPowerKW) kW (\(specs.maxHorsepower) hk) · \(specs.maxTorqueNm) Nm"
                )

                hairline
                infoRow(label: "Wheels & Tires", value: specs.tireSize)

                hairline
                infoRow(label: "Interior", value: specs.interiorName)
            }
            .background(cardSurface)
        }
    }

    // MARK: - 2. Server & Account Submenu

    private var serverAndAccountSection: some View {
        let indicatorColor: Color = {
            if store.isLiveCloudConnected { return palette.accentPine }
            if store.activeSession?.isExpired == true || store.lastConnectionError != nil {
                return palette.sentryRed
            }
            return Color(hex: 0xF59E0B)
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

                            HStack(spacing: 6) {
                                Circle()
                                    .fill(indicatorColor)
                                    .frame(width: 6, height: 6)
                                Text(store.connectionStatusLabel)
                                    .font(.system(size: 12, weight: .regular))
                                    .foregroundStyle(palette.textSecondary)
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
                .buttonStyle(.plain)

                hairline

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
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundStyle(palette.textPrimary)

                            Text(lastSyncSubtitle)
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(palette.textSecondary)
                        }

                        Spacer(minLength: 8)

                        Text(store.isSyncing ? "Syncing…" : "Sync Now")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.accentPine)
                    }
                    .padding(14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(store.isSyncing)
            }
            .background(cardSurface)
        }
    }

    // MARK: - 3. App Preferences (Appearance)

    private var preferencesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            NordicSectionHeader(title: "APPEARANCE")

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    ForEach(NordicThemeMode.allCases, id: \.self) { mode in
                        let isSelected = (store.themeMode == mode)
                        Button {
                            store.setTheme(mode)
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: mode == .night ? "moon.stars.fill" : "sun.max.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                Text(mode.rawValue)
                                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                            }
                            .foregroundStyle(isSelected ? palette.accentPine : palette.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(isSelected ? palette.accentPineSoft : palette.bgSurface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(
                                        isSelected ? palette.accentPineBorder : palette.borderHairline,
                                        lineWidth: 1
                                    )
                            )
                        }
                        .buttonStyle(NordicPressScaleStyle())
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }

                Text("Your selected theme is remembered across app restarts and applied to the launch loader.")
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .background(cardSurface)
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

    private var lastSyncSubtitle: String {
        guard let synced = store.lastSyncedAt else {
            return "Pull fresh live state from EU cloud"
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return "Last synced \(formatter.localizedString(for: synced, relativeTo: Date()))"
    }

    private func infoRow(
        label: String,
        value: String,
        monospaced: Bool = false,
        tabular: Bool = false
    ) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.textSecondary)

            Spacer(minLength: 8)

            Group {
                if monospaced {
                    Text(value)
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                } else {
                    Text(value)
                        .font(.system(size: 13, weight: .medium))
                }
            }
            .foregroundStyle(palette.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .modifier(OptionalTabularModifier(enabled: tabular))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11.5)
    }

    private var hairline: some View {
        Rectangle()
            .fill(palette.borderHairline)
            .frame(height: 1)
            .padding(.horizontal, 14)
    }

    private var cardSurface: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(palette.bgElevated)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(palette.borderHairline, lineWidth: 1)
            )
            .shadow(
                color: palette.mode == .frost ? Color.black.opacity(0.04) : Color.clear,
                radius: 10,
                x: 0,
                y: 3
            )
    }

    private func copyToClipboard(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

private struct OptionalTabularModifier: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.nordicTabular()
        } else {
            content
        }
    }
}
