import Foundation

/// Regras de aceitação de conteúdo aplicadas pelo driver SteamVR original (`Source/pc_driver/driver/driver.cpp`).
/// Servem para o app iOS conferir, ANTES de enviar, que um pacote seria aceito, e para os testes de compatibilidade.
public enum KbtDriverRules {
    /// O driver normaliza o quaternion e descarta norma fora de (0,5; 1,5) (driver.cpp:584-585 e 1803-1805).
    public static func quaternionAccepted(_ q: KbtQuat) -> Bool {
        let n = q.norm
        return n > 0.5 && n < 1.5
    }

    /// `IsNewer(KbtPacket)` / `Newer` (driver.cpp:314-316, 527-529): seq de 16 bits com diferença em int16 positiva,
    /// ou `uptimeMs` menor (o dispositivo reiniciou).
    public static func controllerIsNewer(seq: UInt16, uptimeMs: UInt32, thanSeq oldSeq: UInt16, uptimeMs oldUptime: UInt32) -> Bool {
        Int16(bitPattern: seq &- oldSeq) > 0 || uptimeMs < oldUptime
    }

    /// `IsNewer(KbtHeadPacket/KbtHandPacket)` (driver.cpp:317-325): sessão nova sempre vence; senão seq de 32 bits
    /// com diferença em int32 positiva.
    public static func sessionIsNewer(session: UInt32, seq: UInt32, thanSession oldSession: UInt32, seq oldSeq: UInt32) -> Bool {
        if session != oldSession { return true }
        return Int32(bitPattern: seq &- oldSeq) > 0
    }

    /// `SeqGap` (driver.cpp:326-330): pacotes perdidos entre o anterior aceito e este (só estatística).
    public static func sessionSeqGap(session: UInt32, seq: UInt32, previousSession: UInt32, previousSeq: UInt32) -> UInt32 {
        if session != previousSession { return 0 }
        let d = Int32(bitPattern: seq &- previousSeq)
        return d > 1 ? UInt32(d - 1) : 0
    }

    /// O driver trata a origem como ESP32 se `rssi != 0` ou se algum eixo de `gyro` não for zero (driver.cpp:1598, 2212).
    /// Por isso o celular envia rssi = 0 e gyro = 0 (ControllerSender.kt:74-77).
    public static func looksLikeESP32(_ p: KbtPacket) -> Bool {
        p.rssi != 0 || p.gyro.x != 0 || p.gyro.y != 0 || p.gyro.z != 0
    }

    /// 6DoF da cabeça exige `trackingMode == 1 && (flags & KBT_HEAD_F_POS)` (driver.cpp:1806).
    public static func headIsSixDof(_ p: KbtHeadPacket) -> Bool {
        p.trackingMode == 1 && (p.flags & Kbt.HeadFlag.pos) != 0
    }
}
