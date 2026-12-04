import Foundation

/// Constantes do protocolo StormVR, transcritas 1:1 de `Source/pc_driver/common/protocol.h` (fonte de verdade,
/// idêntica a `linux_droiddeck/common/protocol.h`). Os testes `ProtocolVectorTests` e `NativeIntegrationTests`
/// comparam estes valores com o `protocol.h` ORIGINAL compilado (C++) e com vetores dourados gerados a partir dele.
public enum Kbt {
    // MARK: magics (little-endian no fio)
    public static let magic: UInt32 = 0x3154_424B       // "KBT1"  KBT_MAGIC
    public static let magicQ: UInt32 = 0x3151_424B      // "KBQ1"  KBT_MAGIC_Q
    public static let headMagic: UInt32 = 0x3148_5453   // "STH1"  KBT_HEAD_MAGIC
    public static let handMagic: UInt32 = 0x3148_424B   // "KBH1"  KBT_HAND_MAGIC

    // MARK: portas UDP
    public static let portPC: UInt16 = 5555             // KBT_PORT_PC: controle (mão direita ou a do flag)
    public static let portPCLeft: UInt16 = 5558         // KBT_PORT_PC_LEFT: tudo aqui é mão ESQUERDA
    public static let portESP: UInt16 = 4210            // KBT_PORT_ESP: porta local do ESP32 (comandos)
    public static let portHead: UInt16 = 5556           // KBT_PORT_HEAD
    public static let portHand: UInt16 = 5557           // KBT_PORT_HAND

    // MARK: botões (KBT_BTN_*)
    public enum Button {
        public static let grip: UInt16 = 1 << 0
        public static let trigger: UInt16 = 1 << 1
        public static let a: UInt16 = 1 << 2
        public static let b: UInt16 = 1 << 3
        public static let x: UInt16 = 1 << 4
        public static let y: UInt16 = 1 << 5
        public static let start: UInt16 = 1 << 6
        public static let l3: UInt16 = 1 << 7
        public static let r2: UInt16 = 1 << 8
    }

    // MARK: flags dos controles (KBT_FLAG_*)
    public enum Flag {
        public static let calibrating: UInt8 = 1 << 0
        public static let mpuError: UInt8 = 1 << 1
        public static let calibrated: UInt8 = 1 << 2
        public static let handLeft: UInt8 = 1 << 3
        public static let gamepad: UInt8 = 1 << 4
        public static let quat: UInt8 = 1 << 5
        public static let pos: UInt8 = 1 << 6
    }

    // MARK: comandos PC -> dispositivo (KBT_CMD_*) e canais (KBT_CH_*)
    public enum Command {
        public static let calibrateGyro: UInt8 = 1
        public static let setMode: UInt8 = 2
        public static let setHand: UInt8 = 3
    }
    public enum Channel {
        public static let auto: UInt8 = 0
        public static let steamVR: UInt8 = 1
        public static let android: UInt8 = 2
    }

    // MARK: cabeça e mãos
    public enum HeadFlag {
        public static let pos: UInt16 = 1 << 0          // KBT_HEAD_F_POS
        public static let extra: UInt16 = 1 << 1        // KBT_HEAD_F_EXTRA
    }
    public enum HandFlag {
        public static let pos: UInt16 = 1 << 0          // KBT_HAND_F_POS
        public static let pinch: UInt16 = 1 << 1        // KBT_HAND_F_PINCH
    }
    public enum HandSideFlag {
        public static let tracked: UInt8 = 1 << 0       // KBT_HS_TRACKED
        public static let pinch: UInt8 = 1 << 1         // KBT_HS_PINCH
    }

    // MARK: Bluetooth LE (GATT)
    public static let bleName = "StormVR-Ctl"
    public static let bleServiceUUID = "7d0e0001-5354-4f52-4d56-525f43544c30"
    public static let bleDataUUID = "7d0e0002-5354-4f52-4d56-525f43544c30"
    public static let bleCmdUUID = "7d0e0003-5354-4f52-4d56-525f43544c30"

    // MARK: tamanhos exatos (static_assert do protocol.h)
    public enum Size {
        public static let packet = 42
        public static let packetQ = 46
        public static let packetP = 54
        public static let command = 8
        public static let head = 60
        public static let handSide = 32
        public static let hand = 92
        public static let ble = 14
        public static let bleQ = 18
    }
}

/// Erros de desserialização. O driver descarta em silêncio; aqui o motivo fica explícito para o diagnóstico.
public enum KbtDecodeError: Error, Equatable, CustomStringConvertible {
    case wrongSize(expected: Int, actual: Int)
    case wrongMagic(expected: UInt32, actual: UInt32)

    public var description: String {
        switch self {
        case let .wrongSize(e, a): return "tamanho \(a) B (esperado \(e) B)"
        case let .wrongMagic(e, a): return String(format: "magic 0x%08X (esperado 0x%08X)", a, e)
        }
    }
}

// MARK: - Serialização little-endian explícita
// Nada de reinterpretar a memória de structs Swift: cada campo é escrito/lido byte a byte, na ordem e no
// tamanho do protocol.h (#pragma pack(1), sem padding). Floats são IEEE-754 binary32 pelo bitPattern.

public struct LEWriter {
    public private(set) var bytes: [UInt8]

    public init(capacity: Int) { bytes = []; bytes.reserveCapacity(capacity) }

    public mutating func u8(_ v: UInt8) { bytes.append(v) }
    public mutating func i8(_ v: Int8) { bytes.append(UInt8(bitPattern: v)) }
    public mutating func u16(_ v: UInt16) { bytes.append(UInt8(truncatingIfNeeded: v)); bytes.append(UInt8(truncatingIfNeeded: v >> 8)) }
    public mutating func i16(_ v: Int16) { u16(UInt16(bitPattern: v)) }
    public mutating func u32(_ v: UInt32) { for s in stride(from: 0, to: 32, by: 8) { bytes.append(UInt8(truncatingIfNeeded: v >> UInt32(s))) } }
    public mutating func u64(_ v: UInt64) { for s in stride(from: 0, to: 64, by: 8) { bytes.append(UInt8(truncatingIfNeeded: v >> UInt64(s))) } }
    public mutating func f32(_ v: Float) { u32(v.bitPattern) }
    public mutating func zeros(_ n: Int) { bytes.append(contentsOf: repeatElement(0, count: n)) }
}

public struct LEReader {
    private let bytes: [UInt8]
    public private(set) var offset: Int

    public init(_ bytes: [UInt8], offset: Int = 0) { self.bytes = bytes; self.offset = offset }

    public mutating func u8() -> UInt8 { defer { offset += 1 }; return bytes[offset] }
    public mutating func i8() -> Int8 { Int8(bitPattern: u8()) }
    public mutating func u16() -> UInt16 { let v = UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8; offset += 2; return v }
    public mutating func i16() -> Int16 { Int16(bitPattern: u16()) }
    public mutating func u32() -> UInt32 {
        var v: UInt32 = 0
        for i in 0..<4 { v |= UInt32(bytes[offset + i]) << UInt32(8 * i) }
        offset += 4; return v
    }
    public mutating func u64() -> UInt64 {
        var v: UInt64 = 0
        for i in 0..<8 { v |= UInt64(bytes[offset + i]) << UInt64(8 * i) }
        offset += 8; return v
    }
    public mutating func f32() -> Float { Float(bitPattern: u32()) }
    public mutating func skip(_ n: Int) { offset += n }

    /// Lê o u32 no offset 0 sem avançar (usado para conferir o magic antes de decodificar).
    public static func magic(of bytes: [UInt8]) -> UInt32? {
        guard bytes.count >= 4 else { return nil }
        var r = LEReader(bytes); return r.u32()
    }
}

/// Quaternion na ordem do fio: w, x, y, z (protocol.h). Tipo próprio para não confundir com a ordem x,y,z,w do simd.
public struct KbtQuat: Equatable {
    public var w: Float, x: Float, y: Float, z: Float
    public init(w: Float, x: Float, y: Float, z: Float) { self.w = w; self.x = x; self.y = y; self.z = z }
    public static let identity = KbtQuat(w: 1, x: 0, y: 0, z: 0)
    public var norm: Double { (Double(w) * Double(w) + Double(x) * Double(x) + Double(y) * Double(y) + Double(z) * Double(z)).squareRoot() }
}

/// Vetor de 3 floats na ordem do fio.
public struct KbtVec3: Equatable {
    public var x: Float, y: Float, z: Float
    public init(_ x: Float, _ y: Float, _ z: Float) { self.x = x; self.y = y; self.z = z }
    public static let zero = KbtVec3(0, 0, 0)
}

extension LEWriter {
    mutating func quat(_ q: KbtQuat) { f32(q.w); f32(q.x); f32(q.y); f32(q.z) }
    mutating func vec3(_ v: KbtVec3) { f32(v.x); f32(v.y); f32(v.z) }
}

extension LEReader {
    mutating func quat() -> KbtQuat { let w = f32(), x = f32(), y = f32(), z = f32(); return KbtQuat(w: w, x: x, y: y, z: z) }
    mutating func vec3() -> KbtVec3 { let x = f32(), y = f32(), z = f32(); return KbtVec3(x, y, z) }
}
