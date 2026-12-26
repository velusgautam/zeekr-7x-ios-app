import SwiftUI

// MARK: - Theme Mode

public enum NordicThemeMode: String, CaseIterable, Sendable {
    case night = "Nordic Night"
    case frost = "Nordic Frost"

    public var colorScheme: ColorScheme {
        switch self {
        case .night: .dark
        case .frost: .light
        }
    }

    public var palette: NordicPalette {
        switch self {
        case .night: .night
        case .frost: .frost
        }
    }
}

// MARK: - Color Hex Helper

public extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}

// MARK: - Design Token Palette

public struct NordicPalette: Equatable, Sendable {
    public let mode: NordicThemeMode

    // Core Surfaces
    public let studioBackdrop: Color
    public let bgPrimary: Color
    public let bgElevated: Color
    public let bgSurface: Color
    public let bgSurfaceHover: Color

    // Borders
    public let borderHairline: Color
    public let borderSubtle: Color

    // Typography
    public let textPrimary: Color
    public let textSecondary: Color
    public let textTertiary: Color

    // Brand Accent (Nordic Pine)
    public let accentPine: Color
    public let accentPineSoft: Color
    public let accentPineBorder: Color

    // Active Charging Accent (Electric Nordic Blue)
    public let chargingBlue: Color
    public let chargingBlueSoft: Color
    public let chargingBlueBorder: Color

    // Thermal / Warning & On-Accent Tokens
    public let heatAccent: Color
    public let heatAccentSoft: Color
    public let heatAccentBorder: Color
    public let warningAmber: Color
    public let textOnAccent: Color

    // Elevation & Shadows
    public let cardShadowColor: Color
    public let toastShadowColor: Color

    // Mode-Aware Charging Fill, Status & Map Pin
    public let sentryRed: Color
    public let chargeGradientStart: Color
    public let chargeGradientEnd: Color
    public let mapPinStroke: Color

    // Translucent Overlays & Map
    public let toolbarBg: Color
    public let mapBg: Color
    public let mapRoad: Color
    public let mapWater: Color

    // Hero Studio Lighting Stops
    public let heroSpotlightColor: Color
    public let floorShadowInner: Color
    public let floorShadowMid: Color
    public let floorGlowColor: Color

    // MARK: Functional Constants (Theme-Invariant)

    public static let chargingBlueCore = Color(hex: 0xE0F2FE)
    public static let chargingBlueDeep = Color(hex: 0x0EA5E9)

    public static let heatMistPrimary = Color(hex: 0xFB923C, alpha: 0.55)
    public static let heatMistSecondary = Color(hex: 0xF59E0B, alpha: 0.22)
    public static let coolMistPrimary = Color(hex: 0x38BDF8, alpha: 0.55)
    public static let coolMistSecondary = Color(hex: 0x7DD3FC, alpha: 0.22)

    public static let blueprintBodyTop = Color(hex: 0x2A513E)
    public static let blueprintBodyMid = Color(hex: 0x193326)
    public static let blueprintBodyBottom = Color(hex: 0x0E1D16)
    public static let blueprintDoorFill = Color(hex: 0x2F5B45)
    public static let blueprintAccent = Color(hex: 0x34D399)

    public static let mapPinDot = Color(hex: 0x34D399)

    // Instance accessors for ergonomic `palette.<token>` usage in views
    public var chargingBlueCore: Color { Self.chargingBlueCore }
    public var chargingBlueDeep: Color { Self.chargingBlueDeep }
    public var heatMistPrimary: Color { Self.heatMistPrimary }
    public var heatMistSecondary: Color { Self.heatMistSecondary }
    public var coolMistPrimary: Color { Self.coolMistPrimary }
    public var coolMistSecondary: Color { Self.coolMistSecondary }
    public var blueprintBodyTop: Color { Self.blueprintBodyTop }
    public var blueprintBodyMid: Color { Self.blueprintBodyMid }
    public var blueprintBodyBottom: Color { Self.blueprintBodyBottom }
    public var blueprintDoorFill: Color { Self.blueprintDoorFill }
    public var blueprintAccent: Color { Self.blueprintAccent }
    public var mapPinDot: Color { Self.mapPinDot }

    // MARK: Presets

    public static let night = NordicPalette(
        mode: .night,
        studioBackdrop: Color(hex: 0x050606),
        bgPrimary: Color(hex: 0x0B0D0C),
        bgElevated: Color(hex: 0x141715),
        bgSurface: Color(hex: 0x1A1E1C),
        bgSurfaceHover: Color(hex: 0x222825),
        borderHairline: Color.white.opacity(0.08),
        borderSubtle: Color.white.opacity(0.13),
        textPrimary: Color(hex: 0xF4F6F5),
        textSecondary: Color(hex: 0x8E9893),
        textTertiary: Color(hex: 0x85918B),
        accentPine: Color(hex: 0x34D399),
        accentPineSoft: Color(hex: 0x34D399, alpha: 0.14),
        accentPineBorder: Color(hex: 0x34D399, alpha: 0.38),
        chargingBlue: Color(hex: 0x38BDF8),
        chargingBlueSoft: Color(hex: 0x38BDF8, alpha: 0.16),
        chargingBlueBorder: Color(hex: 0x38BDF8, alpha: 0.38),
        heatAccent: Color(hex: 0xF97316),
        heatAccentSoft: Color(hex: 0xF97316, alpha: 0.18),
        heatAccentBorder: Color(hex: 0xF97316, alpha: 0.48),
        warningAmber: Color(hex: 0xF59E0B),
        textOnAccent: Color(hex: 0x06140E),
        cardShadowColor: Color.clear,
        toastShadowColor: Color.black.opacity(0.32),
        sentryRed: Color(hex: 0xEF4444),
        chargeGradientStart: Color(hex: 0x166534),
        chargeGradientEnd: Color(hex: 0x34D399),
        mapPinStroke: Color(hex: 0x0B0D0C),
        toolbarBg: Color(hex: 0x141715, alpha: 0.85),
        mapBg: Color(hex: 0x111513),
        mapRoad: Color(hex: 0x202724),
        mapWater: Color(hex: 0x0D191E),
        heroSpotlightColor: Color(hex: 0x2A4A3A, alpha: 0.28),
        floorShadowInner: Color(hex: 0x000000, alpha: 0.82),
        floorShadowMid: Color(hex: 0x000000, alpha: 0.35),
        floorGlowColor: Color(hex: 0x1E523A, alpha: 0.32)
    )

    public static let frost = NordicPalette(
        mode: .frost,
        studioBackdrop: Color(hex: 0xE7EAE6),
        bgPrimary: Color(hex: 0xF5F6F4),
        bgElevated: Color(hex: 0xFFFFFF),
        bgSurface: Color(hex: 0xECEFEA),
        bgSurfaceHover: Color(hex: 0xE2E6E0),
        borderHairline: Color(hex: 0x0F1814, alpha: 0.07),
        borderSubtle: Color(hex: 0x0F1814, alpha: 0.12),
        textPrimary: Color(hex: 0x111614),
        textSecondary: Color(hex: 0x5B6660),
        textTertiary: Color(hex: 0x56615B),
        accentPine: Color(hex: 0x1B5E42),
        accentPineSoft: Color(hex: 0x1B5E42, alpha: 0.11),
        accentPineBorder: Color(hex: 0x1B5E42, alpha: 0.32),
        chargingBlue: Color(hex: 0x0284C7),
        chargingBlueSoft: Color(hex: 0x0284C7, alpha: 0.11),
        chargingBlueBorder: Color(hex: 0x0284C7, alpha: 0.32),
        heatAccent: Color(hex: 0xC2410C),
        heatAccentSoft: Color(hex: 0xC2410C, alpha: 0.12),
        heatAccentBorder: Color(hex: 0xC2410C, alpha: 0.36),
        warningAmber: Color(hex: 0xD97706),
        textOnAccent: Color.white,
        cardShadowColor: Color(hex: 0x0F1814, alpha: 0.05),
        toastShadowColor: Color(hex: 0x0F1814, alpha: 0.14),
        sentryRed: Color(hex: 0xB91C1C),
        chargeGradientStart: Color(hex: 0x1B5E42),
        chargeGradientEnd: Color(hex: 0x229968),
        mapPinStroke: Color.white,
        toolbarBg: Color(hex: 0xFFFFFF, alpha: 0.86),
        mapBg: Color(hex: 0xE8ECE7),
        mapRoad: Color(hex: 0xFFFFFF),
        mapWater: Color(hex: 0xD4E4EA),
        heroSpotlightColor: Color(hex: 0xFFFFFF, alpha: 0.95),
        floorShadowInner: Color(hex: 0x0F1814, alpha: 0.24),
        floorShadowMid: Color(hex: 0x0F1814, alpha: 0.09),
        floorGlowColor: Color(hex: 0x1B5E42, alpha: 0.08)
    )

    public static func forMode(_ mode: NordicThemeMode) -> NordicPalette {
        mode.palette
    }
}

// MARK: - Spacing (Strict 8pt Grid)

public enum NordicSpacing {
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 8
    public static let gridGap: CGFloat = 12
    public static let md: CGFloat = 16
    public static let lg: CGFloat = 24
    public static let xl: CGFloat = 32
    public static let horizontalMargin: CGFloat = 24
    public static let bottomSafeScroll: CGFloat = 36
}

// MARK: - Corner Radii

public enum NordicRadii {
    public static let pill: CGFloat = 9999
    public static let map: CGFloat = 24
    public static let card: CGFloat = 16
    public static let control: CGFloat = 12
    public static let batteryOuter: CGFloat = 4
}

// MARK: - Motion Curves

public enum NordicAnimation {
    public static func nordicEase(duration: Double = 0.35) -> Animation {
        Animation.timingCurve(0.22, 1, 0.36, 1, duration: duration)
    }

    public static let themeTransition: Animation = nordicEase(duration: 0.35)
    public static let doorSwing: Animation = nordicEase(duration: 0.65)
    public static let suspensionShift: Animation = nordicEase(duration: 0.65)
    public static let toastAppear: Animation = nordicEase(duration: 0.28)
    public static let snappyEase: Animation = nordicEase(duration: 0.22)
    public static let interactiveSpring: Animation = .spring(response: 0.22, dampingFraction: 0.74)
}

// MARK: - SwiftUI Environment & View Modifiers

private struct NordicPaletteKey: EnvironmentKey {
    static let defaultValue: NordicPalette = .night
}

public extension EnvironmentValues {
    var nordicPalette: NordicPalette {
        get { self[NordicPaletteKey.self] }
        set { self[NordicPaletteKey.self] = newValue }
    }
}

public struct NordicThemeModifier: ViewModifier {
    let mode: NordicThemeMode

    public init(mode: NordicThemeMode) {
        self.mode = mode
    }

    public func body(content: Content) -> some View {
        content
            .environment(\.nordicPalette, mode.palette)
            .preferredColorScheme(mode.colorScheme)
    }
}

public enum NordicFont {
    public static func scaled(_ style: Font.TextStyle, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        Font.system(style, design: design, weight: weight)
    }
}

public extension View {
    func nordicTheme(_ mode: NordicThemeMode) -> some View {
        modifier(NordicThemeModifier(mode: mode))
    }

    func nordicTabular() -> some View {
        monospacedDigit()
    }

    func nordicReadableWidth(maxWidth: CGFloat = 680) -> some View {
        frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity)
    }
}

// MARK: - Temperature-Driven Seasonal Atmosphere

public enum NordicSeason: String, CaseIterable, Sendable {
    case winter
    case spring
    case summer
    case autumn

    /// Resolves the active Nordic season from calendar period (hemisphere-aware) and live exterior temperature (°C).
    /// Calendar period anchors the season so mild winter days or heated indoor garages (e.g., 10–20°C in Dec–Feb)
    /// never switch to autumn, spring, or summer atmospheres.
    public static func resolve(
        exteriorTempC: Double,
        date: Date = Date(),
        latitude: Double? = nil,
        calendar: Calendar = .current
    ) -> NordicSeason {
        let rawMonth = calendar.component(.month, from: date)
        let effectiveMonth: Int
        if let latitude, latitude.isFinite, latitude < -10.0 {
            effectiveMonth = ((rawMonth - 1 + 6) % 12) + 1
        } else {
            effectiveMonth = rawMonth
        }

        switch effectiveMonth {
        case 12, 1, 2:
            // Core winter: always winter regardless of mild weather or heated indoor parking
            return .winter
        case 3:
            // Early spring transition: winter when near/below frost, spring when mild (never summer)
            return exteriorTempC <= 4.0 ? .winter : .spring
        case 4:
            // Spring: winter only on a freezing snap, otherwise spring (never summer)
            return exteriorTempC <= 1.0 ? .winter : .spring
        case 5:
            // Late spring: winter on freezing snap, summer only on genuinely warm >= 21°C days
            if exteriorTempC <= 1.0 { return .winter }
            if exteriorTempC >= 21.0 { return .summer }
            return .spring
        case 6, 7, 8:
            // Core summer: always summer unless literally freezing (<= 1°C, e.g., alpine pass)
            return exteriorTempC <= 1.0 ? .winter : .summer
        case 9:
            // Early autumn: freezing snap -> winter, warm late-summer >= 21°C -> summer, else autumn
            if exteriorTempC <= 1.0 { return .winter }
            if exteriorTempC >= 21.0 { return .summer }
            return .autumn
        case 10:
            // Core autumn: freezing snap -> winter, otherwise autumn (never summer/spring)
            return exteriorTempC <= 1.0 ? .winter : .autumn
        case 11:
            // Late autumn / early winter transition: cold <= 3°C -> winter, otherwise autumn
            return exteriorTempC <= 3.0 ? .winter : .autumn
        default:
            return exteriorTempC <= 2.0 ? .winter : .autumn
        }
    }

    public var displayName: String {
        switch self {
        case .winter: "Winter"
        case .spring: "Spring"
        case .summer: "Summer"
        case .autumn: "Autumn"
        }
    }

    public var symbolName: String {
        switch self {
        case .winter: "snowflake"
        case .spring: "leaf.fill"
        case .summer: "sun.max.fill"
        case .autumn: "wind"
        }
    }

    public func accentColor(for mode: NordicThemeMode) -> Color {
        switch (self, mode) {
        case (.winter, .night): Color(hex: 0xBAE6FD)
        case (.winter, .frost): Color(hex: 0x0284C7)
        case (.spring, .night): Color(hex: 0x6EE7B7)
        case (.spring, .frost): Color(hex: 0x15803D)
        case (.summer, .night): Color(hex: 0xFCD34D)
        case (.summer, .frost): Color(hex: 0xD97706)
        case (.autumn, .night): Color(hex: 0xFB923C)
        case (.autumn, .frost): Color(hex: 0xC2410C)
        }
    }
}
