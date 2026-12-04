import Darwin
import Foundation

/// Relógio monotônico do `timeUs` dos pacotes de cabeça e mãos.
/// Android: `SystemClock.elapsedRealtimeNanos()/1000` (PoseSender.kt:83, PcLink.kt:153). O driver só exige que seja
/// monotônico dentro da sessão (jitter buffer e velocidade angular, driver.cpp:1841-1842). No iOS usamos a base de
/// `mach_absolute_time` (CLOCK_UPTIME_RAW), a mesma de `ProcessInfo.systemUptime`, do CoreMotion e do ARKit: assim as
/// fases 4 e 5 podem carimbar cada pose com o instante de CAPTURA do sensor, como o Android faz.
public enum KbtClock {
    public static func nowUs() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000 }

    /// Converte um timestamp do CoreMotion/ARKit (segundos de `systemUptime`) para µs na mesma base.
    public static func us(fromUptimeSeconds s: TimeInterval) -> UInt64 { s <= 0 ? 0 : UInt64(s * 1_000_000) }

    /// `SystemClock.elapsedRealtime().toInt()` do ControllerSender.kt:74 (ms, 32 bits com estouro).
    public static func uptimeMs32() -> UInt32 { UInt32(truncatingIfNeeded: clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1_000_000) }
}

/// Identidade do celular nos pacotes de cabeça e mãos.
public enum PcIdentity {
    /// Nova a cada abertura: `(System.nanoTime() and 0x7fffffff).toInt() or 1` (PoseSender.kt:36, PcLink.kt:41).
    public static func makeSession(nanos: UInt64 = DispatchTime.now().uptimeNanoseconds) -> UInt32 {
        UInt32(truncatingIfNeeded: nanos & 0x7fff_ffff) | 1
    }

    /// Id estável: `(System.nanoTime() xor 0x5354524D).toInt()`, 0 vira 1 (Prefs.kt:53-58).
    public static func makeDeviceId(nanos: UInt64 = DispatchTime.now().uptimeNanoseconds) -> UInt32 {
        let id = UInt32(truncatingIfNeeded: nanos ^ 0x5354_524D)
        return id == 0 ? 1 : id
    }
}
