import Darwin
import Foundation
import StormCore

/// Reenvia ao PC (driver StormVR) os controles ESP32 ligados a ESTE iPhone por Bluetooth, como se estivessem no Wi-Fi
/// (porte de `BtForward.kt`): KbtPacket de 42 B (ou KbtPacketQ de 46 B no firmware com quatérnio); direita → 5555,
/// esquerda → 5558. Desligado, não envia nada e o controle vale só no app.
public final class BtForward {
    public static let shared = BtForward()

    private let lock = NSLock()
    private var _enabled = false, _host = ""
    public private(set) var sent = 0
    public private(set) var lastError = ""
    private var fd: Int32 = -1
    private var addr: sockaddr_in?
    private var addrHost = ""
    private var seq: [UInt16] = [0, 0]

    public var enabled: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _enabled }
        set { lock.lock(); _enabled = newValue; lock.unlock() }
    }
    public var host: String {
        get { lock.lock(); defer { lock.unlock() }; return _host }
        set { lock.lock(); _host = newValue; lock.unlock() }
    }

    /// Preferência "btfwd" do Android (padrão ligado), na suíte do app.
    public static var preference: Bool {
        get { UserDefaults.standard.object(forKey: "btfwd") == nil ? true : UserDefaults.standard.bool(forKey: "btfwd") }
        set { UserDefaults.standard.set(newValue, forKey: "btfwd") }
    }

    /// Analógico −1..1 de volta ao ADC de 12 bits, com a mesma conta (truncada) do original.
    static func adc(x jx: Float, y jy: Float) -> (UInt16, UInt16) {
        (UInt16(clamping: 2048 + Int(jx * 2047)), UInt16(clamping: 2048 - Int(jy * 2047)))
    }

    /// Pacote de ângulos (42 B): KBT_FLAG_CALIBRATED + mão.
    public static func packet(left: Bool, buttons: Int, jx: Float, jy: Float, roll: Float, pitch: Float, yaw: Float,
                              seq: UInt16, uptimeMs: UInt32) -> [UInt8] {
        let (ax, ay) = adc(x: jx, y: jy)
        return KbtPacket(seq: seq, buttons: UInt16(truncatingIfNeeded: buttons), joyX: ax, joyY: ay, rpy: KbtVec3(roll, pitch, yaw),
                         uptimeMs: uptimeMs, flags: Kbt.Flag.calibrated | (left ? Kbt.Flag.handLeft : 0)).encode()
    }

    /// Pacote de quatérnio (46 B): só o bit de gamepad vem da origem; carimbo = o do ESP32 quando houver.
    public static func packetQ(left: Bool, buttons: Int, jx: Float, jy: Float, quat: KbtQuat, srcFlags: UInt8,
                               seq: UInt16, uptimeMs: UInt32) -> [UInt8] {
        let (ax, ay) = adc(x: jx, y: jy)
        let fl = (srcFlags & Kbt.Flag.gamepad) | Kbt.Flag.calibrated | (left ? Kbt.Flag.handLeft : 0)
        return KbtPacketQ(seq: seq, buttons: UInt16(truncatingIfNeeded: buttons), joyX: ax, joyY: ay, quat: quat,
                          uptimeMs: uptimeMs, flags: fl).encode()
    }

    /// Chamado pelo ControllerHub a cada pacote Bluetooth; `left` = mão que o hub atribuiu.
    func onBle(left: Bool, buttons: Int, jx: Float, jy: Float, roll: Float, pitch: Float, yaw: Float,
               quat: KbtQuat? = nil, srcFlags: UInt8 = 0, tsMs: Int? = nil) {
        lock.lock(); defer { lock.unlock() }
        let h = _host.trimmingCharacters(in: .whitespaces)
        guard _enabled, !h.isEmpty else { return }
        if fd < 0 {
            fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            var tos: Int32 = 0x10
            if fd >= 0 { setsockopt(fd, IPPROTO_IP, IP_TOS, &tos, socklen_t(MemoryLayout<Int32>.size)) }
        }
        if addr == nil || addrHost != h {
            var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET)
            addr = inet_pton(AF_INET, h, &a.sin_addr) == 1 ? a : nil
            addrHost = h
        }
        guard fd >= 0, var a = addr else { lastError = fd < 0 ? "socket UDP" : "IP inválido: \(h)"; return }
        a.sin_port = (left ? Kbt.portPCLeft : Kbt.portPC).bigEndian
        let i = left ? 1 : 0
        let s = seq[i]; seq[i] &+= 1
        let nowMs = UInt32(truncatingIfNeeded: Int(ProcessInfo.processInfo.systemUptime * 1000))
        let bytes = quat.map { Self.packetQ(left: left, buttons: buttons, jx: jx, jy: jy, quat: $0, srcFlags: srcFlags, seq: s,
                                            uptimeMs: tsMs.map { UInt32(truncatingIfNeeded: $0) } ?? nowMs) }
            ?? Self.packet(left: left, buttons: buttons, jx: jx, jy: jy, roll: roll, pitch: pitch, yaw: yaw, seq: s, uptimeMs: nowMs)
        let n = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, bytes, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        if n < 0 { lastError = String(cString: strerror(errno)); close(fd); fd = -1; addr = nil } else { sent += 1 }
    }
}
