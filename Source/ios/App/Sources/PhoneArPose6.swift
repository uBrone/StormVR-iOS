import ARKit
import AVFoundation
import StormCore
import StormInput

/// 6DoF do CONTROLE (modo controle), porte de `ArPose6.kt`: a posição do celular vem do ARKit (câmera + IMU) no lugar do
/// ARCore e é enviada ao driver junto com a orientação. A câmera não é desenhada. Só funciona com o app na tela.
///
/// O referencial é fixado no RECENTRAR (topo do celular apontando para a frente), igual ao yaw do giroscópio. A conta
/// é a do original (`PhonePose6`); aqui só se lê a pose da câmera do ARKit.
final class PhoneArPose6: NSObject, ARSessionDelegate {
    private(set) var status = "6DoF: desligado"
    private let state: PhoneControllerState
    private let lock = NSLock()
    private var pose = PhonePose6()
    private var session: ARSession?
    private let queue = DispatchQueue(label: "StormVR-ControllerAR")

    init(state: PhoneControllerState) { self.state = state }

    /// Mapeamento dos eixos de posição escolhido no app (`st.pSrc`, `st.pInv`, `st.pScale`).
    func setMapping(src: [Int], inv: [Bool], scale: Float) {
        lock.lock(); pose.pSrc = src; pose.pInv = inv; pose.pScale = scale; lock.unlock()
    }

    func recenter() { lock.lock(); pose.recenter(); lock.unlock() }

    /// Chame com a permissão de câmera já concedida. Devolve false (e explica em `status`) se o ARKit não estiver disponível.
    func start() -> Bool {
        if session != nil { return true }
        guard ARWorldTrackingConfiguration.isSupported else { status = "6DoF indisponível: este aparelho não tem ARKit"; return false }
        let s = ARSession()
        s.delegate = self
        s.delegateQueue = queue
        session = s
        lock.lock(); pose.reset(); lock.unlock()
        state.position = nil
        status = "6DoF: iniciando (mova o celular devagar para o ARKit achar o ambiente)"
        s.run(Self.configuration(), options: [.resetTracking])
        return true
    }

    private static func configuration() -> ARWorldTrackingConfiguration {
        let c = ARWorldTrackingConfiguration()
        c.worldAlignment = .gravity                                   // y = cima, como o mundo do ARCore
        c.planeDetection = []
        c.isLightEstimationEnabled = false
        c.isAutoFocusEnabled = true
        return c
    }

    /// `onPause`: em segundo plano a câmera para, volta ao 3DoF.
    func pause() { if let s = session { state.position = nil; s.pause() } }
    func resume() { session?.run(Self.configuration()) }

    func stop() {
        session?.pause()
        session?.delegate = nil
        session = nil
        state.position = nil
        status = "6DoF: desligado"
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let cam = frame.camera
        guard case .normal = cam.trackingState else {
            status = "6DoF: perdeu o rastreamento (mova o celular devagar, com luz)"
            return
        }
        // Câmera do ARKit: eixos da imagem em paisagem (botão de início à direita): a borda de CIMA do celular é o −X da
        // câmera. Equivale ao `rotateVector(0, 1, 0)` do `displayOrientedPose` com a tela em retrato no original.
        let m = cam.transform
        let t = (m.columns.3.x, m.columns.3.y, m.columns.3.z)
        let tip = (-m.columns.0.x, -m.columns.0.y, -m.columns.0.z)
        lock.lock(); let p = pose.process(t: t, tip: tip); lock.unlock()
        if let p = p {
            state.position = p
            status = "6DoF: rastreando"
        } else {
            status = "6DoF: aponte o TOPO do celular para a frente (na horizontal) e toque em Recentrar"
        }
    }

    func sessionWasInterrupted(_ session: ARSession) { state.position = nil }
    func session(_ session: ARSession, didFailWithError error: Error) {
        state.position = nil
        status = "6DoF indisponível: " + error.localizedDescription
    }
}
