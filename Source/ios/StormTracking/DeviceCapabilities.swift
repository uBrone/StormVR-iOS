import ARKit
import CoreMotion
import Foundation

/// Recursos de hardware consultados nas APIs do sistema (nada é presumido).
public struct DeviceCapabilities: Equatable {
    /// ARKit world tracking (6DoF + câmera para as mãos). Falso no simulador.
    public let arWorldTracking: Bool
    /// Sensor de movimento combinado (base do 3DoF).
    public let deviceMotion: Bool
    /// Barômetro (extra de altura do 3DoF, HeadExtras.kt).
    public let barometer: Bool

    public static func current() -> DeviceCapabilities {
        DeviceCapabilities(
            arWorldTracking: ARWorldTrackingConfiguration.isSupported,
            deviceMotion: CMMotionManager().isDeviceMotionAvailable,
            barometer: CMAltimeter.isRelativeAltitudeAvailable()
        )
    }
}
