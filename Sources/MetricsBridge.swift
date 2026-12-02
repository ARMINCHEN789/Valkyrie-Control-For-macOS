import Foundation

/// 本机监控数据桥接（Archibald-Lewis/vk03-panel 的「本地 JSON 交换」接口逻辑）。
///
/// 该方案不直接采集传感器，而是读监控软件写出的本地 JSON：
///   ~/Library/Application Support/Stats/VK03Panel/*.json
/// 普通版 Stats 不写这个目录；AppleMonitorCenter 的 Helper 带代码签名绑定、
/// 实测外部进程无法通过 XPC 接入，也不导出数据文件。因此这里提供标准接入口：
/// 一旦用户安装了带导出补丁的 Stats（或任何按此格式写文件的监控软件），
/// 数据会自动被优先采用；否则回退到 Sensors.m 的原生 IOKit / AppleSMC 直读。
struct ExternalMetrics {
    var cpuTemp: Double?
    var cpuGHz: Double?
    var cpuUsage: Double?          // 0...100
    var gpuUsage: Double?          // 0...100
    var gpuModel: String?
    var memoryUsedGB: Double?
    var memoryTotalGB: Double?
    var cpuModel: String?
    var ramDescription: String?
    var hasData = false
    var source = "本机 IOKit / AppleSMC"
}

final class MetricsBridge {

    private let directories: [String] = [
        "~/Library/Application Support/Stats/VK03Panel",
        "~/Library/Application Support/VK03Panel",
        "~/Library/Application Support/AppleMonitorCenter/Exports"
    ]

    func read() -> ExternalMetrics {
        var m = ExternalMetrics()
        for raw in directories {
            let dir = NSString(string: raw).expandingTildeInPath
            guard FileManager.default.fileExists(atPath: dir) else { continue }

            if let o = freshJSON(dir, "cpu-temperature"), let v = o["celsius"] as? Double {
                m.cpuTemp = v
            }
            if let o = freshJSON(dir, "cpu-frequency"), let v = o["ghz"] as? Double {
                m.cpuGHz = v
            }
            if let o = freshJSON(dir, "cpu-load"), let v = o["usage"] as? Double {
                m.cpuUsage = v <= 1 ? v * 100 : v
            }
            if let o = freshJSON(dir, "gpu"), let v = o["usage"] as? Double {
                m.gpuUsage = v <= 1 ? v * 100 : v
            }
            if let o = freshJSON(dir, "memory") {
                if let used = o["used"] as? Double { m.memoryUsedGB = used / 1_073_741_824 }
                if let total = o["total"] as? Double { m.memoryTotalGB = total / 1_073_741_824 }
            }
            if let o = staticJSON(dir, "gpu-info"), let v = o["model"] as? String {
                m.gpuModel = v
            }
            if let o = staticJSON(dir, "hardware") {
                m.cpuModel = o["cpu"] as? String
                m.ramDescription = o["ram"] as? String
            }
            if m.cpuTemp != nil || m.cpuUsage != nil || m.gpuUsage != nil {
                m.hasData = true
                m.source = "本地 JSON 桥接 (Stats)"
                break
            }
        }
        return m
    }

    /// 数值样本必须在 30 秒内，过期的直接丢弃（与 vk03-panel 约定一致）。
    private func freshJSON(_ dir: String, _ name: String) -> [String: Any]? {
        guard let o = staticJSON(dir, name) else { return nil }
        if let ts = o["timestamp"] as? Double {
            let age = Date().timeIntervalSince1970 - ts
            if age < 0 || age > 30 { return nil }
        }
        return o
    }

    private func staticJSON(_ dir: String, _ name: String) -> [String: Any]? {
        let path = (dir as NSString).appendingPathComponent(name + ".json")
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return json
    }
}
