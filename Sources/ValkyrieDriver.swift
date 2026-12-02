import Foundation
import IOKit

@_silgen_name("vk_usb_init") private func vk_usb_init(
    _ width: Int32, _ height: Int32, _ vic: Int32
) -> Int32
@_silgen_name("vk_usb_write_frame") private func vk_usb_write_frame(
    _ data: UnsafePointer<UInt8>, _ length: UInt32
) -> Int32
@_silgen_name("vk_usb_first_frame") private func vk_usb_first_frame()
@_silgen_name("vk_usb_keepalive") private func vk_usb_keepalive()
@_silgen_name("vk_usb_present") private func vk_usb_present() -> Int32
@_silgen_name("vk_usb_close") private func vk_usb_close()

// MARK: - Errors

enum VKError: LocalizedError {
    case notFound
    case initFailed(String)
    case usbFailed(String)

    var errorDescription: String? {
        switch self {
        case .notFound:
            return "未找到散热器 (VID 345F / PID 9132)。请确认 USB 已插好，并避免其他软件占用设备。"
        case .initFailed(let s):
            return "副屏初始化失败: \(s)"
        case .usbFailed(let s):
            return "USB 操作失败: \(s)"
        }
    }
}

// MARK: - Driver

/// VALKYRIE AL125 / MS912C 副屏驱动。
///
/// 传输总成与 traxy111/valkyrie-hud-macos（同芯片、macOS 真机 30–60FPS 验证）对齐：
///   * 控制命令：IOUSBDeviceInterface300::DeviceRequestTO + poll_zero 等待固件就绪
///   * 像素通道：IOUSBInterfaceInterface300 一次性整帧 WritePipeTO
///   * 帧：8B 头 + 240*240*2 UYVY + 8B 尾 = 115216 字节
///   * 首帧后补「解除 mem freeze / 打开显示」，每 90 帧保活
final class ValkyrieDriver {

    static let vid: UInt16 = 0x345F
    static let pid: UInt16 = 0x9132
    static let width = 240
    static let height = 240
    static let vic = 0x9C                 // VIC 156，AL125 方屏
    static let frameLength = 8 + width * height * 2 + 8   // 115216

    private var frameIndex = 0
    private var firstFrameSent = false

    private(set) var isConnected = false
    private(set) var lastError: String?

    /// 只读检测设备是否出现在 IOKit 注册表（不占用 USB 句柄）。
    static func isDevicePresent() -> Bool { vk_usb_present() != 0 }

    // MARK: Connect / Disconnect

    func connect() throws {
        disconnect()
        let status = vk_usb_init(Int32(Self.width), Int32(Self.height), Int32(Self.vic))
        guard status == 0 else {
            let detail: String
            switch status {
            case -2: detail = "设备未枚举（VID 345F / PID 9132 不在 USB 总线上）"
            case -3, -4: detail = "无法创建 USB 设备用户态接口 (code \(status))"
            case -5: detail = "未找到 bulk OUT 接口 (code \(status))"
            case -6: detail = "冷启动控制序列失败 (code \(status))"
            default: detail = "IOKit 返回 code \(status)"
            }
            lastError = detail
            throw VKError.initFailed(detail)
        }
        isConnected = true
        frameIndex = 0
        firstFrameSent = false
        lastError = nil
    }

    func disconnect() {
        vk_usb_close()
        isConnected = false
    }

    deinit { disconnect() }

    // MARK: Frames

    /// 把一帧 UYVY 像素（115200 字节）封包并推送到屏幕。
    func send(pixels: Data) throws {
        guard isConnected else { throw VKError.usbFailed("设备未连接") }
        guard pixels.count == Self.width * Self.height * 2 else {
            throw VKError.usbFailed("像素数据长度错误: \(pixels.count)")
        }

        var frame = Data(capacity: Self.frameLength)
        // 帧头：FF 00 00 00 00 | W>>4 | ((W&0x0F)<<4)|(H>>8) | H&0xFF
        let w = UInt8(Self.width >> 4)
        let h = UInt8(Self.height & 0xFF)
        let mixed = UInt8(((Self.width & 0x0F) << 4) | ((Self.height >> 8) & 0x0F))
        frame.append(contentsOf: [0xFF, 0x00, 0x00, 0x00, 0x00, w, mixed, h])
        frame.append(pixels)
        frame.append(contentsOf: [0xFF, 0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])

        let status = frame.withUnsafeBytes { raw -> Int32 in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                return -3
            }
            return vk_usb_write_frame(base, UInt32(frame.count))
        }
        guard status == 0 else {
            let message = "USB bulk 写入失败 (code \(status))"
            lastError = message
            throw VKError.usbFailed(message)
        }

        if !firstFrameSent {
            // 首帧成功后固件仍停在 mem freeze，必须补这组命令才真正点亮
            vk_usb_first_frame()
            firstFrameSent = true
        } else if frameIndex % 90 == 0 {
            vk_usb_keepalive()
        }
        frameIndex += 1
    }
}
