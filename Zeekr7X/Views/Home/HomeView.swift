import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

// MARK: - Home Screen

public struct HomeView: View {
    @Environment(VehicleStore.self) private var store
    @Environment(\.nordicPalette) private var palette
    @AppStorage("zeekr7x.showWLTPRange") private var showWLTPRange = false
    @AppStorage("zeekr7x.seasonalAtmosphereEnabled") private var seasonalAtmosphereEnabled = true

    private var activeSeason: NordicSeason {
        NordicSeason.resolve(exteriorTempC: store.state.exteriorTempC)
    }

    public let onNavigate: (AppRoute) -> Void

    public init(onNavigate: @escaping (AppRoute) -> Void) {
        self.onNavigate = onNavigate
    }

    public var body: some View {
        ZStack(alignment: .top) {
            if seasonalAtmosphereEnabled {
                NordicSeasonalAtmosphereView(season: activeSeason)
                    .frame(height: 360)
                    .ignoresSafeArea(edges: .top)
                    .transition(.opacity)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    headerSection
                    HeroStageView()
                        .padding(.top, NordicSpacing.xs)
                        .padding(.bottom, NordicSpacing.sm)
                    specHeadlineRow
                        .padding(.bottom, NordicSpacing.lg)
                    quickActionBar
                        .padding(.bottom, NordicSpacing.lg)
                    navigationList
                }
                .padding(.bottom, NordicSpacing.bottomSafeScroll)
            }
            .refreshable {
                await store.refreshStatusAsync(forceFresh: true)
            }
        }
        .background(palette.bgPrimary.ignoresSafeArea())
    }

    // MARK: - Top Header

    private var headerSection: some View {
        HStack(alignment: .top, spacing: NordicSpacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.state.specs.modelName)
                    .font(.system(size: 26, weight: .semibold))
                    .tracking(-0.78)
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Text(store.state.homeStatusSubtitle)
                    .font(.system(size: 13, weight: .regular))
                    .nordicTabular()
                    .foregroundStyle(store.state.isCharging ? palette.accentPine : palette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: NordicSpacing.sm) {
                    NordicBatteryGlyph(socPercent: store.state.stateOfChargePercent)

                    Text("\(store.state.stateOfChargePercent)%")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.textPrimary)
                        .nordicTabular()
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                Button {
                    withAnimation(NordicAnimation.nordicEase(duration: 0.2)) {
                        showWLTPRange.toggle()
                    }
                    #if canImport(UIKit)
                    let generator = UISelectionFeedbackGenerator()
                    generator.selectionChanged()
                    #endif
                } label: {
                    let displayedKm = showWLTPRange
                        ? store.state.wltpEstimatedRangeKm
                        : store.state.estimatedRangeKm
                    Text(showWLTPRange ? "\(displayedKm) km WLTP" : "\(displayedKm) km")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(palette.textSecondary)
                        .nordicTabular()
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .contentTransition(.numericText(value: Double(displayedKm)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    showWLTPRange
                        ? "\(store.state.wltpEstimatedRangeKm) kilometers WLTP range. Tap for dynamic range."
                        : "\(store.state.estimatedRangeKm) kilometers dynamic range. Tap for WLTP range."
                )
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, NordicSpacing.horizontalMargin)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    // MARK: - Spec Headline & Seasonal Exterior Temp Row

    private var specHeadlineRow: some View {
        HStack(spacing: NordicSpacing.sm) {
            Text(store.state.specs.specHeadline)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)

            Button {
                withAnimation(NordicAnimation.nordicEase(duration: 0.35)) {
                    seasonalAtmosphereEnabled.toggle()
                }
                #if canImport(UIKit)
                let generator = UISelectionFeedbackGenerator()
                generator.selectionChanged()
                #endif
                store.showToast(
                    seasonalAtmosphereEnabled
                        ? "\(activeSeason.displayName) Atmosphere On"
                        : "Seasonal Atmosphere Off"
                )
            } label: {
                let tempInt = Int(store.state.exteriorTempC.rounded())
                HStack(spacing: 4) {
                    Image(systemName: activeSeason.symbolName)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(seasonalAtmosphereEnabled ? activeSeason.accentColor(for: palette.mode) : palette.textTertiary)
                    Text("\(tempInt)°C")
                        .font(.system(size: 10.5, weight: .semibold))
                        .nordicTabular()
                        .foregroundStyle(seasonalAtmosphereEnabled ? palette.textSecondary : palette.textTertiary)
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(palette.bgSurface))
                .overlay(Capsule().strokeBorder(palette.borderHairline, lineWidth: 1))
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(NordicPressScaleStyle())
            .padding(.vertical, -10)
            .accessibilityLabel("Exterior temperature \(Int(store.state.exteriorTempC.rounded())) degrees, \(activeSeason.displayName) particles \(seasonalAtmosphereEnabled ? "on" : "off"). Tap to toggle.")
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.horizontal, NordicSpacing.horizontalMargin)
    }

    // MARK: - 5 Circular Quick-Action Buttons

    private var quickActionBar: some View {
        HStack(alignment: .top, spacing: 0) {
            quickActionButton(
                systemImage: store.state.isLocked ? "lock.fill" : "lock.open.fill",
                label: store.state.isLocked ? "Locked" : "Unlocked",
                isActive: store.state.isLocked
            ) {
                store.toggleLock()
            }

            Spacer(minLength: 0)

            quickActionButton(
                systemImage: "fanblades.fill",
                label: "Climate",
                isActive: store.state.isClimateActive
            ) {
                store.toggleClimate()
            }

            Spacer(minLength: 0)

            quickActionButton(
                systemImage: "windshield.front.and.heat.waves",
                label: "Defrost",
                isActive: store.state.isDefrostActive
            ) {
                store.toggleDefrost()
            }

            Spacer(minLength: 0)

            quickActionButton(
                systemImage: "suv.side.rear.open",
                label: "Tailgate",
                isActive: store.state.isTailgateOpen
            ) {
                store.toggleTailgate()
            }

            Spacer(minLength: 0)

            quickActionButton(
                systemImage: store.state.isSentryArmed ? "shield.fill" : "shield",
                label: "Sentry",
                isActive: store.state.isSentryArmed
            ) {
                store.toggleSentry()
            }
        }
        .padding(.horizontal, NordicSpacing.horizontalMargin)
    }

    private func quickActionButton(
        systemImage: String,
        label: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        VStack(spacing: NordicSpacing.sm) {
            Button(action: action) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(isActive ? palette.accentPine : palette.textPrimary)
                    .frame(width: 48, height: 48)
                    .background(
                        Circle()
                            .fill(isActive ? palette.accentPineSoft : palette.bgSurface)
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(isActive ? palette.accentPineBorder : palette.borderHairline, lineWidth: 1)
                    )
            }
            .buttonStyle(NordicPressScaleStyle())
            .accessibilityLabel(label)
            .accessibilityValue(isActive ? "Active" : "Inactive")

            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(minWidth: 56, maxWidth: 64)
    }

    // MARK: - Full-Width Navigation List

    private var navigationList: some View {
        VStack(spacing: 0) {
            NordicHairline()

            navigationRow(
                systemImage: "slider.horizontal.3",
                title: "Controls",
                subtitle: "Closures · Windows · Sunshade · Lights"
            ) {
                onNavigate(.controls)
            }

            NordicHairline()

            navigationRow(
                systemImage: "thermometer.medium",
                title: "Climate",
                subtitle: store.state.climateNavSubtitle
            ) {
                onNavigate(.climate)
            }

            NordicHairline()

            navigationRow(
                systemImage: "bolt.fill",
                title: "Charging",
                subtitle: store.state.chargingNavSubtitle
            ) {
                onNavigate(.charging)
            }

            NordicHairline()

            navigationRow(
                systemImage: "mappin.and.ellipse",
                title: "Location & Sentry",
                subtitle: store.state.location.locality
            ) {
                onNavigate(.location)
            }

            NordicHairline()

            navigationRow(
                systemImage: "gearshape.fill",
                title: "Settings",
                subtitle: "Vehicle Info · \(store.connectionStatusLabel)"
            ) {
                onNavigate(.settings)
            }

            NordicHairline()
        }
    }

    private func navigationRow(
        systemImage: String,
        title: String,
        subtitle: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: NordicSpacing.md) {
                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 22, height: 22)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)

                    Text(subtitle)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(palette.textSecondary)
                        .nordicTabular()
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

                Spacer(minLength: NordicSpacing.sm)

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.textTertiary)
            }
            .padding(.horizontal, NordicSpacing.horizontalMargin)
            .padding(.vertical, NordicSpacing.md)
            .contentShape(Rectangle())
        }
        .buttonStyle(NordicRowButtonStyle(highlightColor: palette.bgSurface))
    }
}
