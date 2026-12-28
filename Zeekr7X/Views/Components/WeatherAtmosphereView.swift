import SwiftUI

// MARK: - Glow-Free Live Weather Atmosphere

/// Understated particle atmosphere driven by live Apple WeatherKit conditions
/// (with automatic `NordicSeason` fallback). Zero colored glows or ambient washes.
public struct WeatherAtmosphereView: View {
    @Environment(\.nordicPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var isVisible = false

    public let kind: VehicleAtmosphereKind

    private struct ParticleSeed {
        let x: Double
        let yOffset: Double
        let speed: Double
        let size: Double
        let opacity: Double
        let swayAmp: Double
        let swayFreq: Double
        let phase: Double
    }

    private static let seeds: [ParticleSeed] = (0..<36).map { i in
        func hash(_ n: Int) -> Double {
            let v = sin(Double(n) * 12.9898 + 78.233) * 43758.5453
            return v - floor(v)
        }
        return ParticleSeed(
            x: hash(i * 7 + 1),
            yOffset: hash(i * 7 + 2),
            speed: 0.035 + hash(i * 7 + 3) * 0.055,
            size: 1.0 + hash(i * 7 + 4) * 1.6,
            opacity: 0.22 + hash(i * 7 + 5) * 0.44,
            swayAmp: 3.5 + hash(i * 7 + 6) * 8.5,
            swayFreq: 0.55 + hash(i * 7 + 7) * 0.85,
            phase: hash(i * 11 + 3) * .pi * 2.0
        )
    }

    public init(kind: VehicleAtmosphereKind) {
        self.kind = kind
    }

    public var body: some View {
        let isNight = palette.mode == .night
        let isStatic = reduceMotion || !isVisible || scenePhase != .active || kind == .clearNight

        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: isStatic)) { timeline in
            let t = isStatic ? 0.0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                switch kind {
                case .snow:
                    drawSnow(in: &context, size: size, t: t, isNight: isNight)
                case .rain:
                    drawRain(in: &context, size: size, t: t, isNight: isNight, isStorm: false)
                case .storm:
                    drawRain(in: &context, size: size, t: t, isNight: isNight, isStorm: true)
                case .fog:
                    drawFog(in: &context, size: size, t: t, isNight: isNight)
                case .cloudy:
                    drawCloudy(in: &context, size: size, t: t, isNight: isNight)
                case .wind:
                    drawWind(in: &context, size: size, t: t, isNight: isNight)
                case .clearDay:
                    drawClearDay(in: &context, size: size, t: t, isNight: isNight)
                case .clearNight:
                    drawClearNight(in: &context, size: size, isNight: isNight)
                }
            }
        }
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: .black, location: 0.08),
                    .init(color: .black, location: 0.65),
                    .init(color: .clear, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func drawSnow(in context: inout GraphicsContext, size: CGSize, t: Double, isNight: Bool) {
        let baseColor = isNight ? Color(hex: 0xE2E8F0) : Color(hex: 0x64748B)
        for seed in Self.seeds {
            let progress = (t * seed.speed + seed.yOffset).truncatingRemainder(dividingBy: 1.0)
            let px = seed.x * size.width + sin(t * seed.swayFreq + seed.phase) * seed.swayAmp
            let py = progress * size.height
            let alpha = seed.opacity * (isNight ? 0.72 : 0.42)
            let d = seed.size * 2.0
            context.fill(
                Path(ellipseIn: CGRect(x: px - seed.size, y: py - seed.size, width: d, height: d)),
                with: .color(baseColor.opacity(alpha))
            )
        }
    }

    private func drawRain(in context: inout GraphicsContext, size: CGSize, t: Double, isNight: Bool, isStorm: Bool) {
        let baseColor = isNight ? Color(hex: 0x94A3B8) : Color(hex: 0x475569)
        let angleDX: Double = isStorm ? -6.5 : -3.2
        let streakLength: Double = isStorm ? 22.0 : 16.0
        let speedScale: Double = isStorm ? 10.5 : 7.2
        let count = isStorm ? Self.seeds.count : 26

        for seed in Self.seeds.prefix(count) {
            let progress = (t * seed.speed * speedScale + seed.yOffset).truncatingRemainder(dividingBy: 1.0)
            let px = (seed.x * size.width + t * angleDX * 6.0).truncatingRemainder(dividingBy: size.width)
            let wrappedX = px < 0 ? px + size.width : px
            let py = progress * (size.height + streakLength) - streakLength
            let alpha = seed.opacity * (isStorm ? (isNight ? 0.55 : 0.36) : (isNight ? 0.42 : 0.28))

            var line = Path()
            line.move(to: CGPoint(x: wrappedX, y: py))
            line.addLine(to: CGPoint(x: wrappedX + angleDX, y: py + streakLength))
            context.stroke(line, with: .color(baseColor.opacity(alpha)), lineWidth: isStorm ? 1.15 : 0.9)
        }
    }

    private func drawFog(in context: inout GraphicsContext, size: CGSize, t: Double, isNight: Bool) {
        let bandColor = isNight ? Color(hex: 0xCBD5E1) : Color(hex: 0x64748B)
        for idx in 0..<5 {
            let seed = Self.seeds[idx * 3]
            let y = (0.14 + Double(idx) * 0.14) * size.height
            let drift = sin(t * 0.16 + seed.phase) * 28.0
            let bandWidth = size.width * 0.72
            let x = (size.width - bandWidth) * 0.5 + drift
            let rect = CGRect(x: x, y: y, width: bandWidth, height: 20 + Double(idx % 2) * 10)
            let alpha = isNight ? 0.055 : 0.045
            context.fill(Path(roundedRect: rect, cornerRadius: 16), with: .color(bandColor.opacity(alpha)))
        }
    }

    private func drawCloudy(in context: inout GraphicsContext, size: CGSize, t: Double, isNight: Bool) {
        let baseColor = isNight ? Color(hex: 0x94A3B8) : Color(hex: 0x64748B)
        for seed in Self.seeds.prefix(12) {
            let progress = (t * seed.speed * 0.35 + seed.x).truncatingRemainder(dividingBy: 1.0)
            let px = progress * size.width
            let py = seed.yOffset * size.height * 0.72
            let alpha = seed.opacity * (isNight ? 0.24 : 0.16)
            let d = seed.size * 1.6
            context.fill(
                Path(ellipseIn: CGRect(x: px - d * 0.5, y: py - d * 0.5, width: d, height: d)),
                with: .color(baseColor.opacity(alpha))
            )
        }
    }

    private func drawWind(in context: inout GraphicsContext, size: CGSize, t: Double, isNight: Bool) {
        let baseColor = isNight ? Color(hex: 0xCBD5E1) : Color(hex: 0x64748B)
        for seed in Self.seeds.prefix(18) {
            let progress = (t * seed.speed * 2.8 + seed.x).truncatingRemainder(dividingBy: 1.0)
            let len = 18.0 + seed.size * 16.0
            let px = progress * (size.width + len) - len
            let py = seed.yOffset * size.height * 0.78 + sin(t * seed.swayFreq + seed.phase) * 4.0
            let alpha = seed.opacity * (isNight ? 0.30 : 0.20)

            var line = Path()
            line.move(to: CGPoint(x: px, y: py))
            line.addLine(to: CGPoint(x: px + len, y: py))
            context.stroke(line, with: .color(baseColor.opacity(alpha)), lineWidth: 0.9)
        }
    }

    private func drawClearDay(in context: inout GraphicsContext, size: CGSize, t: Double, isNight: Bool) {
        let baseColor = isNight ? Color(hex: 0xFDE68A) : Color(hex: 0xD97706)
        for seed in Self.seeds.prefix(14) {
            let raw = (t * seed.speed * 0.38 + seed.yOffset).truncatingRemainder(dividingBy: 1.0)
            let py = (1.0 - raw) * size.height
            let px = seed.x * size.width + sin(t * seed.swayFreq + seed.phase) * seed.swayAmp
            let alpha = seed.opacity * (isNight ? 0.34 : 0.22)
            let d = seed.size * 1.6
            context.fill(
                Path(ellipseIn: CGRect(x: px - d * 0.5, y: py - d * 0.5, width: d, height: d)),
                with: .color(baseColor.opacity(alpha))
            )
        }
    }

    private func drawClearNight(in context: inout GraphicsContext, size: CGSize, isNight: Bool) {
        guard isNight else { return }
        let starColor = Color(hex: 0xE2E8F0)
        for seed in Self.seeds.prefix(24) {
            let px = seed.x * size.width
            let py = seed.yOffset * size.height * 0.55
            let r = 0.65 + (seed.size - 1.0) * 0.45
            let alpha = seed.opacity * 0.55
            context.fill(
                Path(ellipseIn: CGRect(x: px - r, y: py - r, width: r * 2.0, height: r * 2.0)),
                with: .color(starColor.opacity(alpha))
            )
        }
    }
}
