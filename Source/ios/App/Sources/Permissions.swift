import AVFoundation
import CoreBluetooth
import CoreMotion
import Foundation

/// Estado real das permissões do app, consultado nas APIs do sistema.
/// As descrições de uso estão no Info.plist (project.yml).
final class PermissionsModel: NSObject, ObservableObject, CBCentralManagerDelegate {
    @Published private(set) var camera = ""
    @Published private(set) var motion = ""
    @Published private(set) var bluetooth = ""

    private var central: CBCentralManager?
    private let altimeter = CMAltimeter()

    override init() {
        super.init()
        refresh()
    }

    func refresh() {
        camera = Self.describe(AVCaptureDevice.authorizationStatus(for: .video))
        motion = Self.describe(CMAltimeter.authorizationStatus())
        bluetooth = Self.describe(CBManager.authorization)
    }

    func requestCamera() {
        AVCaptureDevice.requestAccess(for: .video) { _ in DispatchQueue.main.async { self.refresh() } }
    }

    /// Movimento: o pedido aparece ao usar o barômetro (CMAltimeter), sensor que o
    /// StormVR usa nos extras do 3DoF. A leitura é interrompida logo em seguida.
    func requestMotion() {
        guard CMAltimeter.isRelativeAltitudeAvailable() else { motion = "barômetro indisponível neste aparelho"; return }
        altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] _, _ in
            self?.altimeter.stopRelativeAltitudeUpdates()
            self?.refresh()
        }
    }

    /// Bluetooth: criar o CBCentralManager mostra o pedido. Nenhuma busca é iniciada.
    func requestBluetooth() {
        if central == nil { central = CBCentralManager(delegate: self, queue: .main) }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) { refresh() }

    static func describe(_ s: AVAuthorizationStatus) -> String {
        switch s {
        case .authorized: return "permitida"
        case .denied: return "negada"
        case .restricted: return "restrita"
        case .notDetermined: return "ainda não pedida"
        @unknown default: return "desconhecida"
        }
    }

    static func describe(_ s: CMAuthorizationStatus) -> String {
        switch s {
        case .authorized: return "permitida"
        case .denied: return "negada"
        case .restricted: return "restrita"
        case .notDetermined: return "ainda não pedida"
        @unknown default: return "desconhecida"
        }
    }

    static func describe(_ s: CBManagerAuthorization) -> String {
        switch s {
        case .allowedAlways: return "permitida"
        case .denied: return "negada"
        case .restricted: return "restrita"
        case .notDetermined: return "ainda não pedida"
        @unknown default: return "desconhecida"
        }
    }
}
