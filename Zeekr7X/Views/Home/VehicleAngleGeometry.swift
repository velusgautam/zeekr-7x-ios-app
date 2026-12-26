import CoreGraphics
import Foundation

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
                drlFlashCenters: [CGPoint(x: 0.27, y: 0.52), CGPoint(x: 0.48, y: 0.52)]
            )
        case .side:
            return VehicleAngleGeometry(
                mistCenter: CGPoint(x: 0.48, y: 0.34),
                mistSize: CGSize(width: 0.60, height: 0.22),
                portSocketCenter: CGPoint(x: 0.19, y: 0.47),
                sentryRingCenter: CGPoint(x: 0.50, y: 0.80),
                sentryRingSize: CGSize(width: 0.90, height: 0.18),
                cameraGlintPoints: [CGPoint(x: 0.58, y: 0.41)],
                drlFlashCenters: [CGPoint(x: 0.90, y: 0.51)]
            )
        case .rear34:
            return VehicleAngleGeometry(
                mistCenter: CGPoint(x: 0.56, y: 0.33),
                mistSize: CGSize(width: 0.54, height: 0.22),
                portSocketCenter: CGPoint(x: 0.31, y: 0.48),
                sentryRingCenter: CGPoint(x: 0.50, y: 0.80),
                sentryRingSize: CGSize(width: 0.86, height: 0.22),
                cameraGlintPoints: [],
                drlFlashCenters: []
            )
        }
    }
}
