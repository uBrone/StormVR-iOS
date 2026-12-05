import CoreBluetooth
import Darwin
import Foundation
import StormCore

/// Estado de UM controle 3DoF (ESP32 por Bluetooth/Wi-Fi ou outro celular) — `ControllerState` do Android.
public final class ControllerState {
    private let lock = NSLock()
    private var _lastRx = -10.0
    public private(set) var buttons = 0
    public private(set) var joyX: Float = 0          // -1..1 (+ = direita)
    public private(set) var joyY: Float = 0          // -1..1 (+ = cima)
    public private(set) var roll: Float = 0          // graus
    public private(set) var pitch: Float = 0         // graus (+ = cima)
    public private(set) var yaw: Float = 0           // graus (+ = esquerda)
    public private(set) var source = ""

    public init() {}

    /// Ativo = recebeu algo nos últimos 600 ms.
    public func active(now: Double = ProcessInfo.processInfo.systemUptime) -> Bool { lock.lock(); defer { lock.unlock() }; return now - _lastRx < 0.6 }

    func set(buttons: Int, jx: Float, jy: Float, roll: Float, pitch: Float, yaw: Float, source: String, now: Double) {
        lock.lock()
        self.buttons = buttons; joyX = jx; joyY = jy; self.roll = roll; self.pitch = pitch; self.yaw = yaw; self.source = source; _lastRx = now
        lock.unlock()
    }

    func clear() { lock.lock(); _lastRx = -10; lock.unlock() }
}

/// Junta os controles que o app enxerga (direita e esquerda, em qualquer combinação) — porte de `ControllerHub.kt`.
/// Cada fonte (endereço Bluetooth ou IP:porta UDP) tem uma chave; a mão vem do pacote; se duas pedem a mesma mão, a
/// segunda vai para a livre. Uma fonte mantém a mão enquanto ativa.
public final class ControllerHub {
    public static let shared: ControllerHub = { let h = ControllerHub(); h.forward = BtForward.shared; return h }()

    public let right = ControllerState()
    public let left = ControllerState()
    public var swapHands = false
    public private(set) var bleStatus = "Bluetooth: parado"
    private var owner: [String?] = [nil, nil]            // [0] direita, [1] esquerda
    private let lock = NSLock()
    private var udp: ControllerUdpReceiver?
    private var ble: BleControllerCentral?

    public init() {}

    public func hand(left isLeft: Bool) -> ControllerState { isLeft ? left : right }
    private func slot(_ i: Int) -> ControllerState { i == 1 ? left : right }

    /// Devolve a mão usada (false = direita, true = esquerda) ou nil se descartado (as duas mãos ocupadas).
    @discardableResult
    public func submit(key: String, wantLeft: Bool, buttons: Int, jx: Float, jy: Float, roll: Float, pitch: Float, yaw: Float,
                       source: String, now: Double = ProcessInfo.processInfo.systemUptime) -> Bool? {
        lock.lock(); defer { lock.unlock() }
        let want = wantLeft != swapHands ? 1 : 0
        func free(_ i: Int) -> Bool { owner[i] == nil || !slot(i).active(now: now) }
        var s = owner[0] == key ? 0 : owner[1] == key ? 1 : -1
        if s < 0 {
            s = free(want) ? want : free(1 - want) ? 1 - want : -1
            if s < 0 { return nil }
            owner[s] = key
        } else if s != want && free(want) {                   // o controle mudou de mão e a outra está livre
            owner[s] = nil; s = want; owner[s] = key
        }
        slot(s).set(buttons: buttons, jx: jx, jy: jy, roll: roll, pitch: pitch, yaw: yaw, source: source, now: now)
        return s == 1
    }

    public func release(key: String) { lock.lock(); for i in 0..<2 where owner[i] == key { owner[i] = nil }; lock.unlock() }

    public func summary(now: Double = ProcessInfo.processInfo.systemUptime) -> String {
        (right.active(now: now) ? "direita: " + right.source : "direita: —") + "  |  " + (left.active(now: now) ? "esquerda: " + left.source : "esquerda: —")
    }

    /// Começa a ouvir o UDP (5555/5558) e o Bluetooth LE.
    public func start(bluetooth: Bool = true) {
        if let f = forward { f.host = StormSettings().host; f.enabled = BtForward.preference }      // reenvio ao PC (Prefs.btForward)
        if udp == nil { let u = ControllerUdpReceiver(hub: self); udp = u; u.start() }
        if bluetooth && ble == nil { ble = BleControllerCentral(hub: self) { [weak self] s in self?.bleStatus = s } }
    }

    public func stop() {
        udp?.stop(); udp = nil
        ble?.stop(); ble = nil
        lock.lock(); owner = [nil, nil]; lock.unlock()
        right.clear(); left.clear()
        bleStatus = "Bluetooth: parado"
    }

    // MARK: pacotes (mesmas regras do Android)

    /// Quatérnio (w,x,y,z) → roll, pitch, yaw em graus (Z-Y-X, convenção do firmware).
    public static func quatToEuler(w: Float, x: Float, y: Float, z: Float) -> (roll: Float, pitch: Float, yaw: Float) {
        let d = 180 / Double.pi
        let (w, x, y, z) = (Double(w), Double(x), Double(y), Double(z))
        let roll = atan2(2 * (w * x + y * z), 1 - 2 * (x * x + y * y)) * d
        let pitch = asin(min(max(2 * (w * y - z * x), -1), 1)) * d
        let yaw = atan2(2 * (w * z + x * y), 1 - 2 * (y * y + z * z)) * d
        return (Float(roll), Float(pitch), Float(yaw))
    }

    static func joy(_ jx: UInt16, _ jy: UInt16) -> (Float, Float) { ((Float(jx) - 2048) / 2048, (2048 - Float(jy)) / 2048) }

    /// Datagrama das portas de controle (`ControllerUdp.listen`): 46 B = KBQ1, 42 B = KBT1; o resto é ignorado.
    @discardableResult
    public func ingestUdp(_ b: [UInt8], ip: String, port: UInt16, now: Double = ProcessInfo.processInfo.systemUptime) -> Bool? {
        let forceLeft = port == Kbt.portPCLeft
        if b.count == Kbt.Size.packetQ, let p = try? KbtPacketQ.decode(b) {
            let (jx, jy) = Self.joy(p.joyX, p.joyY)
            let e = Self.quatToEuler(w: p.quat.w, x: p.quat.x, y: p.quat.y, z: p.quat.z)
            return submit(key: "udp:\(ip):\(port)", wantLeft: forceLeft || p.flags & Kbt.Flag.handLeft != 0, buttons: Int(p.buttons),
                          jx: jx, jy: jy, roll: e.roll, pitch: e.pitch, yaw: e.yaw, source: "ESP32 Wi-Fi", now: now)
        }
        guard b.count == Kbt.Size.packet, let p = try? KbtPacket.decode(b) else { return nil }
        let (jx, jy) = Self.joy(p.joyX, p.joyY)
        let esp = p.rssi != 0 || p.gyro.x != 0 || p.gyro.y != 0 || p.gyro.z != 0     // o ESP32 manda RSSI/giroscópio; o celular, zeros
        return submit(key: "udp:\(ip):\(port)", wantLeft: forceLeft || p.flags & Kbt.Flag.handLeft != 0, buttons: Int(p.buttons),
                      jx: jx, jy: jy, roll: p.rpy.x, pitch: p.rpy.y, yaw: p.rpy.z, source: esp ? "ESP32 Wi-Fi" : "celular Wi-Fi", now: now)
    }

    /// Notificação BLE (`BleController.parse`): ≥ 16 B = quatérnio int16 (KbtBlePacketQ); ≥ 14 B = ângulos × 100.
    @discardableResult
    public func ingestBle(_ v: [UInt8], id: String, now: Double = ProcessInfo.processInfo.systemUptime) -> Bool? {
        guard v.count >= 14 else { return nil }
        func u16(_ o: Int) -> UInt16 { UInt16(v[o]) | UInt16(v[o + 1]) << 8 }
        func i16(_ o: Int) -> Int16 { Int16(bitPattern: u16(o)) }
        let buttons = Int(u16(0))
        let (jx, jy) = Self.joy(u16(2), u16(4))
        if v.count >= 16 {
            let q = KbtQuat(w: Float(i16(6)) / 32767, x: Float(i16(8)) / 32767, y: Float(i16(10)) / 32767, z: Float(i16(12)) / 32767)
            let e = Self.quatToEuler(w: q.w, x: q.x, y: q.y, z: q.z)
            let ts = v.count >= 18 ? unwrapT16(id, Int(u16(16))) : nil
            let h = submit(key: "ble:\(id)", wantLeft: v[14] & Kbt.Flag.handLeft != 0, buttons: buttons, jx: jx, jy: jy,
                           roll: e.roll, pitch: e.pitch, yaw: e.yaw, source: "ESP32 Bluetooth", now: now)
            if let h = h { forward?.onBle(left: h, buttons: buttons, jx: jx, jy: jy, roll: e.roll, pitch: e.pitch, yaw: e.yaw,
                                          quat: q, srcFlags: v[14], tsMs: ts) }
            return h
        }
        let r = Float(i16(6)) / 100, p = Float(i16(8)) / 100, y = Float(i16(10)) / 100
        let h = submit(key: "ble:\(id)", wantLeft: v[12] & Kbt.Flag.handLeft != 0, buttons: buttons, jx: jx, jy: jy,
                       roll: r, pitch: p, yaw: y, source: "ESP32 Bluetooth", now: now)
        if let h = h { forward?.onBle(left: h, buttons: buttons, jx: jx, jy: jy, roll: r, pitch: p, yaw: y) }   // opcional: reenvia ao PC
        return h
    }

    /// Reenvio ao PC dos controles Bluetooth (`BtForward`); nil = não reenvia (testes).
    public var forward: BtForward?
    private var t16Last: [String: Int] = [:], t16Hi: [String: Int] = [:]
    /// millis() do ESP32 vem com 16 bits (dá a volta a cada 65 s): desenrola para um contador crescente (`unwrapT16`).
    func unwrapT16(_ id: String, _ t16: Int) -> Int {
        var hi = t16Hi[id] ?? 0
        if let prev = t16Last[id], t16 < prev - 30000 { hi += 65536 }
        t16Last[id] = t16; t16Hi[id] = hi
        return hi + t16
    }
}

/// Escuta 5555 (direita/legado) e 5558 (esquerda) — `ControllerUdp`. Sockets BSD com timeout curto, uma thread por porta.
final class ControllerUdpReceiver {
    private weak var hub: ControllerHub?
    private var fds: [Int32] = []
    private let lock = NSLock()
    private var running = false

    init(hub: ControllerHub) { self.hub = hub }

    func start() {
        lock.lock(); running = true; lock.unlock()
        for port in [Kbt.portPC, Kbt.portPCLeft] {
            let t = Thread { [weak self] in self?.listen(port) }
            t.name = "StormVR-ControllerUdp-\(port)"
            t.start()
        }
    }

    func stop() {
        lock.lock(); running = false; let f = fds; fds = []; lock.unlock()
        f.forEach { _ = Darwin.shutdown($0, SHUT_RDWR); close($0) }
    }

    private var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return running }

    private func listen(_ port: UInt16) {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &one, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 0, tv_usec: 250_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET); addr.sin_port = port.bigEndian; addr.sin_addr = in_addr(s_addr: INADDR_ANY)
        let ok = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard ok == 0 else { close(fd); return }                        // porta ocupada: o resto continua (toque, Bluetooth)
        lock.lock(); fds.append(fd); lock.unlock()
        var buf = [UInt8](repeating: 0, count: 128)
        while isRunning {
            var from = sockaddr_in(); var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buf, buf.count, 0, $0, &len) }
            }
            if n <= 0 { continue }
            var ipb = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            var a = from.sin_addr
            inet_ntop(AF_INET, &a, &ipb, socklen_t(INET_ADDRSTRLEN))
            hub?.ingestUdp(Array(buf[0..<n]), ip: String(cString: ipb), port: port)
        }
    }
}

/// Controles ESP32 por Bluetooth LE (CoreBluetooth no lugar do BluetoothGatt) — `BleController.kt`: procura pelo serviço
/// do StormVR, conecta (até dois), assina as notificações da característica de dados e reconecta sozinho.
final class BleControllerCentral: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private weak var hub: ControllerHub?
    private var central: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private let status: (String) -> Void
    private let service = CBUUID(string: Kbt.bleServiceUUID)
    private let data = CBUUID(string: Kbt.bleDataUUID)
    private var running = true
    private let queue = DispatchQueue(label: "StormVR-BLE")

    init(hub: ControllerHub, status: @escaping (String) -> Void) {
        self.hub = hub; self.status = status
        super.init()
        central = CBCentralManager(delegate: self, queue: queue)
    }

    func stop() {
        queue.async { [self] in
            running = false
            central.stopScan()
            peripherals.values.forEach { central.cancelPeripheralConnection($0) }
            peripherals = [:]
        }
    }

    private func scan() {
        guard running, central.state == .poweredOn, peripherals.count < 2 else { return }
        central.scanForPeripherals(withServices: [service], options: nil)
        status("Bluetooth: procurando controles (\(peripherals.count) conectado(s))")
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn: scan()
        case .unauthorized: status("Bluetooth: sem permissão (Ajustes › StormVR › Bluetooth)")
        case .poweredOff: status("Bluetooth: desligado")
        default: status("Bluetooth: indisponível")
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        guard peripherals[p.identifier] == nil else { return }
        peripherals[p.identifier] = p
        p.delegate = self
        c.connect(p, options: nil)
        if peripherals.count >= 2 { c.stopScan() }
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) { p.discoverServices([service]) }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) { drop(p) }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) { drop(p) }

    private func drop(_ p: CBPeripheral) {
        peripherals[p.identifier] = nil
        hub?.release(key: "ble:\(p.identifier.uuidString)")
        if running { central.stopScan(); queue.asyncAfter(deadline: .now() + 1) { [weak self] in self?.scan() } }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = p.services?.first(where: { $0.uuid == service }) else { status("Serviço do StormVR não encontrado"); central.cancelPeripheralConnection(p); return }
        p.discoverCharacteristics([data], for: s)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        guard let ch = s.characteristics?.first(where: { $0.uuid == data }) else { return }
        p.setNotifyValue(true, for: ch)
        status("Bluetooth: \(peripherals.count) controle(s) conectado(s)")
        scan()                                                                       // procura o segundo controle
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard let v = ch.value else { return }
        hub?.ingestBle([UInt8](v), id: p.identifier.uuidString)
    }
}
