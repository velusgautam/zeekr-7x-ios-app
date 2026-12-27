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

/// Single declarative geometry table per `VehicleCameraAngle`, shared by `HeroStageView` overlays.
public struct VehicleAngleGeometry: Sendable {
    public let drlCenter: CGPoint
    public let drlSize: CGSize
    public let drlRotationDegrees: Double
    public let mistCenter: CGPoint
    public let portSocketCenter: CGPoint
    public let sentryRingCenter: CGPoint
    public let sentryRingSize: CGSize
    public let sentryRingRotationDegrees: Double
    public let cameraGlintPoints: [CGPoint]
    public let groundShadow: VehicleGroundShadowSpec

    public static func forAngle(_ angle: VehicleCameraAngle) -> VehicleAngleGeometry {
        switch angle {
        case .front34:
            return VehicleAngleGeometry(
                drlCenter: CGPoint(x: 0.28, y: 0.54),
                drlSize: CGSize(width: 0.34, height: 0.14),
                drlRotationDegrees: -4,
                mistCenter: CGPoint(x: 0.54, y: 0.27),
                portSocketCenter: CGPoint(x: 0.812, y: 0.448),
                sentryRingCenter: CGPoint(x: 0.50, y: 0.72),
                sentryRingSize: CGSize(width: 0.86, height: 0.19),
                sentryRingRotationDegrees: 0,
                cameraGlintPoints: [CGPoint(x: 0.544, y: 0.410)],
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
                drlCenter: CGPoint(x: 0.14, y: 0.50),
                drlSize: CGSize(width: 0.13, height: 0.11),
                drlRotationDegrees: -2,
                mistCenter: CGPoint(x: 0.52, y: 0.28),
                portSocketCenter: CGPoint(x: 0.752, y: 0.455),
                sentryRingCenter: CGPoint(x: 0.51, y: 0.71),
                sentryRingSize: CGSize(width: 0.90, height: 0.17),
                sentryRingRotationDegrees: 0,
                cameraGlintPoints: [CGPoint(x: 0.376, y: 0.420)],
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
                drlCenter: CGPoint(x: 0.34, y: 0.47),
                drlSize: CGSize(width: 0.34, height: 0.11),
                drlRotationDegrees: 5,
                mistCenter: CGPoint(x: 0.50, y: 0.27),
                portSocketCenter: CGPoint(x: 0.557, y: 0.578),
                sentryRingCenter: CGPoint(x: 0.505, y: 0.61),
                sentryRingSize: CGSize(width: 0.96, height: 0.46),
                sentryRingRotationDegrees: 22.0,
                cameraGlintPoints: [],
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
