import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif
#if os(macOS)
import AppKit
#endif

// MARK: - Secure Pasteboard Helper

public enum NordicPasteboard {
    public static func copy(_ text: String, localOnly: Bool = false, expiresAfter: TimeInterval? = nil) {
        #if os(iOS)
        if localOnly || expiresAfter != nil {
            var options: [UIPasteboard.OptionsKey: Any] = [:]
            if localOnly {
                options[.localOnly] = true
            }
            if let expiresAfter {
                options[.expirationDate] = Date().addingTimeInterval(expiresAfter)
            }
            UIPasteboard.general.setItems([[UTType.plainText.identifier: text]], options: options)
        } else {
            UIPasteboard.general.string = text
        }
        #elseif os(macOS)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        if localOnly {
            item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
            item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        }
        pasteboard.writeObjects([item])
        #endif
    }
}

// MARK: - Press Scale & Row Button Styles

public struct NordicPressScaleStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .animation(NordicAnimation.interactiveSpring, value: configuration.isPressed)
    }
}

public struct NordicRowButtonStyle: ButtonStyle {
    public let highlightColor: Color

    public init(highlightColor: Color) {
        self.highlightColor = highlightColor
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? highlightColor : Color.clear)
            .animation(NordicAnimation.snappyEase, value: configuration.isPressed)
    }
}

// MARK: - Shared Card Surface & Hairline

public struct NordicCardModifier: ViewModifier {
    @Environment(\.nordicPalette) private var palette

    public let cornerRadius: CGFloat
    public let fill: Color?
    public let borderColor: Color?
    public let borderWidth: CGFloat

    public init(
        cornerRadius: CGFloat = NordicRadii.card,
        fill: Color? = nil,
        borderColor: Color? = nil,
        borderWidth: CGFloat = 1
    ) {
        self.cornerRadius = cornerRadius
        self.fill = fill
        self.borderColor = borderColor
        self.borderWidth = borderWidth
    }

    public func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(fill ?? palette.bgElevated)
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(borderColor ?? palette.borderHairline, lineWidth: borderWidth)
            )
            .shadow(color: palette.cardShadowColor, radius: 12, x: 0, y: 4)
    }
}

public extension View {
    func nordicCard(
        cornerRadius: CGFloat = NordicRadii.card,
        fill: Color? = nil,
        borderColor: Color? = nil,
        borderWidth: CGFloat = 1
    ) -> some View {
        modifier(
            NordicCardModifier(
                cornerRadius: cornerRadius,
                fill: fill,
                borderColor: borderColor,
                borderWidth: borderWidth
            )
        )
    }
}

public struct NordicHairline: View {
    @Environment(\.nordicPalette) private var palette
    public let inset: CGFloat

    public init(inset: CGFloat = 0) {
        self.inset = inset
    }

    public var body: some View {
        Rectangle()
            .fill(palette.borderHairline)
            .frame(height: 1)
            .padding(.horizontal, inset)
    }
}

// MARK: - Status Pill

public struct NordicStatusPill: View {
    @Environment(\.nordicPalette) private var palette

    public let text: String
    public let tint: Color
    public let isHighlighted: Bool
    public let showDot: Bool
    public let softBackground: Color?
    public let borderTint: Color?

    public init(
        text: String,
        tint: Color,
        isHighlighted: Bool,
        showDot: Bool = true,
        softBackground: Color? = nil,
        borderTint: Color? = nil
    ) {
        self.text = text
        self.tint = tint
        self.isHighlighted = isHighlighted
        self.showDot = showDot
        self.softBackground = softBackground
        self.borderTint = borderTint
    }

    public var body: some View {
        HStack(spacing: 5) {
            if showDot {
                Circle()
                    .fill(isHighlighted ? tint : palette.textTertiary)
                    .frame(width: 6, height: 6)
            }

            Text(text)
                .font(NordicFont.scaled(.caption2, weight: .semibold))
                .nordicTabular()
                .foregroundStyle(isHighlighted ? tint : palette.textSecondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(isHighlighted ? (softBackground ?? tint.opacity(0.14)) : palette.bgSurface)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(
                    isHighlighted ? (borderTint ?? tint.opacity(0.32)) : palette.borderHairline,
                    lineWidth: 1
                )
        )
    }
}

// MARK: - Sub-Screen Navigation Header

public struct NordicNavHeader<Trailing: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.nordicPalette) private var palette

    private let title: String
    private let backTitle: String
    private let trailing: Trailing

    public init(
        title: String,
        backTitle: String = "Home",
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.backTitle = backTitle
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: 8) {
            Button {
                dismiss()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(NordicFont.scaled(.subheadline, weight: .semibold))
                    Text(backTitle)
                        .font(NordicFont.scaled(.subheadline, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(palette.accentPine)
                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(NordicPressScaleStyle())
            .accessibilityLabel("Back to \(backTitle)")

            Spacer(minLength: 4)

            Text(title)
                .font(NordicFont.scaled(.callout, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)

            Spacer(minLength: 4)

            HStack {
                Spacer(minLength: 0)
                trailing
            }
            .frame(minWidth: 44, alignment: .trailing)
        }
        .padding(.horizontal, NordicSpacing.horizontalMargin)
        .padding(.top, 4)
        .padding(.bottom, 4)
    }
}

public extension NordicNavHeader where Trailing == EmptyView {
    init(title: String, backTitle: String = "Home") {
        self.init(title: title, backTitle: backTitle) {
            EmptyView()
        }
    }
}

// MARK: - Minimalist Battery Glyph

public struct NordicBatteryGlyph: View {
    @Environment(\.nordicPalette) private var palette

    public let socPercent: Int

    public init(socPercent: Int) {
        self.socPercent = socPercent
    }

    private var clampedFraction: CGFloat {
        CGFloat(min(100, max(0, socPercent))) / 100.0
    }

    public var body: some View {
        HStack(spacing: 1.5) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: NordicRadii.batteryOuter, style: .continuous)
                    .strokeBorder(palette.textSecondary, lineWidth: 1.5)

                GeometryReader { proxy in
                    let innerWidth = max(0, proxy.size.width)
                    if clampedFraction > 0 {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(palette.accentPine)
                            .frame(width: max(2, innerWidth * clampedFraction))
                            .animation(NordicAnimation.nordicEase(duration: 0.45), value: socPercent)
                    }
                }
                .padding(2)
            }
            .frame(width: 36, height: 16)

            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(palette.textSecondary)
                .frame(width: 2, height: 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(min(100, max(0, socPercent))) percent")
    }
}

// MARK: - Uppercase Section Header

public struct NordicSectionHeader: View {
    @Environment(\.nordicPalette) private var palette

    public let title: String
    public let trailing: String?

    public init(title: String, trailing: String? = nil) {
        self.title = title
        self.trailing = trailing
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title.uppercased())
                .font(NordicFont.scaled(.caption2, weight: .medium))
                .tracking(0.88)
                .foregroundStyle(palette.textTertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .accessibilityAddTraits(.isHeader)

            if let trailing {
                Spacer(minLength: 8)

                Text(trailing)
                    .font(NordicFont.scaled(.caption2, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                    .nordicTabular()
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }
}

// MARK: - Floating Toast Pill

public struct NordicToastView: View {
    @Environment(\.nordicPalette) private var palette

    public let toast: ToastNotification

    public init(toast: ToastNotification) {
        self.toast = toast
    }

    public var body: some View {
        Text(toast.message)
            .font(NordicFont.scaled(.caption, weight: .medium))
            .foregroundStyle(palette.textPrimary)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(
                Capsule(style: .continuous)
                    .fill(palette.bgElevated)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(palette.borderSubtle, lineWidth: 1)
            )
            .shadow(color: palette.toastShadowColor, radius: 14, x: 0, y: 8)
            .accessibilityLabel(toast.message)
    }
}

// MARK: - Cross-Platform Navigation Bar Hiding

public extension View {
    @ViewBuilder
    func nordicHideNavigationBar() -> some View {
        #if os(iOS)
        self
            .navigationBarBackButtonHidden(true)
            .toolbar(.hidden, for: .navigationBar)
        #else
        self
            .navigationBarBackButtonHidden(true)
            .toolbar(.hidden, for: .automatic)
        #endif
    }

    @ViewBuilder
    func nordicEnableInteractivePopGesture() -> some View {
        #if os(iOS)
        self.background(NordicInteractivePopGestureEnabler())
        #else
        self
        #endif
    }
}

#if os(iOS)
private struct NordicInteractivePopGestureEnabler: UIViewControllerRepresentable {
    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isUserInteractionEnabled = false
        controller.view.backgroundColor = .clear
        return controller
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        DispatchQueue.main.async {
            guard let navController = uiViewController.navigationController else { return }
            if context.coordinator.navigationController !== navController {
                context.coordinator.previousDelegate = navController.interactivePopGestureRecognizer?.delegate
                context.coordinator.navigationController = navController
            }
            navController.interactivePopGestureRecognizer?.isEnabled = true
            navController.interactivePopGestureRecognizer?.delegate = context.coordinator
        }
    }

    static func dismantleUIViewController(_ uiViewController: UIViewController, coordinator: Coordinator) {
        guard let navController = coordinator.navigationController else { return }
        if navController.interactivePopGestureRecognizer?.delegate === coordinator {
            navController.interactivePopGestureRecognizer?.delegate = coordinator.previousDelegate
        }
        coordinator.navigationController = nil
        coordinator.previousDelegate = nil
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        weak var navigationController: UINavigationController?
        weak var previousDelegate: UIGestureRecognizerDelegate?

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let navController = navigationController else { return false }
            return navController.viewControllers.count > 1 && navController.transitionCoordinator == nil
        }
    }
}
#endif

// MARK: - Asset Catalog Image Loader (iOS Bundle + macOS Local Preview)

public struct NordicAssetImage: View {
    public let name: String
    public let contentMode: ContentMode

    public init(_ name: String, contentMode: ContentMode = .fit) {
        self.name = name
        self.contentMode = contentMode
    }

    public var body: some View {
        #if os(macOS)
        if let nsImage = Self.loadMacImage(named: name) {
            Image(nsImage: nsImage)
                .resizable()
                .aspectRatio(contentMode: contentMode)
        } else {
            Image(name)
                .resizable()
                .aspectRatio(contentMode: contentMode)
        }
        #else
        Image(name)
            .resizable()
            .aspectRatio(contentMode: contentMode)
        #endif
    }

    public static func exists(named name: String) -> Bool {
        #if os(macOS)
        return loadMacImage(named: name) != nil
        #elseif canImport(UIKit)
        return UIImage(named: name) != nil
        #else
        return false
        #endif
    }

    #if os(macOS)
    private static let macCacheLock = NSLock()
    private nonisolated(unsafe) static var macImageCache: [String: NSImage] = [:]
    private nonisolated(unsafe) static var macMissingImages: Set<String> = []

    private static func loadMacImage(named name: String) -> NSImage? {
        macCacheLock.lock()
        if let cached = macImageCache[name] {
            macCacheLock.unlock()
            return cached
        }
        if macMissingImages.contains(name) {
            macCacheLock.unlock()
            return nil
        }
        macCacheLock.unlock()

        var resolved: NSImage?
        if let bundleImage = NSImage(named: name) {
            resolved = bundleImage
        } else {
            let relativePath = "Zeekr7X/Resources/Assets.xcassets/\(name).imageset/\(name).png"
            let candidates: [String] = [
                FileManager.default.currentDirectoryPath + "/" + relativePath,
                (Bundle.main.resourcePath ?? "") + "/Assets.xcassets/\(name).imageset/\(name).png",
                (Bundle.main.resourcePath ?? "") + "/\(name).png"
            ]
            for path in candidates where FileManager.default.fileExists(atPath: path) {
                if let image = NSImage(contentsOfFile: path) {
                    resolved = image
                    break
                }
            }
        }

        macCacheLock.lock()
        if let resolved {
            macImageCache[name] = resolved
        } else {
            macMissingImages.insert(name)
        }
        macCacheLock.unlock()
        return resolved
    }
    #endif
}

// MARK: - Temperature-Driven Seasonal Atmosphere & Top Edge Cap

public struct NordicSeasonalAtmosphereView: View {
    @Environment(\.nordicPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var isVisible = false
    public let season: NordicSeason

    private struct ParticleSeed {
        let x: Double
        let yOffset: Double
        let speed: Double
        let radius: Double
        let opacity: Double
        let swayAmp: Double
        let swayFreq: Double
        let phase: Double
        let colorIndex: Int
    }

    private static let seeds: [ParticleSeed] = (0..<32).map { i in
        func hash(_ n: Int) -> Double {
            let v = sin(Double(n) * 12.9898 + 78.233) * 43758.5453
            return v - floor(v)
        }
        return ParticleSeed(
            x: hash(i * 7 + 1),
            yOffset: hash(i * 7 + 2),
            speed: 0.032 + hash(i * 7 + 3) * 0.045,
            radius: 1.05 + hash(i * 7 + 4) * 1.65,
            opacity: 0.28 + hash(i * 7 + 5) * 0.56,
            swayAmp: 4.0 + hash(i * 7 + 6) * 10.0,
            swayFreq: 0.55 + hash(i * 7 + 7) * 0.85,
            phase: hash(i * 11 + 3) * .pi * 2.0,
            colorIndex: i % 3
        )
    }

    public init(season: NordicSeason) {
        self.season = season
    }

    public var body: some View {
        let isNight = palette.mode == .night

        ZStack {
            // Subtle seasonal ambient glow at top
            if season == .summer {
                RadialGradient(
                    stops: [
                        .init(color: Color(hex: 0xFBBF24, alpha: isNight ? 0.12 : 0.16), location: 0.0),
                        .init(color: Color.clear, location: 0.72)
                    ],
                    center: UnitPoint(x: 0.84, y: 0.08),
                    startRadius: 4,
                    endRadius: 240
                )
            } else if season == .winter {
                LinearGradient(
                    stops: [
                        .init(color: Color(hex: 0x93C5FD, alpha: isNight ? 0.08 : 0.10), location: 0.0),
                        .init(color: Color.clear, location: 0.55)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }

            let paletteColors = Self.particleColors(for: season, isNight: isNight)
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion || !isVisible || scenePhase != .active)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                Canvas { context, size in
                    for seed in Self.seeds {
                        let progress: Double
                        if season == .summer {
                            // Gentle upward floating sun motes
                            progress = 1.0 - ((t * seed.speed * 0.55 + seed.yOffset).truncatingRemainder(dividingBy: 1.0))
                        } else {
                            progress = (t * seed.speed + seed.yOffset).truncatingRemainder(dividingBy: 1.0)
                        }

                        let px = seed.x * size.width + sin(t * seed.swayFreq + seed.phase) * seed.swayAmp
                        let py = progress * size.height
                        let alpha = seed.opacity * (isNight ? 0.88 : 0.65)
                        let baseColor: Color
                        switch seed.colorIndex {
                        case 0: baseColor = paletteColors.0
                        case 1: baseColor = paletteColors.1
                        default: baseColor = paletteColors.2
                        }
                        let color = baseColor.opacity(alpha)

                        if season == .autumn {
                            // Delicate tilted autumn micro-leaf ellipse
                            var leafCtx = context
                            leafCtx.translateBy(x: px, y: py)
                            leafCtx.rotate(by: .radians(sin(t * 1.4 + seed.phase) * 0.75))
                            let rect = CGRect(x: -seed.radius * 1.35, y: -seed.radius * 0.65, width: seed.radius * 2.7, height: seed.radius * 1.3)
                            leafCtx.fill(Path(ellipseIn: rect), with: .color(color))
                        } else {
                            let d = seed.radius * 2.0
                            let rect = CGRect(x: px - seed.radius, y: py - seed.radius, width: d, height: d)
                            context.fill(Path(ellipseIn: rect), with: .color(color))
                        }
                    }
                }
            }
        }
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: .black, location: 0.12),
                    .init(color: .black, location: 0.62),
                    .init(color: .clear, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static let winterNightColors = (Color(hex: 0xF8FAFC), Color(hex: 0xDBEAFE), Color(hex: 0xCBD5E1))
    private static let winterFrostColors = (Color(hex: 0x7DD3FC), Color(hex: 0x93C5FD), Color(hex: 0x64748B))
    private static let springNightColors = (Color(hex: 0xD1FAE5), Color(hex: 0xECFDF5), Color(hex: 0xFDE2E4))
    private static let springFrostColors = (Color(hex: 0x34D399), Color(hex: 0xF9A8D4), Color(hex: 0x6EE7B7))
    private static let summerNightColors = (Color(hex: 0xFDE68A), Color(hex: 0xFEF3C7), Color(hex: 0xFCD34D))
    private static let summerFrostColors = (Color(hex: 0xF59E0B), Color(hex: 0xFBBF24), Color(hex: 0xD97706))
    private static let autumnNightColors = (Color(hex: 0xFB923C), Color(hex: 0xF59E0B), Color(hex: 0xEA580C))
    private static let autumnFrostColors = (Color(hex: 0xEA580C), Color(hex: 0xD97706), Color(hex: 0xB45309))

    private static func particleColors(for season: NordicSeason, isNight: Bool) -> (Color, Color, Color) {
        switch (season, isNight) {
        case (.winter, true): winterNightColors
        case (.winter, false): winterFrostColors
        case (.spring, true): springNightColors
        case (.spring, false): springFrostColors
        case (.summer, true): summerNightColors
        case (.summer, false): summerFrostColors
        case (.autumn, true): autumnNightColors
        case (.autumn, false): autumnFrostColors
        }
    }
}
