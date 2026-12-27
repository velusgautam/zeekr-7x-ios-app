import SwiftUI

// MARK: - Controls Screen

/// Exterior controls screen featuring the live photorealistic 2D studio stage
/// and cloud-supported exterior controls (windows, Matrix LEDs, panoramic sunshade,
/// power tailgate, frunk, and charge port).
public struct ControlsView: View {
    @Environment(VehicleStore.self) private var store
    @Environment(\.nordicPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isFlashingMatrixLEDs = false
    @State private var flashTask: Task<Void, Never>?
    @State private var showOpenTailgateConfirmation = false
    @State private var showOpenFrunkConfirmation = false
    @State private var showVentWindowsConfirmation = false
    @State private var pendingAuthTask: Task<Void, Never>?

    private let twoColumnGrid = [
        GridItem(.flexible(), spacing: NordicSpacing.gridGap),
        GridItem(.flexible(), spacing: NordicSpacing.gridGap)
    ]

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            NordicNavHeader(title: "Controls")

            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    // Swipeable Photorealistic 2D Studio Stage (auto-selects best angle per feature)
                    HeroStageView()
                        .padding(.top, NordicSpacing.xs)

                    // Quick Exterior Cloud Controls Grid
                    exteriorControlsGrid
                        .padding(.horizontal, NordicSpacing.horizontalMargin)
                        .padding(.top, NordicSpacing.lg)
                        .padding(.bottom, NordicSpacing.bottomSafeScroll)
                }
                .nordicReadableWidth()
            }
            .refreshable {
                await store.refreshStatusAsync(forceFresh: true)
            }
        }
        .background(palette.bgPrimary.ignoresSafeArea())
        .nordicHideNavigationBar()
        .onDisappear {
            flashTask?.cancel()
            flashTask = nil
            pendingAuthTask?.cancel()
            pendingAuthTask = nil
            isFlashingMatrixLEDs = false
        }
        .confirmationDialog(
            "Open Power Tailgate?",
            isPresented: $showOpenTailgateConfirmation,
            titleVisibility: .visible
        ) {
            Button("Open Tailgate", role: .destructive) {
                pendingAuthTask?.cancel()
                pendingAuthTask = store.performDeviceAuthenticatedAction(reason: "Authenticate to open the power tailgate.") {
                    store.setTailgate(open: true)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Ensure adequate overhead and rear clearance before opening.")
        }
        .confirmationDialog(
            "Unlatch Frunk?",
            isPresented: $showOpenFrunkConfirmation,
            titleVisibility: .visible
        ) {
            Button("Unlatch Frunk", role: .destructive) {
                pendingAuthTask?.cancel()
                pendingAuthTask = store.performDeviceAuthenticatedAction(reason: "Authenticate to unlatch the front trunk.") {
                    store.setFrunk(open: true)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The front trunk hood cannot be closed remotely once unlatched.")
        }
        .confirmationDialog(
            "Vent Windows?",
            isPresented: $showVentWindowsConfirmation,
            titleVisibility: .visible
        ) {
            Button("Vent Windows", role: .destructive) {
                pendingAuthTask?.cancel()
                pendingAuthTask = store.performDeviceAuthenticatedAction(reason: "Authenticate to vent all vehicle windows.") {
                    store.setWindows(vented: true)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This lowers all four windows to 15% and reduces cabin security.")
        }
    }

    // MARK: - Quick Exterior Controls Grid

    private var exteriorControlsGrid: some View {
        LazyVGrid(columns: twoColumnGrid, spacing: NordicSpacing.gridGap) {
            ExteriorControlTile(
                title: "Windows",
                subtitle: store.state.isWindowsVented ? "Vented" : "Closed",
                systemImage: "wind",
                isActive: store.state.isWindowsVented
            ) {
                if store.state.isWindowsVented {
                    store.toggleWindowsVented()
                } else {
                    showVentWindowsConfirmation = true
                }
            }

            ExteriorControlTile(
                title: "Matrix LEDs",
                subtitle: isFlashingMatrixLEDs ? "Flashing" : "Flash",
                systemImage: "headlight.high.beam.fill",
                isActive: isFlashingMatrixLEDs
            ) {
                triggerMatrixLEDFlash()
            }

            ExteriorControlTile(
                title: "Sunshade",
                subtitle: store.state.isPanoramicSunshadeClosed ? "Closed" : "Open",
                systemImage: store.state.isPanoramicSunshadeClosed
                    ? "blinds.horizontal.closed"
                    : "sun.max",
                isActive: store.state.isPanoramicSunshadeClosed
            ) {
                store.togglePanoramicSunshade()
            }

            ExteriorControlTile(
                title: "Tailgate",
                subtitle: store.state.isTailgateOpen ? "Open" : "Closed",
                systemImage: "suv.side.rear.open",
                isActive: store.state.isTailgateOpen
            ) {
                if store.state.isTailgateOpen {
                    store.toggleTailgate()
                } else {
                    showOpenTailgateConfirmation = true
                }
            }

            ExteriorControlTile(
                title: "Frunk",
                subtitle: store.state.isFrunkOpen ? "Unlatched" : "Closed",
                systemImage: "car.top.door.front.left.open",
                isActive: store.state.isFrunkOpen
            ) {
                if store.state.isFrunkOpen {
                    store.toggleFrunk()
                } else {
                    showOpenFrunkConfirmation = true
                }
            }

            let isCableConnected = !VehicleStateMachine.canToggleChargePort(in: store.state)
            let isPortOrCableOpen = store.state.isChargePortOpen || isCableConnected
            ExteriorControlTile(
                title: "Charge Port",
                subtitle: isCableConnected
                    ? "Cable connected"
                    : (store.state.isChargePortOpen ? "Open" : "Closed"),
                systemImage: "bolt.fill",
                isActive: isPortOrCableOpen,
                action: isCableConnected ? nil : {
                    store.toggleChargePort()
                }
            )
        }
    }

    // MARK: - Matrix LED Flash Action

    private func triggerMatrixLEDFlash() {
        store.flashMatrixLEDs()

        flashTask?.cancel()
        guard !reduceMotion else {
            isFlashingMatrixLEDs = false
            return
        }
        flashTask = Task {
            withAnimation(.easeOut(duration: 0.16)) {
                isFlashingMatrixLEDs = true
            }
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }

            withAnimation(.easeIn(duration: 0.14)) {
                isFlashingMatrixLEDs = false
            }
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }

            withAnimation(.easeOut(duration: 0.18)) {
                isFlashingMatrixLEDs = true
            }
            try? await Task.sleep(for: .milliseconds(420))
            guard !Task.isCancelled else { return }

            withAnimation(.easeOut(duration: 0.28)) {
                isFlashingMatrixLEDs = false
            }
        }
    }
}

// MARK: - Quick Exterior Control Tile

private struct ExteriorControlTile: View {
    @Environment(\.nordicPalette) private var palette

    let title: String
    let subtitle: String
    let systemImage: String
    let isActive: Bool
    var action: (() -> Void)? = nil

    var body: some View {
        Group {
            if let action {
                Button(action: action) {
                    tileContent
                }
                .buttonStyle(NordicPressScaleStyle())
            } else {
                tileContent
                    .opacity(0.85)
            }
        }
        .animation(NordicAnimation.nordicEase(duration: 0.25), value: isActive)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(subtitle)
        .accessibilityAddTraits(action != nil ? .isButton : [])
    }

    private var tileContent: some View {
        VStack(alignment: .leading, spacing: NordicSpacing.sm) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(isActive ? palette.accentPine : palette.textSecondary)
                .frame(width: 22, height: 22, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(NordicFont.scaled(.footnote, weight: .semibold))
                    .foregroundStyle(isActive ? palette.accentPine : palette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Text(subtitle)
                    .font(NordicFont.scaled(.caption, weight: .regular))
                    .nordicTabular()
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 84, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .nordicCard(
            fill: isActive ? palette.accentPineSoft : nil,
            borderColor: isActive ? palette.accentPineBorder : nil
        )
    }
}
