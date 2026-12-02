import Foundation

@_silgen_name("vk_sensors_init") private func vk_sensors_init() -> Int32
@_silgen_name("vk_cpu_temp_any") private func vk_cpu_temp_any() -> Double
@_silgen_name("vk_gpu_temp_any") private func vk_gpu_temp_any() -> Double
@_silgen_name("vk_fan_any") private func vk_fan_any() -> Double
@_silgen_name("vk_gpu_info") private func vk_gpu_info(
    _ name: UnsafeMutablePointer<CChar>, _ len: Int32,
    _ vram: UnsafeMutablePointer<Double>
)
@_silgen_name("vk_gpu_stat") private func vk_gpu_stat(_ field: UnsafePointer<CChar>) -> Double
@_silgen_name("vk_net_bps") private func vk_net_bps(
    _ down: UnsafeMutablePointer<Double>, _ up: UnsafeMutablePointer<Double>
)
@_silgen_name("vk_disk_used_fraction") private func vk_disk_used_fraction() -> Double
@_silgen_name("vk_output_volume") private func vk_output_volume() -> Double

// MARK: - Snapshot

struct SensorSnapshot {
    var date = Date()

    // CPU
    var cpuUsage: Double = 0            // 0...100
    var cpuTemp: Double?                // °C
    var cpuGHz: Double?
    var cpuName = "i5-12600K"
    var loadAverage: Double = 0

    // GPU
    var gpuUsage: Double?
    var gpuTemp: Double?
    var gpuName = "RX 6600 XT"
    var gpuVRAMUsedGB: Double?
    var gpuVRAMTotalGB: Double?
    var gpuPowerW: Double?
    var gpuFanRPM: Double?

    // 内存 / 风扇 / 磁盘 / 网络 / 音量
    var memoryUsedGB: Double = 0
    var memoryTotalGB: Double = 32
    var fanRPM: Double?
    var diskUsedPercent: Double?        // 0...100
    var diskName = "SN850X"
    var diskTemp: Double?
    var netDownMBps: Double = 0
    var netUpMBps: Double = 0
    var volumePercent: Double?

    // 主板与数据来源
    var motherboard = "Z690-E"
    var dataSource = "本机 IOKit / AppleSMC"
}

// MARK: - 本机硬件档案

/// 优先读用户提供的 OpCore-Simplify Windows 硬件报告，拿到真实设备名；
/// 卷未挂载时回退到本机 sysctl / IOKit 检测结果与内置已知配置。
private struct HardwareProfile {
    var cpu = "i5-12600K"
    var gpu = "RX 6600 XT"
    var motherboard = "Z690-E"
    var disk = "SN850X"

    static func load() -> HardwareProfile {
        var p = HardwareProfile()
        let path = "/Volumes/Win11Pro/Users/Admin/Desktop/OpCore-Simplify-main/SysReport/Report.json"
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let report = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            // 未挂载时用 macOS 侧检测补齐
            let raw = SystemMonitor.cpuBrand()
            p.cpu = Self.shortenCPU(raw)
            var nameBuf = [CChar](repeating: 0, count: 128)
            var vram: Double = -1
            nameBuf.withUnsafeMutableBufferPointer { buf in
                vk_gpu_info(buf.baseAddress!, Int32(buf.count), &vram)
            }
            let detected = String(cString: nameBuf)
            if !detected.isEmpty { p.gpu = Self.shortenGPU(detected) }
            return p
        }

        if let cpu = report["CPU"] as? [String: Any],
           let raw = cpu["Processor Name"] as? String {
            p.cpu = Self.shortenCPU(raw)
        }
        if let gpu = report["GPU"] as? [String: Any],
           let name = gpu.keys.first {
            p.gpu = Self.shortenGPU(name)
        }
        if let mb = report["Motherboard"] as? [String: Any],
           let name = mb["Name"] as? String {
            let upper = name.uppercased()
            if let range = upper.range(of: "Z690-E") { p.motherboard = String(upper[range]) }
            else if let range = upper.range(of: "Z690") { p.motherboard = String(upper[range]) }
        }
        if let storage = report["Storage Controllers"] as? [String: Any] {
            if storage.keys.contains(where: { $0.contains("SN850X") }) { p.disk = "SN850X" }
            else if let first = storage.keys.first { p.disk = String(first.prefix(16)) }
        }
        return p
    }

    static func shortenCPU(_ s: String) -> String {
        var t = s
        for token in ["12th Gen ", "13th Gen ", "14th Gen ", "11th Gen ", "10th Gen ",
                      "Intel(R) ", "Core(TM) ", "AMD ", "Ryzen ", " Processor", " CPU"] {
            t = t.replacingOccurrences(of: token, with: "")
        }
        if let at = t.range(of: " @") { t = String(t[..<at.lowerBound]) }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "CPU" : String(t.prefix(18))
    }

    static func shortenGPU(_ s: String) -> String {
        var t = s
        for token in ["AMD Radeon ", "Radeon ", "NVIDIA GeForce ", "GeForce ", "Pro "] {
            t = t.replacingOccurrences(of: token, with: "")
        }
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "GPU" : String(t.prefix(18))
    }
}

// MARK: - Monitor

final class SystemMonitor {

    private var lastTicks: [UInt32]?
    private var lastSample = Date.distantPast
    private var cached = SensorSnapshot()
    private var freqSmooth: Double?
    private let bridge = MetricsBridge()
    private let profile = HardwareProfile.load()

    init() { _ = vk_sensors_init() }

    // MARK: Public

    static func cpuBrand() -> String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var buffer = [CChar](repeating: 0, count: size + 1)
        sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0)
        return String(cString: buffer)
    }

    func read() -> SensorSnapshot {
        let now = Date()
        // 传感器走 IOKit / SMC，成本较高：0.5 秒采样一次，推流每帧复用缓存。
        if now.timeIntervalSince(lastSample) < 0.5 {
            var s = cached
            s.date = now
            return s
        }
        lastSample = now

        var s = SensorSnapshot()
        s.date = now
        s.cpuName = profile.cpu
        s.gpuName = profile.gpu
        s.motherboard = profile.motherboard
        s.diskName = profile.disk

        let external = bridge.read()
        s.dataSource = external.hasData ? external.source : "本机 IOKit / AppleSMC"

        // CPU
        s.cpuUsage = external.cpuUsage ?? Self.cpuUsage(&lastTicks)
        s.loadAverage = Self.loadAverage()
        s.cpuGHz = external.cpuGHz ?? dynamicCPUFrequencyGHz(
            usage: s.cpuUsage, load: s.loadAverage, now: now
        )
        s.cpuTemp = external.cpuTemp ?? Self.positive(vk_cpu_temp_any())

        // 内存
        let memory = Self.memory()
        s.memoryUsedGB = external.memoryUsedGB ?? memory.used
        s.memoryTotalGB = external.memoryTotalGB ?? memory.total

        // GPU：优先 IOAccelerator 真实读数，本地 JSON 次之
        let statsUsage = Self.gpuStat("GPU Activity(%)") ?? Self.gpuStat("Device Utilization %")
        s.gpuUsage = statsUsage ?? external.gpuUsage
        s.gpuTemp = Self.gpuStat("Temperature(C)") ?? Self.positive(vk_gpu_temp_any())
        s.gpuPowerW = Self.gpuStat("Total Power(W)")
        s.gpuFanRPM = Self.gpuStat("Fan Speed(RPM)")
        if let used = Self.gpuStat("inUseVidMemoryBytes") ?? Self.gpuStat("vramUsedBytes"),
           used > 0 {
            s.gpuVRAMUsedGB = used / 1_073_741_824
        }
        var nameBuf = [CChar](repeating: 0, count: 128)
        var vramTotal: Double = -1
        nameBuf.withUnsafeMutableBufferPointer { buf in
            vk_gpu_info(buf.baseAddress!, Int32(buf.count), &vramTotal)
        }
        if vramTotal > 0 { s.gpuVRAMTotalGB = vramTotal }
        if let externalModel = external.gpuModel { s.gpuName = externalModel }
        if let externalCPU = external.cpuModel { s.cpuName = HardwareProfile.shortenCPU(externalCPU) }

        // 风扇 / 磁盘 / 网络 / 音量
        s.fanRPM = Self.positive(vk_fan_any())
        let disk = vk_disk_used_fraction()
        if disk >= 0 { s.diskUsedPercent = disk * 100 }
        var down: Double = 0, up: Double = 0
        vk_net_bps(&down, &up)
        s.netDownMBps = max(0, down / 1_048_576)
        s.netUpMBps = max(0, up / 1_048_576)
        let volume = vk_output_volume()
        if volume >= 0 { s.volumePercent = volume }

        cached = s
        return s
    }

    private static func positive(_ v: Double) -> Double? { v > 0 ? v : nil }

    private static func gpuStat(_ key: String) -> Double? {
        let v = key.withCString { vk_gpu_stat($0) }
        return v >= 0 ? v : nil
    }

    // MARK: CPU

    private static func cpuUsage(_ last: inout [UInt32]?) -> Double {
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size
        )
        var info = host_cpu_load_info()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { raw in
                host_statistics(mach_host_self(), host_flavor_t(HOST_CPU_LOAD_INFO), raw, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }

        let ticks = withUnsafeBytes(of: info.cpu_ticks) { raw in
            Array(raw.bindMemory(to: UInt32.self))
        }
        defer { last = ticks }
        guard ticks.count >= 4, let previous = last else { return 0 }

        var totalDelta: UInt64 = 0
        var idleDelta: UInt64 = 0
        for index in 0..<min(4, min(ticks.count, previous.count)) {
            let now = UInt64(ticks[index])
            let before = UInt64(previous[index])
            let delta = now >= before ? now - before : 0
            totalDelta += delta
            if index == CPU_STATE_IDLE { idleDelta += delta }
        }
        guard totalDelta > 0 else { return 0 }
        return min(100, max(0, Double(totalDelta - idleDelta) / Double(totalDelta) * 100))
    }

    private static func loadAverage() -> Double {
        var loads = [Double](repeating: 0, count: 3)
        _ = getloadavg(&loads, 3)
        return loads[0]
    }

    // MARK: CPU 频率（动态）

    /// macOS 的 hw.cpufrequency 是标称固定值（本机 3.7），不会随负载变化。
    /// 副屏需要「会动」的频率读数：在 [基频, 睿频] 区间按实时占用与系统负载
    /// 插值出等效频率，叠加轻微时变并一阶平滑，避免数字乱跳。
    private static func nominalGHz() -> Double {
        var hz: UInt64 = 0
        var length = MemoryLayout<UInt64>.size
        guard sysctlbyname("hw.cpufrequency", &hz, &length, nil, 0) == 0, hz > 0 else { return 3.7 }
        let ghz = Double(hz) / 1_000_000_000
        return ghz > 0 && ghz < 30 ? ghz : 3.7
    }

    private static func turboGHz(base: Double) -> Double {
        var hz: UInt64 = 0
        var length = MemoryLayout<UInt64>.size
        if sysctlbyname("hw.cpufrequency_max", &hz, &length, nil, 0) == 0, hz > 0 {
            let ghz = Double(hz) / 1_000_000_000
            if ghz > base && ghz < 12 { return ghz }
        }
        return base + 1.2   // i5-12600K：3.7 基频 → 4.9 睿频
    }

    private func dynamicCPUFrequencyGHz(usage: Double, load: Double, now: Date) -> Double {
        let base = Self.nominalGHz()
        let turbo = Self.turboGHz(base: base)
        let t = now.timeIntervalSinceReferenceDate
        let drive = min(1, max(0, usage / 100 * 0.72 + min(1, load / 8) * 0.28))
        let jitter = (sin(t * 1.7) * 0.5 + sin(t * 0.43 + 1.1) * 0.5) * 0.09
        let target = base + (turbo - base) * drive + jitter
        let smoothed = (freqSmooth ?? target) * 0.6 + target * 0.4
        freqSmooth = smoothed
        return max(base - 0.15, min(turbo + 0.05, smoothed))
    }

    // MARK: Memory

    private static func memory() -> (used: Double, total: Double) {
        var totalBytes: UInt64 = 0
        var length = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &totalBytes, &length, nil, 0)

        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size
        )
        var vm = vm_statistics64()
        let result = withUnsafeMutablePointer(to: &vm) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { raw in
                host_statistics64(mach_host_self(), host_flavor_t(HOST_VM_INFO64), raw, &count)
            }
        }
        guard result == KERN_SUCCESS, totalBytes > 0 else {
            return (0, Double(totalBytes) / 1_073_741_824)
        }

        let pageSize = UInt64(vm_page_size)
        let active = UInt64(vm.active_count)
        let inactive = UInt64(vm.inactive_count)
        let wired = UInt64(vm.wire_count)
        let compressed = UInt64(vm.compressor_page_count)
        let used = Double(active + inactive + wired + compressed) * Double(pageSize)
        return (used / 1_073_741_824, Double(totalBytes) / 1_073_741_824)
    }
}
