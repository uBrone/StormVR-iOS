import Darwin
import Foundation

/// Frequência medida numa janela de 1 s (sem alocação por evento).
public struct RateMeter: Equatable {
    public private(set) var hz: Double = 0
    private var windowStart: Double = 0
    private var count = 0
    public init() {}

    public mutating func tick(at t: Double) {
        if windowStart == 0 { windowStart = t }
        count += 1
        let span = t - windowStart
        if span >= 1 { hz = Double(count) / span; count = 0; windowStart = t }
    }

    /// Zera se não houve eventos por mais de 2 s (a frequência não fica "congelada" num valor antigo).
    public mutating func decay(now: Double) {
        if windowStart > 0 && now - windowStart > 2 { hz = 0; count = 0; windowStart = now }
    }
}

/// Média móvel exponencial e máximo de uma janela (ms).
public struct LatencyStat: Equatable {
    public private(set) var avgMs: Double = 0
    public private(set) var maxMs: Double = 0
    private var windowMax: Double = 0
    private var windowStart: Double = 0
    private var have = false
    public init() {}

    public mutating func add(_ ms: Double, at t: Double) {
        guard ms.isFinite, ms >= 0 else { return }
        avgMs = have ? avgMs * 0.95 + ms * 0.05 : ms
        have = true
        windowMax = max(windowMax, ms)
        if windowStart == 0 { windowStart = t }
        if t - windowStart >= 2 { maxMs = windowMax; windowMax = 0; windowStart = t }
    }
}

/// Uso de recursos do próprio processo, lido do kernel (sem estimativas).
public enum ProcessMetrics {
    /// Memória física atribuída ao app (`phys_footprint`, o mesmo número do Xcode), em MB.
    public static func memoryMB() -> Double? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : nil
    }

    /// CPU do processo (% de UM núcleo; pode passar de 100 com várias threads), somando as threads.
    public static func cpuPercent() -> Double? {
        var threads: thread_act_array_t?
        var n: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &threads, &n) == KERN_SUCCESS, let list = threads else { return nil }
        defer { vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)), vm_size_t(Int(n) * MemoryLayout<thread_t>.stride)) }
        var total = 0.0
        for i in 0..<Int(n) {
            var info = thread_basic_info()
            var c = mach_msg_type_number_t(MemoryLayout<thread_basic_info_data_t>.size / MemoryLayout<integer_t>.size)
            let kr = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(c)) { thread_info(list[i], thread_flavor_t(THREAD_BASIC_INFO), $0, &c) }
            }
            if kr == KERN_SUCCESS && info.flags & TH_FLAGS_IDLE == 0 { total += Double(info.cpu_usage) / Double(TH_USAGE_SCALE) * 100 }
            mach_port_deallocate(mach_task_self_, list[i])
        }
        return total
    }

    public static func thermalLabel(_ s: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState) -> String {
        switch s {
        case .nominal: return "normal"
        case .fair: return "morno"
        case .serious: return "quente (o iOS pode reduzir o desempenho)"
        case .critical: return "CRÍTICO (o iOS reduz o desempenho)"
        @unknown default: return "desconhecido"
        }
    }
}
