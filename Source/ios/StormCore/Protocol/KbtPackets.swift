import Foundation

/// Pacotes do protocolo StormVR (`Source/pc_driver/common/protocol.h`). Cada tipo tem `encode()` e `decode(_:)`
/// explícitos, campo a campo, little-endian, sem padding. `decode` aplica as mesmas regras de descarte do driver
/// para o formato (tamanho EXATO e magic); regras de conteúdo (quaternion, sequência) ficam em `KbtDriverRules`.

// MARK: - KbtPacket (42 B): controle -> PC

public struct KbtPacket: Equatable {
    public var seq: UInt16
    public var buttons: UInt16
    public var joyX: UInt16
    public var joyY: UInt16
    public var rpy: KbtVec3          // graus: roll, pitch, yaw
    public var gyro: KbtVec3         // graus/s
    public var uptimeMs: UInt32
    public var rssi: Int8
    public var flags: UInt8

    public init(seq: UInt16 = 0, buttons: UInt16 = 0, joyX: UInt16 = 2048, joyY: UInt16 = 2048,
                rpy: KbtVec3 = .zero, gyro: KbtVec3 = .zero, uptimeMs: UInt32 = 0, rssi: Int8 = 0, flags: UInt8 = 0) {
        self.seq = seq; self.buttons = buttons; self.joyX = joyX; self.joyY = joyY
        self.rpy = rpy; self.gyro = gyro; self.uptimeMs = uptimeMs; self.rssi = rssi; self.flags = flags
    }

    func write(_ w: inout LEWriter) {
        w.u32(Kbt.magic); w.u16(seq); w.u16(buttons); w.u16(joyX); w.u16(joyY)
        w.vec3(rpy); w.vec3(gyro); w.u32(uptimeMs); w.i8(rssi); w.u8(flags)
    }

    static func read(_ r: inout LEReader) -> KbtPacket {
        _ = r.u32()
        let seq = r.u16(), buttons = r.u16(), jx = r.u16(), jy = r.u16()
        let rpy = r.vec3(), gyro = r.vec3()
        let up = r.u32(), rssi = r.i8(), flags = r.u8()
        return KbtPacket(seq: seq, buttons: buttons, joyX: jx, joyY: jy, rpy: rpy, gyro: gyro, uptimeMs: up, rssi: rssi, flags: flags)
    }

    public func encode() -> [UInt8] {
        var w = LEWriter(capacity: Kbt.Size.packet); write(&w); return w.bytes
    }

    public static func decode(_ b: [UInt8]) throws -> KbtPacket {
        try KbtCheck.exact(b, size: Kbt.Size.packet, magic: Kbt.magic)
        var r = LEReader(b); return read(&r)
    }
}

// MARK: - KbtPacketQ (46 B): controle com quaternion -> PC

public struct KbtPacketQ: Equatable {
    public var seq: UInt16
    public var buttons: UInt16
    public var joyX: UInt16
    public var joyY: UInt16
    public var quat: KbtQuat         // w,x,y,z (corpo do MPU, mundo Z = cima)
    public var gyro: KbtVec3
    public var uptimeMs: UInt32
    public var rssi: Int8
    public var flags: UInt8

    public init(seq: UInt16 = 0, buttons: UInt16 = 0, joyX: UInt16 = 2048, joyY: UInt16 = 2048, quat: KbtQuat = .identity,
                gyro: KbtVec3 = .zero, uptimeMs: UInt32 = 0, rssi: Int8 = 0, flags: UInt8 = 0) {
        self.seq = seq; self.buttons = buttons; self.joyX = joyX; self.joyY = joyY
        self.quat = quat; self.gyro = gyro; self.uptimeMs = uptimeMs; self.rssi = rssi; self.flags = flags
    }

    public func encode() -> [UInt8] {
        var w = LEWriter(capacity: Kbt.Size.packetQ)
        w.u32(Kbt.magicQ); w.u16(seq); w.u16(buttons); w.u16(joyX); w.u16(joyY)
        w.quat(quat); w.vec3(gyro); w.u32(uptimeMs); w.i8(rssi); w.u8(flags)
        return w.bytes
    }

    public static func decode(_ b: [UInt8]) throws -> KbtPacketQ {
        try KbtCheck.exact(b, size: Kbt.Size.packetQ, magic: Kbt.magicQ)
        var r = LEReader(b, offset: 4)
        let seq = r.u16(), buttons = r.u16(), jx = r.u16(), jy = r.u16()
        let q = r.quat(), gyro = r.vec3()
        let up = r.u32(), rssi = r.i8(), flags = r.u8()
        return KbtPacketQ(seq: seq, buttons: buttons, joyX: jx, joyY: jy, quat: q, gyro: gyro, uptimeMs: up, rssi: rssi, flags: flags)
    }
}

// MARK: - KbtPacketP (54 B): KbtPacket + posição (celular 6DoF no modo controle)

public struct KbtPacketP: Equatable {
    public var base: KbtPacket       // flags com KBT_FLAG_POS
    public var pos: KbtVec3          // frente, esquerda, cima (m)

    public init(base: KbtPacket, pos: KbtVec3) { self.base = base; self.pos = pos }

    public func encode() -> [UInt8] {
        var w = LEWriter(capacity: Kbt.Size.packetP); base.write(&w); w.vec3(pos); return w.bytes
    }

    public static func decode(_ b: [UInt8]) throws -> KbtPacketP {
        try KbtCheck.exact(b, size: Kbt.Size.packetP, magic: Kbt.magic)
        var r = LEReader(b)
        let base = KbtPacket.read(&r)
        return KbtPacketP(base: base, pos: r.vec3())
    }
}

// MARK: - KbtCommand (8 B): PC -> dispositivo

public struct KbtCommand: Equatable {
    public var cmd: UInt8
    public var arg: (UInt8, UInt8, UInt8)

    public init(cmd: UInt8, arg0: UInt8 = 0, arg1: UInt8 = 0, arg2: UInt8 = 0) { self.cmd = cmd; arg = (arg0, arg1, arg2) }

    public static func == (a: KbtCommand, b: KbtCommand) -> Bool {
        a.cmd == b.cmd && a.arg.0 == b.arg.0 && a.arg.1 == b.arg.1 && a.arg.2 == b.arg.2
    }

    public func encode() -> [UInt8] {
        var w = LEWriter(capacity: Kbt.Size.command)
        w.u32(Kbt.magic); w.u8(cmd); w.u8(arg.0); w.u8(arg.1); w.u8(arg.2)
        return w.bytes
    }

    /// O driver envia `KbtCommand` com magic "KBT1" (driver.cpp:499-509, `SendCmdTo`).
    public static func decode(_ b: [UInt8]) throws -> KbtCommand {
        try KbtCheck.exact(b, size: Kbt.Size.command, magic: Kbt.magic)
        return KbtCommand(cmd: b[4], arg0: b[5], arg1: b[6], arg2: b[7])
    }

    /// Descrição legível (diagnóstico). Nomes de protocol.h.
    public var summary: String {
        switch cmd {
        case Kbt.Command.calibrateGyro: return "CALIBRATE_GYRO"
        case Kbt.Command.setMode:
            let ch = ["AUTO", "STEAMVR", "ANDROID"]
            return "SET_MODE canal=\(Int(arg.0) < ch.count ? ch[Int(arg.0)] : String(arg.0))"
        case Kbt.Command.setHand: return "SET_HAND " + (arg.0 == 1 ? "ESQUERDA" : "DIREITA")
        default: return "comando \(cmd) arg=\(arg.0)"
        }
    }
}

// MARK: - KbtHeadPacket (60 B): celular -> PC (porta 5556)

public struct KbtHeadPacket: Equatable {
    public var deviceId: UInt32
    public var session: UInt32
    public var seq: UInt32
    public var timeUs: UInt64
    public var flags: UInt16         // KBT_HEAD_F_*
    public var trackingMode: UInt8   // 0 = 3DoF, 1 = 6DoF
    public var reserved: UInt8
    public var quat: KbtQuat         // eixos SteamVR (x direita, y cima, -z frente)
    public var recenterCount: UInt32
    public var pos: KbtVec3

    public init(deviceId: UInt32, session: UInt32, seq: UInt32, timeUs: UInt64, flags: UInt16 = 0, trackingMode: UInt8 = 0,
                reserved: UInt8 = 0, quat: KbtQuat = .identity, recenterCount: UInt32 = 0, pos: KbtVec3 = .zero) {
        self.deviceId = deviceId; self.session = session; self.seq = seq; self.timeUs = timeUs; self.flags = flags
        self.trackingMode = trackingMode; self.reserved = reserved; self.quat = quat; self.recenterCount = recenterCount; self.pos = pos
    }

    public func encode() -> [UInt8] {
        var w = LEWriter(capacity: Kbt.Size.head)
        w.u32(Kbt.headMagic); w.u32(deviceId); w.u32(session); w.u32(seq); w.u64(timeUs)
        w.u16(flags); w.u8(trackingMode); w.u8(reserved)
        w.quat(quat); w.u32(recenterCount); w.vec3(pos)
        return w.bytes
    }

    public static func decode(_ b: [UInt8]) throws -> KbtHeadPacket {
        try KbtCheck.exact(b, size: Kbt.Size.head, magic: Kbt.headMagic)
        var r = LEReader(b, offset: 4)
        let dev = r.u32(), ses = r.u32(), seq = r.u32(), t = r.u64()
        let fl = r.u16(), tm = r.u8(), rs = r.u8()
        let q = r.quat(), rc = r.u32(), p = r.vec3()
        return KbtHeadPacket(deviceId: dev, session: ses, seq: seq, timeUs: t, flags: fl, trackingMode: tm, reserved: rs,
                             quat: q, recenterCount: rc, pos: p)
    }
}

// MARK: - KbtHandSide (32 B) e KbtHandPacket (92 B): celular -> PC (porta 5557)

public struct KbtHandSide: Equatable {
    public var flags: UInt8          // KBT_HS_*
    public var reserved: (UInt8, UInt8, UInt8)
    public var pos: KbtVec3          // centro da palma (corpo: x direita, y cima, z para trás)
    public var aim: KbtVec3          // pulso -> base do dedo médio (unitário)
    public var ratio: Float          // abertura da pinça

    public init(flags: UInt8 = 0, pos: KbtVec3 = .zero, aim: KbtVec3 = .zero, ratio: Float = 0, reserved: (UInt8, UInt8, UInt8) = (0, 0, 0)) {
        self.flags = flags; self.reserved = reserved; self.pos = pos; self.aim = aim; self.ratio = ratio
    }

    public static func == (a: KbtHandSide, b: KbtHandSide) -> Bool {
        a.flags == b.flags && a.reserved.0 == b.reserved.0 && a.reserved.1 == b.reserved.1 && a.reserved.2 == b.reserved.2
            && a.pos == b.pos && a.aim == b.aim && a.ratio == b.ratio
    }

    func write(_ w: inout LEWriter) {
        w.u8(flags); w.u8(reserved.0); w.u8(reserved.1); w.u8(reserved.2)
        w.vec3(pos); w.vec3(aim); w.f32(ratio)
    }

    static func read(_ r: inout LEReader) -> KbtHandSide {
        let f = r.u8(), r0 = r.u8(), r1 = r.u8(), r2 = r.u8()
        let p = r.vec3(), a = r.vec3(), ratio = r.f32()
        return KbtHandSide(flags: f, pos: p, aim: a, ratio: ratio, reserved: (r0, r1, r2))
    }
}

public struct KbtHandPacket: Equatable {
    public var deviceId: UInt32
    public var session: UInt32
    public var seq: UInt32
    public var timeUs: UInt64
    public var flags: UInt16         // KBT_HAND_F_*
    public var reserved: UInt16
    public var left: KbtHandSide     // side[0] = ESQUERDA
    public var right: KbtHandSide    // side[1] = DIREITA

    public init(deviceId: UInt32, session: UInt32, seq: UInt32, timeUs: UInt64, flags: UInt16 = 0, reserved: UInt16 = 0,
                left: KbtHandSide = KbtHandSide(), right: KbtHandSide = KbtHandSide()) {
        self.deviceId = deviceId; self.session = session; self.seq = seq; self.timeUs = timeUs
        self.flags = flags; self.reserved = reserved; self.left = left; self.right = right
    }

    public func encode() -> [UInt8] {
        var w = LEWriter(capacity: Kbt.Size.hand)
        w.u32(Kbt.handMagic); w.u32(deviceId); w.u32(session); w.u32(seq); w.u64(timeUs)
        w.u16(flags); w.u16(reserved)
        left.write(&w); right.write(&w)
        return w.bytes
    }

    public static func decode(_ b: [UInt8]) throws -> KbtHandPacket {
        try KbtCheck.exact(b, size: Kbt.Size.hand, magic: Kbt.handMagic)
        var r = LEReader(b, offset: 4)
        let dev = r.u32(), ses = r.u32(), seq = r.u32(), t = r.u64()
        let fl = r.u16(), rs = r.u16()
        let l = KbtHandSide.read(&r), rt = KbtHandSide.read(&r)
        return KbtHandPacket(deviceId: dev, session: ses, seq: seq, timeUs: t, flags: fl, reserved: rs, left: l, right: rt)
    }
}

// MARK: - KbtBlePacket (14 B, legado) e KbtBlePacketQ (18 B): ESP32 -> celular por BLE (sem magic)

public struct KbtBlePacket: Equatable {
    public var buttons: UInt16
    public var joyX: UInt16
    public var joyY: UInt16
    public var roll100: Int16, pitch100: Int16, yaw100: Int16
    public var flags: UInt8
    public var seq: UInt8

    public init(buttons: UInt16 = 0, joyX: UInt16 = 2048, joyY: UInt16 = 2048, roll100: Int16 = 0, pitch100: Int16 = 0,
                yaw100: Int16 = 0, flags: UInt8 = 0, seq: UInt8 = 0) {
        self.buttons = buttons; self.joyX = joyX; self.joyY = joyY
        self.roll100 = roll100; self.pitch100 = pitch100; self.yaw100 = yaw100; self.flags = flags; self.seq = seq
    }

    public func encode() -> [UInt8] {
        var w = LEWriter(capacity: Kbt.Size.ble)
        w.u16(buttons); w.u16(joyX); w.u16(joyY); w.i16(roll100); w.i16(pitch100); w.i16(yaw100); w.u8(flags); w.u8(seq)
        return w.bytes
    }

    public static func decode(_ b: [UInt8]) throws -> KbtBlePacket {
        guard b.count == Kbt.Size.ble else { throw KbtDecodeError.wrongSize(expected: Kbt.Size.ble, actual: b.count) }
        var r = LEReader(b)
        return KbtBlePacket(buttons: r.u16(), joyX: r.u16(), joyY: r.u16(), roll100: r.i16(), pitch100: r.i16(),
                            yaw100: r.i16(), flags: r.u8(), seq: r.u8())
    }
}

public struct KbtBlePacketQ: Equatable {
    public var buttons: UInt16
    public var joyX: UInt16
    public var joyY: UInt16
    public var qw: Int16, qx: Int16, qy: Int16, qz: Int16   // quaternion × 32767
    public var flags: UInt8
    public var seq: UInt8
    public var t16: UInt16                                   // millis() mod 65536

    public init(buttons: UInt16 = 0, joyX: UInt16 = 2048, joyY: UInt16 = 2048, qw: Int16 = 32767, qx: Int16 = 0, qy: Int16 = 0,
                qz: Int16 = 0, flags: UInt8 = 0, seq: UInt8 = 0, t16: UInt16 = 0) {
        self.buttons = buttons; self.joyX = joyX; self.joyY = joyY
        self.qw = qw; self.qx = qx; self.qy = qy; self.qz = qz; self.flags = flags; self.seq = seq; self.t16 = t16
    }

    public func encode() -> [UInt8] {
        var w = LEWriter(capacity: Kbt.Size.bleQ)
        w.u16(buttons); w.u16(joyX); w.u16(joyY); w.i16(qw); w.i16(qx); w.i16(qy); w.i16(qz); w.u8(flags); w.u8(seq); w.u16(t16)
        return w.bytes
    }

    public static func decode(_ b: [UInt8]) throws -> KbtBlePacketQ {
        guard b.count == Kbt.Size.bleQ else { throw KbtDecodeError.wrongSize(expected: Kbt.Size.bleQ, actual: b.count) }
        var r = LEReader(b)
        return KbtBlePacketQ(buttons: r.u16(), joyX: r.u16(), joyY: r.u16(), qw: r.i16(), qx: r.i16(), qy: r.i16(), qz: r.i16(),
                             flags: r.u8(), seq: r.u8(), t16: r.u16())
    }
}

// MARK: - validação comum

enum KbtCheck {
    /// Regra do driver: o datagrama precisa ter EXATAMENTE sizeof(struct) e o magic certo (driver.cpp:402-404, 581-603).
    static func exact(_ b: [UInt8], size: Int, magic: UInt32) throws {
        guard b.count == size else { throw KbtDecodeError.wrongSize(expected: size, actual: b.count) }
        let m = LEReader.magic(of: b) ?? 0
        guard m == magic else { throw KbtDecodeError.wrongMagic(expected: magic, actual: m) }
    }
}

/// Datagrama recebido nas portas de controle, classificado como o driver/`ControllerUdp.kt` fazem: pelo tamanho.
public enum KbtControllerDatagram: Equatable {
    case packet(KbtPacket)       // 42 B
    case packetQ(KbtPacketQ)     // 46 B
    case packetP(KbtPacketP)     // 54 B

    public static func decode(_ b: [UInt8]) throws -> KbtControllerDatagram {
        switch b.count {
        case Kbt.Size.packet: return .packet(try KbtPacket.decode(b))
        case Kbt.Size.packetQ: return .packetQ(try KbtPacketQ.decode(b))
        case Kbt.Size.packetP: return .packetP(try KbtPacketP.decode(b))
        default: throw KbtDecodeError.wrongSize(expected: Kbt.Size.packet, actual: b.count)
        }
    }
}
