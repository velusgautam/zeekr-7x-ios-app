import CoreGraphics
import Foundation

/// Normalized (0...1 in 16:9 studio image space) ellipse descriptor for ground contact shadows.
public struct GroundShadowEllipse: Sendable, Equatable {
    public let center: CGPoint
    public let size: CGSize
    public let rotationDegrees: Double
    public let opacity: Double

    public init(center: CGPoint, size: CGSize, rotationDegrees: Double = 0, opacity: Double) {
        self.center = center
        self.size = size
        self.rotationDegrees = rotationDegrees
        self.opacity = opacity
    }
}

/// Layered ground shadow stack anchored to the pixel-measured tire bottoms of each camera angle.
public struct VehicleGroundShadowSpec: Sendable, Equatable {
    public let ambientEllipses: [GroundShadowEllipse]
    public let underbodyEllipses: [GroundShadowEllipse]
    public let tireContacts: [GroundShadowEllipse]

    public init(
        ambientEllipses: [GroundShadowEllipse],
        underbodyEllipses: [GroundShadowEllipse],
        tireContacts: [GroundShadowEllipse]
    ) {
        self.ambientEllipses = ambientEllipses
        self.underbodyEllipses = underbodyEllipses
        self.tireContacts = tireContacts
    }
}

/// Single declarative geometry table per `VehicleCameraAngle`, replacing repeated switches
/// across `HeroStageView` overlays.
public struct VehicleAngleGeometry: Sendable {
    public let mistCenter: CGPoint
    public let mistSize: CGSize
    public let portSocketCenter: CGPoint
    public let sentryRingCenter: CGPoint
    public let sentryRingSize: CGSize
    public let cameraGlintPoints: [CGPoint]
    public let drlFlashCenters: [CGPoint]
    public let groundShadow: VehicleGroundShadowSpec

    public static func forAngle(_ angle: VehicleCameraAngle) -> VehicleAngleGeometry {
        switch angle {
        case .front34:
            return VehicleAngleGeometry(
                mistCenter: CGPoint(x: 0.44, y: 0.34),
                mistSize: CGSize(width: 0.56, height: 0.24),
                portSocketCenter: CGPoint(x: 0.72, y: 0.49),
                sentryRingCenter: CGPoint(x: 0.50, y: 0.80),
                sentryRingSize: CGSize(width: 0.88, height: 0.22),
                cameraGlintPoints: [CGPoint(x: 0.41, y: 0.44), CGPoint(x: 0.67, y: 0.41)],
                drlFlashCenters: [CGPoint(x: 0.27, y: 0.52), CGPoint(x: 0.48, y: 0.52)],
                groundShadow: VehicleGroundShadowSpec(
                    ambientEllipses: [
                        GroundShadowEllipse(
                            center: CGPoint(x: 0.505, y: 0.754),
                            size: CGSize(width: 0.78, height: 0.105),
                            rotationDegrees: -4.2,
                            opacity: 0.24
                        )
                    ],
                    underbodyEllipses: [
                        GroundShadowEllipse(
                            center: CGPoint(x: 0.525, y: 0.745),
                            size: CGSize(width: 0.60, height: 0.062),
                            rotationDegrees: -4.5,
                            opacity: 0.38
                        ),
                        GroundShadowEllipse(
                            center: CGPoint(x: 0.315, y: 0.758),
                            size: CGSize(width: 0.30, height: 0.048),
                            rotationDegrees: 7.0,
                            opacity: 0.32
                        )
                    ],
                    tireContacts: [
                        // Front-Right, Front-Left, Rear-Left tire tread bottoms
                        GroundShadowEllipse(
                            center: CGPoint(x: 0.228, y: 0.744),
                            size: CGSize(width: 0.125, height: 0.030),
                            opacity: 0.58
                        ),
                        GroundShadowEllipse(
                            center: CGPoint(x: 0.402, y: 0.775),
                            size: CGSize(width: 0.155, height: 0.036),
                            opacity: 0.68
                        ),
                        GroundShadowEllipse(
                            center: CGPoint(x: 0.790, y: 0.734),
                            size: CGSize(width: 0.145, height: 0.032),
                            opacity: 0.62
                        )
                    ]
                )
            )
        case .side:
            return VehicleAngleGeometry(
                mistCenter: CGPoint(x: 0.48, y: 0.34),
                mistSize: CGSize(width: 0.60, height: 0.22),
                portSocketCenter: CGPoint(x: 0.19, y: 0.47),
                sentryRingCenter: CGPoint(x: 0.50, y: 0.80),
                sentryRingSize: CGSize(width: 0.90, height: 0.18),
                cameraGlintPoints: [CGPoint(x: 0.58, y: 0.41)],
                drlFlashCenters: [CGPoint(x: 0.90, y: 0.51)],
                groundShadow: VehicleGroundShadowSpec(
                    ambientEllipses: [
                        GroundShadowEllipse(
                            center: CGPoint(x: 0.490, y: 0.764),
                            size: CGSize(width: 0.80, height: 0.085),
                            opacity: 0.20
                        )
                    ],
                    underbodyEllipses: [
                        GroundShadowEllipse(
                            center: CGPoint(x: 0.490, y: 0.759),
                            size: CGSize(width: 0.64, height: 0.048),
                            opacity: 0.34
                        )
                    ],
                    tireContacts: [
                        // Front and Rear tire tread bottoms
                        GroundShadowEllipse(
                            center: CGPoint(x: 0.238, y: 0.757),
                            size: CGSize(width: 0.155, height: 0.032),
                            opacity: 0.56
                        ),
                        GroundShadowEllipse(
                            center: CGPoint(x: 0.735, y: 0.760),
                            size: CGSize(width: 0.155, height: 0.032),
                            opacity: 0.56
                        )
                    ]
                )
            )
        case .rear34:
            return VehicleAngleGeometry(
                mistCenter: CGPoint(x: 0.56, y: 0.33),
                mistSize: CGSize(width: 0.54, height: 0.22),
                portSocketCenter: CGPoint(x: 0.31, y: 0.48),
                sentryRingCenter: CGPoint(x: 0.50, y: 0.80),
                sentryRingSize: CGSize(width: 0.86, height: 0.22),
                cameraGlintPoints: [],
                drlFlashCenters: [],
                groundShadow: VehicleGroundShadowSpec(
                    ambientEllipses: [
                        GroundShadowEllipse(
                            center: CGPoint(x: 0.505, y: 0.730),
                            size: CGSize(width: 0.70, height: 0.245),
                            rotationDegrees: 24.0,
                            opacity: 0.22
                        )
                    ],
                    underbodyEllipses: [
                        GroundShadowEllipse(
                            center: CGPoint(x: 0.475, y: 0.740),
                            size: CGSize(width: 0.54, height: 0.130),
                            rotationDegrees: 28.0,
                            opacity: 0.34
                        ),
                        GroundShadowEllipse(
                            center: CGPoint(x: 0.645, y: 0.832),
                            size: CGSize(width: 0.26, height: 0.064),
                            rotationDegrees: -22.0,
                            opacity: 0.32
                        )
                    ],
                    tireContacts: [
                        // Front-Left tire, Rear-Left tire, and Rear-Right bumper occlusion
                        GroundShadowEllipse(
                            center: CGPoint(x: 0.215, y: 0.564),
                            size: CGSize(width: 0.120, height: 0.032),
                            rotationDegrees: 14.0,
                            opacity: 0.52
                        ),
                        GroundShadowEllipse(
                            center: CGPoint(x: 0.550, y: 0.873),
                            size: CGSize(width: 0.160, height: 0.040),
                            opacity: 0.64
                        ),
                        GroundShadowEllipse(
                            center: CGPoint(x: 0.720, y: 0.818),
                            size: CGSize(width: 0.165, height: 0.040),
                            rotationDegrees: -24.0,
                            opacity: 0.46
                        )
                    ]
                )
            )
        }
    }
}
