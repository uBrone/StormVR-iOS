import CoreMotion
import Darwin
import Foundation
import StormCore

/// Orientação do celular usado como controle 3DoF (porte de `PhoneOrientation.kt`): a "ponta" é a borda de cima.
/// yaw + = esquerda (relativo ao recentrar), pitch + = cima, roll + = lado direito para cima — a convenção do ESP32.
public struct PhoneAngles: Equatable {
    public var roll: Float = 0, pitch: Float = 0, yaw: Float = 0
    public init(roll: Float = 0, pitch: Float = 0, yaw: Float = 0) { self.roll = roll; self.pitch = pitch; self.yaw = yaw }

    /// `r`: matriz aparelho → mundo (z para cima), por linhas (como `getRotationMatrixFromVector`). `psi0` = rumo do recentrar.
    public static func from(r: [Double], psi0: Double) -> (PhoneAngles, psi: Double) {
        let fx = r[1], fy = r[4], fz = r[7]                        // eixo Y do celular (ponta) no mundo
        let psi = atan2(fy, fx) * 180 / .pi
        var y = psi - psi0
        while y > 180 { y -= 360 }
        while y < -180 { y += 360 }
        let pitch = asin(min(max(fz, -1), 1)) * 180 / .pi
        let len = (fx * fx + fy * fy).squareRoot()
        var roll = 0.0
        if len > 1e-3 { let r0x = fy / len, r0y = -fx / len; roll = atan2(r[6], r[0] * r0x + r[3] * r0y) * 180 / .pi }
        return (PhoneAngles(roll: Float(roll), pitch: Float(pitch), yaw: Float(y)), psi)
    }

    /// Matriz aparelho → mundo a partir do quatérnio do CoreMotion. A linha 2 (eixo z do mundo visto no aparelho)
    /// precisa ser −gravidade: escolhe a convenção (a matriz ou a transposta) que concorda, como o motor da cabeça.
    public static func deviceToWorld(qw: Double, qx: Double, qy: Double, qz: Double, gravity g: (Double, Double, Double)) -> [Double] {
        let m = [1 - 2 * (qy * qy + qz * qz), 2 * (qx * qy - qw * qz), 2 * (qx * qz + qw * qy),
                 2 * (qx * qy + qw * qz), 1 - 2 * (qx * qx + qz * qz), 2 * (qy * qz - qw * qx),
                 2 * (qx * qz - qw * qy), 2 * (qy * qz + qw * qx), 1 - 2 * (qx * qx + qy * qy)]
        let t = [m[0], m[3], m[6], m[1], m[4], m[7], m[2], m[5], m[8]]
        func err(_ a: [Double]) -> Double { (a[6] + g.0) * (a[6] + g.0) + (a[7] + g.1) * (a[7] + g.1) + (a[8] + g.2) * (a[8] + g.2) }
        return err(m) <= err(t) ? m : t
    }
}

/// Estado do controle do celular juntando as fontes (toque na tela, gamepad e a posição 6DoF) — `CtlState.kt` (sem os
/// botões de volume, que o iOS não entrega aos apps: LIMITATIONS L-07).
public final class PhoneControllerState {
    private let lock = NSLock()
    private var _pad = (bits: 0, x: Float(0), y: Float(0))
    private var _gp = (bits: 0, x: Float(0), y: Float(0))
    private var _pos: KbtVec3?
    public init() {}
    /// 6DoF: deslocamento do celular desde o recentrar (m): frente, esquerda, cima; `nil` = sem posição (`hasPos = false`).
    public var position: KbtVec3? {
        get { lock.lock(); defer { lock.unlock() }; return _pos }
        set { lock.lock(); _pos = newValue; lock.unlock() }
    }
    public var hasPos: Bool { position != nil }
    public func setPad(bits: Int, x: Float, y: Float) { lock.lock(); _pad = (bits, x, y); lock.unlock() }
    public func setGamepad(bits: Int, x: Float, y: Float) { lock.lock(); _gp = (bits, x, y); lock.unlock() }
    public var bits: Int { lock.lock(); defer { lock.unlock() }; return (_pad.bits | _gp.bits) & 0xFFFF }
    public var x: Float { lock.lock(); defer { lock.unlock() }; return abs(_pad.x) >= abs(_gp.x) ? _pad.x : _gp.x }
    public var y: Float { lock.lock(); defer { lock.unlock() }; return abs(_pad.y) >= abs(_gp.y) ? _pad.y : _gp.y }
}

/// Posição do celular-controle pela câmera dele (`ArPose6.process`): referencial fixado no Recentrar (topo do celular
/// para a frente), deslocamento frente/esquerda/cima, suavização adaptativa e o mapeamento de eixos escolhido no app.
public struct PhonePose6 {
    /// Mapeamento (`pSrc`, `pInv`, `pScale`): saída[i] = entrada[pSrc[i]] × escala, invertida se pInv[i].
    public var pSrc: [Int] = [0, 1, 2]
    public var pInv: [Bool] = [false, false, false]
    public var pScale: Float = 1
    private var ref: (Float, Float, Float) = (0, 0, 0)
    private var refHead = 0.0
    private var refSet = false
    private var recenterReq = true
    private var sm: [Float] = [0, 0, 0]
    private var smInit = false

    public init() {}
    public mutating func recenter() { recenterReq = true; refSet = false }
    public mutating func reset() { recenterReq = true; refSet = false; smInit = false }

    /// `t` = posição e `tip` = borda de cima do celular no mundo da câmera (y = cima, como no ARCore e no ARKit).
    /// Devolve a posição de saída, ou `nil` se o recentrar ainda espera o celular apontado para a frente.
    public mutating func process(t: (Float, Float, Float), tip f: (Float, Float, Float)) -> KbtVec3? {
        let fx = f.0, fy = -f.2                                     // (x, y cima, z) -> (X = x, Y = -z, Z = y)
        let hl = (fx * fx + fy * fy).squareRoot()
        let px = t.0, py = -t.2, pz = t.1
        if recenterReq || !refSet {
            if hl < 0.35 { return nil }
            ref = (px, py, pz); refHead = atan2(Double(fy), Double(fx)); refSet = true; recenterReq = false; smInit = false
        }
        let dx = px - ref.0, dy = py - ref.1, du = pz - ref.2
        let ch = Float(cos(refHead)), sh = Float(sin(refHead))
        let tmp: [Float] = [dx * ch + dy * sh, -dx * sh + dy * ch, du]   // frente, esquerda, cima
        if !smInit { sm = tmp; smInit = true } else {
            let e0 = Double(tmp[0] - sm[0]), e1 = Double(tmp[1] - sm[1]), e2 = Double(tmp[2] - sm[2])
            let err = (e0 * e0 + e1 * e1 + e2 * e2).squareRoot()
            let a = Float(min(max(0.25 + err * 18.0, 0.25), 1.0))      // parado = firme, em movimento = quase sem atraso
            for i in 0..<3 { sm[i] += (tmp[i] - sm[i]) * a }
        }
        func out(_ i: Int) -> Float { sm[min(max(pSrc[i], 0), 2)] * pScale * (pInv[i] ? -1 : 1) }
        return KbtVec3(out(0), out(1), out(2))
    }
}

/// Celular como controle (ControllerActivity + ControllerSender + PhoneOrientation): KbtPacket de 42 bytes a 100 Hz
/// para cada destino (PC = driver; celular do headset = Sala VR), porta 5555 (direita) ou 5558 (esquerda).
public final class PhoneControllerSender {
    public struct Config: Equatable {
        public var destinations: [String]
        public var leftHand: Bool
        public var hz: Int = 100
        public var axSrc: [Int] = [0, 1, 2]                   // saída (roll, pitch, yaw) ← entrada (0 roll, 1 pitch, 2 yaw)
        public var axInv: [Bool] = [false, false, false]
        public init(destinations: [String], leftHand: Bool) { self.destinations = destinations; self.leftHand = leftHand }
    }

    public let state: PhoneControllerState
    private let config: Config
    private let motion = CMMotionManager()
    private let lock = NSLock()
    private var angles: PhoneAngles?
    private var psi0 = 0.0
    private var haveRef = false
    private var recenterReq = false
    private var running = false
    private var seq: UInt16 = 0
    private var fd: Int32 = -1
    private var targets: [sockaddr_in] = []
    private var pcIndex = -1                                    // destino que é o PC (o 1º da lista), se o IP for válido
    private var thread: Thread?
    public private(set) var sent: UInt64 = 0
    public private(set) var rateHz: Float = 0
    public private(set) var lastError = ""

    public init(config: Config, state: PhoneControllerState) { self.config = config; self.state = state }

    public var currentAngles: PhoneAngles? { lock.lock(); defer { lock.unlock() }; return angles }
    public func recenter() { lock.lock(); recenterReq = true; lock.unlock() }

    /// Pacote do instante (`ControllerSender.run`): eixos escolhidos/invertidos; analógico como o ADC do ESP32.
    public static func packet(bits: Int, x: Float, y: Float, angles a: PhoneAngles, config c: Config, uptimeMs: UInt32, hasPos: Bool = false) -> KbtPacket {
        let e = [a.roll, a.pitch, a.yaw]
        var o = [Float](repeating: 0, count: 3)
        for k in 0..<3 { let v = e[min(max(c.axSrc[k], 0), 2)]; o[k] = c.axInv[k] ? -v : v }
        let jx = UInt16(truncatingIfNeeded: 2048 + Int(x * 2047)), jy = UInt16(truncatingIfNeeded: 2048 - Int(y * 2047))
        return KbtPacket(buttons: UInt16(bits & 0xFFFF), joyX: jx, joyY: jy, rpy: KbtVec3(o[0], o[1], o[2]), gyro: .zero,
                         uptimeMs: uptimeMs, rssi: 0, flags: Kbt.Flag.calibrated | (c.leftHand ? Kbt.Flag.handLeft : 0) | (hasPos ? Kbt.Flag.pos : 0))
    }

    /// Bytes para cada destino (`ControllerSender.run`): com posição, o PC (1º destino) recebe 54 B e o celular do headset
    /// os 42 B iniciais (com a mesma bandeira de posição, como no original).
    public static func datagrams(_ p: KbtPacket, pos: KbtVec3?, targets: Int, pcIndex: Int = 0) -> [[UInt8]] {
        let base = p.encode()
        guard let pos = pos else { return Array(repeating: base, count: targets) }
        let full = KbtPacketP(base: p, pos: pos).encode()
        return (0..<targets).map { $0 == pcIndex ? full : base }
    }

    /// Começa sensores e envio; devolve um erro legível se não der.
    public func start() -> String? {
        guard motion.isDeviceMotionAvailable else { return "Sensores de movimento indisponíveis" }
        targets = []; pcIndex = -1
        for (i, ip) in config.destinations.enumerated() {
            var a = sockaddr_in()
            a.sin_family = sa_family_t(AF_INET); a.sin_port = (config.leftHand ? Kbt.portPCLeft : Kbt.portPC).bigEndian
            guard inet_pton(AF_INET, ip.trimmingCharacters(in: .whitespaces), &a.sin_addr) == 1 else { continue }
            if i == 0 { pcIndex = targets.count }
            targets.append(a)
        }
        guard !targets.isEmpty else { return "Informe ao menos um IP válido (PC e/ou celular do headset)" }
        fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return "Falha ao abrir o socket UDP" }
        var tos: Int32 = 0x10
        setsockopt(fd, IPPROTO_IP, IP_TOS, &tos, socklen_t(MemoryLayout<Int32>.size))
        motion.deviceMotionUpdateInterval = 1 / 200
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: OperationQueue()) { [weak self] dm, _ in
            guard let self = self, let dm = dm else { return }
            let q = dm.attitude.quaternion
            let r = PhoneAngles.deviceToWorld(qw: q.w, qx: q.x, qy: q.y, qz: q.z, gravity: (dm.gravity.x, dm.gravity.y, dm.gravity.z))
            self.lock.lock()
            let fx = r[1], fy = r[4]
            if !self.haveRef || self.recenterReq { self.psi0 = atan2(fy, fx) * 180 / .pi; self.haveRef = true; self.recenterReq = false }
            self.angles = PhoneAngles.from(r: r, psi0: self.psi0).0
            self.lock.unlock()
        }
        lock.lock(); running = true; lock.unlock()
        let t = Thread { [weak self] in self?.loop() }
        t.name = "StormVR-ControllerSender"; t.qualityOfService = .userInteractive
        thread = t; t.start()
        return nil
    }

    private var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }

    private func loop() {
        let period = 1.0 / Double(min(max(config.hz, 20), 200))
        var next = ProcessInfo.processInfo.systemUptime, winStart = next, winCount = 0
        while isRunning {
            if let a = currentAngles {
                let pos = state.position
                var p = Self.packet(bits: state.bits, x: state.x, y: state.y, angles: a, config: config,
                                    uptimeMs: UInt32(truncatingIfNeeded: Int(ProcessInfo.processInfo.systemUptime * 1000)), hasPos: pos != nil)
                p.seq = seq; seq &+= 1
                let all = Self.datagrams(p, pos: pos, targets: targets.count, pcIndex: pcIndex)
                for (k, var t) in targets.enumerated() {
                    let bytes = all[k]
                    let n = withUnsafePointer(to: &t) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, bytes, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
                    if n < 0 { lastError = String(cString: strerror(errno)) }
                }
                sent &+= 1; winCount += 1
            }
            let now = ProcessInfo.processInfo.systemUptime
            if now - winStart >= 1 { rateHz = Float(Double(winCount) / (now - winStart)); winCount = 0; winStart = now }
            next += period
            let wait = next - ProcessInfo.processInfo.systemUptime
            if wait > 0 { Thread.sleep(forTimeInterval: wait) } else if wait < -period * 5 { next = ProcessInfo.processInfo.systemUptime }
        }
        if fd >= 0 { close(fd); fd = -1 }
    }

    public func stop() {
        motion.stopDeviceMotionUpdates()
        lock.lock(); running = false; lock.unlock()
    }
}
