import Foundation
import CoreGraphics
import CoreText
import AppKit

enum PanelTheme: String, CaseIterable, Identifiable {
    case cyan = "极光青"
    case violet = "星云紫"
    case amber = "熔岩橙"
    case mono = "极简白"
    case clock = "时钟仪表"
    case plasma = "能量球"

    // 用户提供的官方软件截图，全部改为本机真实数据 + 实时动画
    case cardDashboard = "卡片仪表"
    case rogSplit = "ROG 分割"
    case heroRed = "英雄红"
    case earthBlue = "太空地球"
    case cyberHUD = "赛博 HUD"
    case neonCards = "霓虹描边"
    case purpleRings = "紫霓虹"
    case techArcs = "蓝色科技"
    case compassHUD = "深蓝罗盘"
    case dualWave = "双向波纹"

    var id: String { rawValue }

    var accent: (UInt8, UInt8, UInt8) {
        switch self {
        case .cyan:   return (56, 208, 232)
        case .violet: return (156, 124, 255)
        case .amber:  return (255, 166, 72)
        case .mono:   return (226, 232, 240)
        case .clock:  return (232, 148, 94)
        case .plasma: return (204, 90, 240)
        case .cardDashboard: return (168, 176, 214)
        case .rogSplit:      return (255, 108, 84)
        case .heroRed:       return (255, 84, 74)
        case .earthBlue:     return (96, 176, 255)
        case .cyberHUD:      return (80, 224, 255)
        case .neonCards:     return (92, 240, 220)
        case .purpleRings:   return (236, 92, 196)
        case .techArcs:      return (120, 190, 255)
        case .compassHUD:    return (86, 230, 246)
        case .dualWave:      return (214, 92, 232)
        }
    }

    /// 主题分组，供界面按来源归类显示。
    var group: String {
        switch self {
        case .cyan, .violet, .amber, .mono: return "仪表盘"
        case .clock, .plasma: return "截图复刻"
        default: return "官方风格"
        }
    }
}

/// 240×240 面板画面渲染。纯 CoreGraphics，不依赖任何第三方库。
final class PanelRenderer {

    static let side = 240

    private let size: CGFloat = CGFloat(side)
    private let pad: CGFloat = 10

    /// 超采样倍率：物理副屏固定 240×240，内部按 3 倍像素绘制再降采样。
    /// 每个屏幕像素由 3×3 个采样点算出，细笔画不再被 1x 抗锯齿吃掉。
    private let supersample: CGFloat = 3

    /// 送屏帧：240×240，供 UYVY 转换（协议帧长度不变）。
    func render(_ s: SensorSnapshot, theme: PanelTheme, phase: TimeInterval = 0) -> CGImage {
        downsample(renderRaw(s, theme: theme, phase: phase), to: PanelRenderer.side)
    }

    /// 高分辨率预览帧：720×720，供软件内预览与 PNG 导出，不经降采样。
    func renderHiRes(_ s: SensorSnapshot, theme: PanelTheme,
                     phase: TimeInterval = 0) -> CGImage {
        renderRaw(s, theme: theme, phase: phase)
    }

    private func renderRaw(_ s: SensorSnapshot, theme: PanelTheme,
                           phase: TimeInterval) -> CGImage {
        let scale = supersample
        let pixels = Int(CGFloat(PanelRenderer.side) * scale)
        let context = CGContext(
            data: nil, width: pixels, height: pixels,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.interpolationQuality = .high
        // 位图上下文关闭 LCD 字体平滑与亚像素定位，字形落在整像素上更锐利
        context.setShouldAntialias(true)
        context.setShouldSmoothFonts(false)
        context.setShouldSubpixelPositionFonts(false)
        context.setShouldSubpixelQuantizeFonts(true)
        // 逻辑坐标仍是 0..240，先整体放大到 3 倍物理像素
        context.scaleBy(x: scale, y: scale)
        // 统一到「左上角原点」坐标系，所有布局数值都按屏幕视觉坐标写
        context.translateBy(x: 0, y: CGFloat(PanelRenderer.side))
        context.scaleBy(x: 1, y: -1)
        switch theme {
        case .clock:          drawClock(s, in: context)
        case .plasma:         drawPlasma(s, in: context, phase: phase)
        case .cardDashboard:  drawCardDashboard(s, in: context, phase: phase)
        case .rogSplit:       drawRogSplit(s, in: context, phase: phase)
        case .heroRed:        drawHeroRed(s, in: context, phase: phase)
        case .earthBlue:      drawEarthBlue(s, in: context, phase: phase)
        case .cyberHUD:       drawCyberHUD(s, in: context, phase: phase)
        case .neonCards:      drawNeonCards(s, in: context, phase: phase)
        case .purpleRings:    drawPurpleRings(s, in: context, phase: phase)
        case .techArcs:       drawTechArcs(s, in: context, phase: phase)
        case .compassHUD:     drawCompassHUD(s, in: context, phase: phase)
        case .dualWave:       drawDualWave(s, in: context, phase: phase)
        default:              draw(s, in: context, theme: theme)
        }
        // 所有主题统一「拉到位」：贴边立体外框；卡片仪表用流动彩虹外圈
        if theme == .cardDashboard {
            rainbowFrame(context, phase: phase)
        } else if theme == .dualWave {
            // 圆形满屏主题：外框压暗，不抢圆环与彩弧
            frame3D(context, Self.rgb(92, 62, 116))
        } else {
            frame3D(context, Self.rgb(theme.accent.0, theme.accent.1, theme.accent.2))
        }
        return context.makeImage()!
    }

    /// 高质量降采样 + 轻度反锐化掩模：补偿插值软化，让文字边缘更利落。
    /// 只增强边缘、不动平坦区域；alpha 保持不变（全图不透明）。
    private func downsample(_ big: CGImage, to side: Int) -> CGImage {
        let bpr = side * 4
        var pixels = [UInt8](repeating: 0, count: bpr * side)
        pixels.withUnsafeMutableBytes { raw in
            let c = CGContext(
                data: raw.baseAddress, width: side, height: side,
                bitsPerComponent: 8, bytesPerRow: bpr,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            c.interpolationQuality = .high
            c.draw(big, in: CGRect(x: 0, y: 0, width: side, height: side))
        }

        // 纯整数定点 unsharp：sharp = orig + 0.3*(orig - 3x3均值)
        //                        = (39*orig - sum) / 30
        // 避免浮点与重复寻址，保证 3x 采样下仍能跑满 20fps 推流。
        let src = pixels
        var dst = src
        for y in 1..<(side - 1) {
            let row = y * bpr, up = row - bpr, down = row + bpr
            for x in 1..<(side - 1) {
                let base = x * 4
                for ch in 0..<3 {
                    let c = Int(src[row + base + ch])
                    let sum = Int(src[up + base - 4 + ch])
                            + Int(src[up + base + ch]) + Int(src[up + base + 4 + ch])
                            + Int(src[row + base - 4 + ch]) + c
                            + Int(src[row + base + 4 + ch])
                            + Int(src[down + base - 4 + ch])
                            + Int(src[down + base + ch]) + Int(src[down + base + 4 + ch])
                    let value = (39 * c - sum) / 30
                    dst[row + base + ch] = UInt8(min(255, max(0, value)))
                }
            }
        }
        let provider = CGDataProvider(data: Data(dst) as CFData)!
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: bpr, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true,
            intent: .defaultIntent
        )!
    }

    // MARK: - Drawing

    private let bg      = rgb(10, 14, 24)
    private let card    = rgb(22, 30, 46)
    private let border  = rgb(38, 52, 74)
    private let text    = rgb(236, 242, 252)
    private let dim     = rgb(132, 152, 180)
    private let track   = rgb(38, 50, 70)

    private static func rgb(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> CGColor {
        CGColor(red: CGFloat(r)/255, green: CGFloat(g)/255, blue: CGFloat(b)/255, alpha: 1)
    }

    private func draw(_ s: SensorSnapshot, in ctx: CGContext, theme: PanelTheme) {
        let accent = Self.rgb(theme.accent.0, theme.accent.1, theme.accent.2)

        ctx.setFillColor(bg)
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

        // 顶部品牌栏
        ctx.setFillColor(accent)
        ctx.fill(CGRect(x: pad, y: 9, width: 3, height: 13))
        label("Valkyrie For Mac Control", x: pad + 9, y: 21, size: 10,
              color: text, bold: true, maxWidth: 150, context: ctx)
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        label(formatter.string(from: s.date), x: size - pad, y: 21, size: 11,
              color: dim, align: .right, context: ctx)
        separator(y: 28, context: ctx)

        // CPU / GPU
        card(x: pad, y: 34, label: "CPU", value: String(format: "%.0f", s.cpuUsage), unit: "%",
             sub: s.cpuTemp.map { String(format: "%.0f°C", $0) } ?? String(format: "load %.2f", s.loadAverage),
             fraction: s.cpuUsage / 100, accent: accent, context: ctx)

        let gpuValue = s.gpuUsage.map { String(format: "%.0f", $0) } ?? "--"
        let gpuShortName = String(s.gpuName.split(separator: " ").last ?? "GPU")
        card(x: pad + 114, y: 34, label: "GPU", value: gpuValue, unit: s.gpuUsage == nil ? "" : "%",
             sub: gpuShortName, fraction: (s.gpuUsage ?? 0) / 100, accent: accent, context: ctx)

        // MEM / FAN
        let memoryFraction = s.memoryTotalGB > 0 ? s.memoryUsedGB / s.memoryTotalGB : 0
        card(x: pad, y: 122, label: "MEM", value: String(format: "%.1f", s.memoryUsedGB), unit: "G",
             sub: String(format: "/ %.0f GB", s.memoryTotalGB),
             fraction: memoryFraction, accent: accent, context: ctx)

        let fanValue = s.fanRPM.map { String(format: "%.0f", $0) } ?? "--"
        card(x: pad + 114, y: 122, label: "FAN", value: fanValue, unit: s.fanRPM == nil ? "" : "RPM",
             sub: s.fanRPM == nil ? "SMC N/A" : "ACTIVE",
             fraction: s.fanRPM.map { min(1, $0 / 2500) } ?? 0,
             accent: accent, context: ctx)

        // 页脚
        separator(y: 212, context: ctx)
        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd EEE"
        dateFormatter.locale = Locale(identifier: "en_US")
        label(dateFormatter.string(from: s.date).uppercased(), x: pad, y: 228, size: 9,
              color: dim, context: ctx)
        label("LIVE", x: size - pad, y: 228, size: 9, color: accent, align: .right, context: ctx)
    }

    private func card(x: CGFloat, y: CGFloat, label name: String, value: String, unit: String,
                      sub: String, fraction: Double, accent: CGColor, context ctx: CGContext) {
        let width: CGFloat = 106
        let height: CGFloat = 84

        ctx.setFillColor(card)
        ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height),
                           cornerWidth: 9, cornerHeight: 9, transform: nil))
        ctx.fillPath()
        ctx.setStrokeColor(border)
        ctx.setLineWidth(1)
        ctx.addPath(CGPath(roundedRect: CGRect(x: x + 0.5, y: y + 0.5, width: width - 1, height: height - 1),
                           cornerWidth: 9, cornerHeight: 9, transform: nil))
        ctx.strokePath()

        label(name, x: x + 9, y: y + 15, size: 9, color: dim, bold: true, context: ctx)
        let combined = value + unit
        let valueSize: CGFloat = combined.count >= 6 ? 20 : (combined.count >= 5 ? 24 : 32)
        label(combined, x: x + 9, y: y + 53, size: valueSize, color: text,
              bold: true, relief: true, maxWidth: width - 18, context: ctx)
        label(sub, x: x + 9, y: y + 70, size: 9, color: dim,
              maxWidth: width - 18, context: ctx)

        let barRect = CGRect(x: x + 9, y: y + 77, width: width - 18, height: 3)
        ctx.setFillColor(track)
        ctx.fill(barRect)
        let filled = max(0, min(1, CGFloat(fraction))) * barRect.width
        if filled > 0 {
            ctx.setFillColor(accent)
            ctx.fill(CGRect(x: barRect.minX, y: barRect.minY, width: filled, height: 3))
        }
    }

    private func separator(y: CGFloat, context ctx: CGContext) {
        ctx.setStrokeColor(border)
        ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: pad, y: y))
        ctx.addLine(to: CGPoint(x: size - pad, y: y))
        ctx.strokePath()
    }

    /// 240×240 小屏上 Helvetica 细体笔画太单薄，常规文字统一用中等字重。
    private static func uiFont(size: CGFloat, bold: Bool) -> CTFont {
        let name = bold ? "Helvetica-Bold" : "HelveticaNeue-Medium"
        return CTFontCreateWithName(name as CFString, size, nil)
    }

    /// UYVY 4:2:2 只保留全分辨率亮度，彩色 / 深色小字会被色度抽样抹成灰雾。
    /// 小字强制向白提亮并完全不透明：白字只走亮度通道，是副屏上最锐利的写法。
    private static func lift(_ color: CGColor, bold: Bool, size: CGFloat) -> CGColor {
        guard let c = color.components, c.count >= 3 else { return color }
        let amount: CGFloat
        if size >= 13 { amount = bold ? 0.10 : 0.14 }
        else { amount = bold ? 0.34 : (size <= 9 ? 0.68 : 0.52) }
        return CGColor(red: c[0] + (1 - c[0]) * amount,
                       green: c[1] + (1 - c[1]) * amount,
                       blue: c[2] + (1 - c[2]) * amount,
                       alpha: 1)
    }

    /// NSStrokeWidth 以字号百分比计：负值 = 填充 + 同色描边。
    /// 把 8~11pt 小字的笔画外扩到 ≥1px 实笔画，抗锯齿不再把细笔画吃掉。
    private static func inkExpansion(_ size: CGFloat) -> CGFloat {
        size <= 11 ? -4.0 : -2.0
    }

    /// 统一文字渲染：整像素对齐 + 硬边发光 + 加粗实笔画 + 无字体平滑。
    /// 本版完全不用 shadow —— 模糊光晕是上一版「发虚」的主因。
    @discardableResult
    private func label(_ string: String, x: CGFloat, y: CGFloat, size: CGFloat,
                       color: CGColor, bold: Bool = false,
                       relief: Bool = false,
                       glow: CGColor? = nil,
                       align: NSTextAlignment = .left,
                       maxWidth: CGFloat? = nil,
                       context ctx: CGContext) -> CGFloat {
        let font = Self.uiFont(size: size, bold: bold)
        let ink = Self.lift(color, bold: bold, size: size)
        let expansion = Self.inkExpansion(size)

        func makeLine(_ text: String, _ fill: CGColor,
                      stroke: CGColor? = nil, strokeWidth: CGFloat = 0) -> CTLine {
            var attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor(cgColor: fill) ?? .white
            ]
            if let stroke {
                attributes[.strokeColor] = NSColor(cgColor: stroke) ?? .white
                attributes[.strokeWidth] = strokeWidth
            }
            let attributed = CFAttributedStringCreate(
                kCFAllocatorDefault, text as CFString, attributes as CFDictionary
            )!
            return CTLineCreateWithAttributedString(attributed)
        }

        // 测量不依赖 context 状态，且与主体使用完全相同的描边参数
        func widthOf(_ text: String) -> CGFloat {
            ceil(CTLineGetImageBounds(
                makeLine(text, ink, stroke: ink, strokeWidth: expansion), nil
            ).width)
        }

        var display = string
        var width = widthOf(display)
        if let limit = maxWidth, width > limit {
            while !display.isEmpty && widthOf(display + "…") > limit {
                display.removeLast()
            }
            display += "…"
            width = widthOf(display)
        }

        var originX = x
        if align == .right { originX = x - width }
        else if align == .center { originX = x - width / 2 }
        // 半像素定位会让 8~10px 小字被抗锯齿抹糊，统一吸附到整像素
        let px = round(originX)
        let py = round(y)

        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        // 上下文 CTM 已上下翻转，这里再翻一次字形，最终显示为正立文字
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)

        // 硬边发光：锐利细描边替代模糊光晕，保留霓虹感但边缘干净
        if let glow {
            let clear = CGColor(red: 0, green: 0, blue: 0, alpha: 0)
            ctx.textPosition = CGPoint(x: px, y: py)
            CTLineDraw(makeLine(display, clear, stroke: glow,
                                strokeWidth: 160 / size), ctx)
        }

        // 浮雕：±1px 硬边，不产生模糊重影
        if relief, size >= 12 {
            let dark = CGColor(red: 0, green: 0, blue: 0, alpha: 0.62)
            ctx.textPosition = CGPoint(x: px, y: py + 1)
            CTLineDraw(makeLine(display, dark), ctx)
            let light = CGColor(red: 1, green: 1, blue: 1, alpha: 0.16)
            ctx.textPosition = CGPoint(x: px, y: py - 1)
            CTLineDraw(makeLine(display, light), ctx)
        }

        // 超采样下单次干净绘制即可：3x 采样让笔画天然实心，
        // 不再叠画（叠画会把边缘压成硬锯齿，反而显得毛糙）。
        let subject = makeLine(display, ink, stroke: ink, strokeWidth: expansion)
        ctx.textPosition = CGPoint(x: px, y: py)
        CTLineDraw(subject, ctx)
        ctx.restoreGState()
        return width
    }

    /// 测量文字实际绘制宽度，用于自适应字号避免重叠（字体与描边须与 label 一致）。
    private func measure(_ text: String, size: CGFloat, bold: Bool,
                         _ ctx: CGContext) -> CGFloat {
        _ = ctx
        let font = Self.uiFont(size: size, bold: bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: NSColor.white,
            .strokeColor: NSColor.white, .strokeWidth: Self.inkExpansion(size)
        ]
        let attributed = CFAttributedStringCreate(
            kCFAllocatorDefault, text as CFString, attrs as CFDictionary
        )!
        return ceil(CTLineGetImageBounds(CTLineCreateWithAttributedString(attributed), nil).width)
    }

    // MARK: - 截图复刻主题

    /// 截图一：大时钟 + CPU / MEM 进度条（黑底、橙色 CPU、绿色内存、蓝色秒数和底条）。
    private func drawClock(_ s: SensorSnapshot, in ctx: CGContext) {
        linear(ctx, CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 240),
               [Self.rgb(32, 33, 38), Self.rgb(11, 12, 16)])

        let grey = Self.rgb(182, 184, 192)
        let white = Self.rgb(250, 250, 252)
        let blue = Self.rgb(86, 182, 255)
        let orange = Self.rgb(240, 156, 96)
        let green = Self.rgb(150, 224, 160)

        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd EEE"
        dateFormatter.locale = Locale(identifier: "en_US")
        label(dateFormatter.string(from: s.date), x: 16, y: 34, size: 13,
              color: grey, relief: true, context: ctx)

        // 时间 + 蓝色秒数作为一个整体按可用宽度自适应：
        // 秒数变成 30、分钟变成 30 等宽数字时也不会与时钟重叠。
        let hhmm = fmt(s.date, "HH:mm")
        let secs = ":" + fmt(s.date, "ss")
        let avail: CGFloat = 208
        var timeSize: CGFloat = 74
        var w1 = measure(hhmm, size: timeSize, bold: true, ctx)
        var secSize = timeSize * 0.42
        var w2 = measure(secs, size: secSize, bold: true, ctx)
        while w1 + w2 + 5 > avail && timeSize > 46 {
            timeSize -= 2
            secSize = timeSize * 0.42
            w1 = measure(hhmm, size: timeSize, bold: true, ctx)
            w2 = measure(secs, size: secSize, bold: true, ctx)
        }
        label(hhmm, x: 16, y: 116, size: timeSize, color: white, bold: true,
              relief: true, glow: Self.rgb(255, 255, 255).copy(alpha: 0.16)!,
              context: ctx)
        label(secs, x: 16 + w1 + 4, y: 116 - (timeSize - secSize) * 0.2,
              size: secSize, color: blue, bold: true, relief: true,
              glow: blue.copy(alpha: 0.6)!, context: ctx)

        func barRow(name: String, percent: Double, color: CGColor, baseline: CGFloat) {
            let track = CGRect(x: 62, y: baseline - 11, width: 128, height: 7)
            box(track.minX - 1, track.minY - 1, track.width + 2, 9, 3,
                Self.rgb(18, 18, 22), Self.rgb(72, 72, 78), 1, ctx)
            ctx.setFillColor(Self.rgb(50, 50, 55))
            ctx.fill(track)
            let filled = max(0, min(1, CGFloat(percent / 100))) * track.width
            if filled > 0 {
                ctx.setFillColor(color)
                ctx.fill(CGRect(x: track.minX, y: track.minY, width: filled, height: 7))
                ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.28))
                ctx.fill(CGRect(x: track.minX, y: track.minY + 5,
                                width: filled, height: 1.5))
            }
            label(name, x: 16, y: baseline, size: 16, color: grey,
                  relief: true, context: ctx)
            label(String(format: "%.0f%%", percent), x: 224, y: baseline,
                  size: 18, color: white, bold: true, relief: true,
                  align: .right, context: ctx)
        }

        barRow(name: "CPU", percent: s.cpuUsage, color: orange, baseline: 161)
        let memoryPercent = memPct(s)
        barRow(name: "MEM", percent: memoryPercent, color: green, baseline: 196)

        let bottomTrack = CGRect(x: 16, y: 212, width: 208, height: 8)
        box(bottomTrack.minX - 1, bottomTrack.minY - 1, bottomTrack.width + 2, 10, 3,
            Self.rgb(18, 18, 22), Self.rgb(72, 72, 78), 1, ctx)
        ctx.setFillColor(Self.rgb(50, 50, 55))
        ctx.fill(bottomTrack)
        let gpuPercent = s.gpuUsage ?? min(100, s.loadAverage / 4 * 100)
        let bottomFilled = max(0, min(1, CGFloat(gpuPercent / 100))) * bottomTrack.width
        ctx.setFillColor(blue)
        ctx.fill(CGRect(x: bottomTrack.minX, y: bottomTrack.minY,
                        width: bottomFilled, height: 8))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.28))
        ctx.fill(CGRect(x: bottomTrack.minX, y: bottomTrack.minY + 6,
                        width: bottomFilled, height: 1.5))
    }

    /// 截图二：中心大霓虹能量球 + 四角 CPU / GPU 占用与日期 / 时间。
    private func drawPlasma(_ s: SensorSnapshot, in ctx: CGContext, phase: TimeInterval) {
        ctx.setFillColor(Self.rgb(5, 5, 8))
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))

        let center = CGPoint(x: 120, y: 120)
        let radius: CGFloat = 88   // 由 71 放大，动态几乎铺满画面

        // 外层光晕
        let halo = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [Self.rgb(120, 58, 220).copy(alpha: 0.42)!,
                     Self.rgb(20, 8, 42).copy(alpha: 0)!] as CFArray,
            locations: [0, 1]
        )!
        ctx.drawRadialGradient(halo, startCenter: center, startRadius: 0,
                               endCenter: center, endRadius: 122, options: [])

        ctx.saveGState()
        ctx.addArc(center: center, radius: radius + 8, startAngle: 0,
                   endAngle: .pi * 2, clockwise: true)
        ctx.clip()

        let core = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [Self.rgb(44, 14, 82).copy(alpha: 0.96)!,
                     Self.rgb(6, 4, 16).copy(alpha: 0.97)!] as CFArray,
            locations: [0, 1]
        )!
        ctx.drawRadialGradient(core, startCenter: center, startRadius: 2,
                               endCenter: center, endRadius: radius + 8, options: [])

        // 体积感：偏左下的蓝紫球体高光
        let volume = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [Self.rgb(96, 42, 178).copy(alpha: 0.6)!,
                     Self.rgb(28, 14, 66).copy(alpha: 0.36)!,
                     Self.rgb(4, 3, 12).copy(alpha: 0)!] as CFArray,
            locations: [0, 0.62, 1]
        )!
        ctx.drawRadialGradient(volume,
                               startCenter: CGPoint(x: center.x - 16, y: center.y + 14),
                               startRadius: 2, endCenter: center,
                               endRadius: radius, options: [])

        // 中心脉动能量核心（放大后中间不再空）
        let pulse = 30 + 7 * sin(phase * 2.3)
        let heart = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [Self.rgb(232, 224, 255).copy(alpha: 0.9)!,
                     Self.rgb(150, 92, 255).copy(alpha: 0.5)!,
                     Self.rgb(60, 20, 130).copy(alpha: 0)!] as CFArray,
            locations: [0, 0.35, 1]
        )!
        ctx.drawRadialGradient(heart, startCenter: center, startRadius: 0,
                               endCenter: center, endRadius: pulse, options: [])
        ctx.setStrokeColor(Self.rgb(220, 200, 255).copy(alpha: 0.55)!)
        ctx.setLineWidth(1.4)
        ctx.addArc(center: center, radius: pulse * 0.92, startAngle: 0,
                   endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()

        let palette = [Self.rgb(70, 226, 255), Self.rgb(214, 78, 255),
                       Self.rgb(126, 112, 255), Self.rgb(255, 84, 170),
                       Self.rgb(120, 255, 210)]
        func polar(_ angle: CGFloat, _ r: CGFloat) -> CGPoint {
            CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
        }
        // 更密、更外扩的流动能量丝
        for index in 0..<48 {
            let seed = phase * 0.5 + Double(index) * 0.135
            let start = CGFloat(index) * 0.26 + CGFloat(seed) * 0.14
            let sweep = .pi * (1.05 + 0.4 * sin(seed * 1.3))
            let r0 = radius * (0.72 + 0.24 * sin(seed * 1.7))
            let r1 = radius * (0.74 + 0.22 * cos(seed))
            let path = CGMutablePath()
            path.move(to: polar(start, r0))
            path.addCurve(to: polar(start + sweep, r1),
                          control1: polar(start + sweep * 0.32, radius * 1.04),
                          control2: polar(start + sweep * 0.72, radius * 0.86))
            let color = palette[index % palette.count]
            ctx.setStrokeColor(color.copy(alpha: 0.8)!)
            ctx.setLineWidth(index % 4 == 0 ? 2.2 : 1.2)
            ctx.setShadow(offset: .zero, blur: 7, color: color.copy(alpha: 0.95)!)
            ctx.addPath(path)
            ctx.strokePath()
        }
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        // 外缘亮环
        ctx.setStrokeColor(Self.rgb(178, 132, 255).copy(alpha: 0.45)!)
        ctx.setLineWidth(2)
        ctx.addArc(center: center, radius: radius + 3, startAngle: 0,
                   endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()
        ctx.restoreGState()

        // 上下暗色渐隐：能量丝放大后仍保证四角读数清晰（作用于整个画布）
        let fade = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [CGColor(red: 0.02, green: 0.02, blue: 0.04, alpha: 0.88),
                     CGColor(red: 0.02, green: 0.02, blue: 0.04, alpha: 0)] as CFArray,
            locations: [0, 1]
        )!
        ctx.drawLinearGradient(fade, start: CGPoint(x: 0, y: 0),
                               end: CGPoint(x: 0, y: 48), options: [])
        ctx.drawLinearGradient(fade, start: CGPoint(x: 0, y: 240),
                               end: CGPoint(x: 0, y: 190), options: [])

        let white = Self.rgb(248, 246, 252)
        let dim = Self.rgb(158, 154, 176)
        let cyan = Self.rgb(120, 216, 255)

        // 两位小数：实时频率的细微变化在 240 屏上也能一眼看出在跳动
        let frequency = s.cpuGHz.map { String(format: "%.2f GHz", $0) } ?? "-- GHz"
        label(frequency, x: 120, y: 25, size: 18, color: Self.rgb(190, 214, 255),
              bold: true, relief: true, glow: Self.rgb(120, 150, 255).copy(alpha: 0.6)!,
              align: .center, context: ctx)

        // 四角不再重复 CPU / GPU：上排占用率，下排日期与时间
        label("CPU LOAD", x: 14, y: 50, size: 9, color: dim, context: ctx)
        label(String(format: "%.0f%%", s.cpuUsage), x: 14, y: 78, size: 26,
              color: white, bold: true, relief: true,
              glow: cyan.copy(alpha: 0.45)!, context: ctx)
        label("GPU LOAD", x: 226, y: 50, size: 9, color: dim,
              align: .right, context: ctx)
        label(s.gpuUsage.map { String(format: "%.0f%%", $0) } ?? "--",
              x: 226, y: 78, size: 26, color: white, bold: true, relief: true,
              glow: Self.rgb(214, 78, 255).copy(alpha: 0.5)!,
              align: .right, context: ctx)

        label("DATE", x: 14, y: 196, size: 9, color: dim, context: ctx)
        label(fmt(s.date, "yyyy/M/d"), x: 14, y: 220, size: 19,
              color: white, bold: true, relief: true, context: ctx)
        label("TIME", x: 226, y: 196, size: 9, color: dim,
              align: .right, context: ctx)
        label(fmt(s.date, "HH:mm:ss"), x: 226, y: 220, size: 19,
              color: white, bold: true, relief: true,
              glow: cyan.copy(alpha: 0.4)!, align: .right, context: ctx)
    }

    /// 动态注入帧 → 240×240，可选择叠加实时监控条。
    func renderInjection(media: CGImage, snapshot s: SensorSnapshot,
                         theme: PanelTheme, overlay: Bool) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(
            data: nil, width: PanelRenderer.side, height: PanelRenderer.side,
            bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.interpolationQuality = .high
        // 先切到「左上角原点」坐标系，复用 label()
        context.translateBy(x: 0, y: CGFloat(PanelRenderer.side))
        context.scaleBy(x: 1, y: -1)

        // 图像本身需要保持原始朝向，临时再翻回 identity 空间做等比裁切填充
        context.saveGState()
        context.translateBy(x: 0, y: CGFloat(PanelRenderer.side))
        context.scaleBy(x: 1, y: -1)
        let mw = CGFloat(media.width), mh = CGFloat(media.height)
        let scale = max(size / mw, size / mh)
        let w = mw * scale, h = mh * scale
        context.draw(media, in: CGRect(x: (size - w) / 2, y: (size - h) / 2,
                                       width: w, height: h))
        context.restoreGState()

        if overlay {
            context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.62))
            context.fill(CGRect(x: 0, y: 205, width: size, height: 35))
            let accent = Self.rgb(theme.accent.0, theme.accent.1, theme.accent.2)
            let memoryPercent = s.memoryTotalGB > 0 ? s.memoryUsedGB / s.memoryTotalGB * 100 : 0
            label(String(format: "CPU %.0f%%  MEM %.0f%%  GPU %@",
                         s.cpuUsage, memoryPercent,
                         s.gpuUsage.map { String(format: "%.0f%%", $0) } ?? "--"),
                  x: 8, y: 228, size: 9, color: .white, context: context)
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm:ss"
            label(formatter.string(from: s.date), x: size - 8, y: 228, size: 9,
                  color: accent, align: .right, context: context)
        }
        return context.makeImage()!
    }

    // MARK: - 官方风格主题（截图复刻 · 全部实时数据 + 动画）

    private func fmt(_ date: Date, _ pattern: String) -> String {
        let f = DateFormatter()
        f.dateFormat = pattern
        return f.string(from: date)
    }

    private func v(_ x: Double?, _ pattern: String = "%.0f") -> String {
        guard let x else { return "--" }
        return String(format: pattern, x)
    }

    private func memPct(_ s: SensorSnapshot) -> Double {
        s.memoryTotalGB > 0 ? s.memoryUsedGB / s.memoryTotalGB * 100 : 0
    }

    /// 显存用量：采集不到时统一显示 --，不显示误导性的 0M。
    private func vramMB(_ s: SensorSnapshot) -> String {
        guard let g = s.gpuVRAMUsedGB, g > 0 else { return "--" }
        return String(format: "%.0fM", g * 1024)
    }

    private func linear(_ ctx: CGContext, _ from: CGPoint, _ to: CGPoint,
                        _ colors: [CGColor]) {
        guard colors.count >= 2 else { return }
        let locs = colors.enumerated().map {
            CGFloat($0.offset) / CGFloat(colors.count - 1)
        }
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                           colors: colors as CFArray, locations: locs)!
        ctx.drawLinearGradient(g, start: from, end: to, options: [])
    }

    private func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
                     _ r: CGFloat, _ fill: CGColor, _ stroke: CGColor? = nil,
                     _ line: CGFloat = 1, _ ctx: CGContext) {
        let path = CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h),
                          cornerWidth: r, cornerHeight: r, transform: nil)
        ctx.setFillColor(fill)
        ctx.addPath(path)
        ctx.fillPath()
        if let stroke {
            ctx.setStrokeColor(stroke)
            ctx.setLineWidth(line)
            ctx.addPath(path)
            ctx.strokePath()
        }
    }

    /// 圆环进度：fraction 0...1，从 12 点方向顺时针。
    private func ring(_ c: CGPoint, _ r: CGFloat, _ width: CGFloat,
                      _ fraction: Double, _ track: CGColor, _ color: CGColor,
                      _ ctx: CGContext, _ start: CGFloat = -.pi / 2,
                      _ sweep: CGFloat = .pi * 2) {
        ctx.setLineCap(.butt)
        ctx.setLineWidth(width)
        ctx.setStrokeColor(track)
        ctx.addArc(center: c, radius: r, startAngle: start,
                   endAngle: start + sweep, clockwise: false)
        ctx.strokePath()
        let f = max(0, min(1, CGFloat(fraction)))
        if f > 0.002 {
            ctx.setStrokeColor(color)
            ctx.addArc(center: c, radius: r, startAngle: start,
                       endAngle: start + sweep * f, clockwise: false)
            ctx.strokePath()
        }
    }

    private func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
                     _ fraction: Double, _ track: CGColor, _ color: CGColor,
                     _ ctx: CGContext) {
        ctx.setFillColor(track)
        ctx.fill(CGRect(x: x, y: y, width: w, height: h))
        let filled = max(0, min(1, CGFloat(fraction))) * w
        if filled > 0 {
            ctx.setFillColor(color)
            ctx.fill(CGRect(x: x, y: y, width: filled, height: h))
        }
    }

    /// phase 驱动的旋转刻度环，给静态仪表加入流动感。
    private func orbitTicks(_ c: CGPoint, _ r: CGFloat, _ phase: TimeInterval,
                            _ color: CGColor, _ ctx: CGContext) {
        let count = 36
        let shift = CGFloat(phase * 0.55).truncatingRemainder(dividingBy: .pi * 2)
        ctx.setStrokeColor(color)
        ctx.setLineWidth(1.2)
        for i in 0..<count {
            let a = CGFloat(i) / CGFloat(count) * .pi * 2 + shift
            let inner = r - (i % 6 == 0 ? 6 : 3)
            ctx.move(to: CGPoint(x: c.x + cos(a) * inner, y: c.y + sin(a) * inner))
            ctx.addLine(to: CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r))
        }
        ctx.strokePath()
    }

    // MARK: - 立体化 / 全屏外框（所有主题统一「拉到位」）

    /// 贴近 240×240 边缘的统一立体外框：外发光 + 主描边 + 内侧暗边 + 顶部高光。
    private func frame3D(_ ctx: CGContext, _ accent: CGColor,
                         inset: CGFloat = 3, corner: CGFloat = 11) {
        let rect = CGRect(x: inset, y: inset,
                          width: size - inset * 2, height: size - inset * 2)
        let path = CGPath(roundedRect: rect, cornerWidth: corner,
                          cornerHeight: corner, transform: nil)

        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 9, color: accent.copy(alpha: 0.55)!)
        ctx.setStrokeColor(accent.copy(alpha: 0.9)!)
        ctx.setLineWidth(2)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()

        // 内侧暗边：形成厚度
        ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.6))
        ctx.setLineWidth(1)
        ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: 2.5, dy: 2.5),
                           cornerWidth: corner - 2, cornerHeight: corner - 2,
                           transform: nil))
        ctx.strokePath()

        // 顶部高光棱线
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
        ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: inset + corner, y: inset + 1.5))
        ctx.addLine(to: CGPoint(x: size - inset - corner, y: inset + 1.5))
        ctx.strokePath()
    }

    /// 沿圆角矩形描边的流动彩虹渐变（卡片仪表外圈）。
    private func rainbowFrame(_ ctx: CGContext, phase: TimeInterval,
                              inset: CGFloat = 3, corner: CGFloat = 12,
                              lineWidth: CGFloat = 5) {
        let rect = CGRect(x: inset, y: inset,
                          width: size - inset * 2, height: size - inset * 2)
        let path = CGPath(roundedRect: rect, cornerWidth: corner,
                          cornerHeight: corner, transform: nil)

        // 底层暗槽 + 外发光，制造凹槽立体感
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 9,
                      color: CGColor(red: 0.55, green: 0.7, blue: 1, alpha: 0.5))
        ctx.setStrokeColor(CGColor(red: 0.04, green: 0.05, blue: 0.09, alpha: 0.95))
        ctx.setLineWidth(lineWidth + 3)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()

        // 色相循环两轮，让四条边都能覆盖完整彩虹（线性渐变沿对角线）
        let hues: [CGColor] = [
            Self.rgb(255, 92, 92), Self.rgb(255, 176, 64),
            Self.rgb(248, 236, 96), Self.rgb(112, 232, 128),
            Self.rgb(80, 208, 244), Self.rgb(112, 128, 255),
            Self.rgb(214, 104, 246), Self.rgb(255, 92, 172),
            Self.rgb(255, 92, 92),
            Self.rgb(255, 176, 64), Self.rgb(248, 236, 96),
            Self.rgb(112, 232, 128), Self.rgb(80, 208, 244),
            Self.rgb(112, 128, 255), Self.rgb(214, 104, 246),
            Self.rgb(255, 92, 172), Self.rgb(255, 92, 92)
        ]
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setLineWidth(lineWidth)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        let shift = CGFloat((phase * 24).truncatingRemainder(dividingBy: 240))
        linear(ctx, CGPoint(x: -shift, y: 0),
               CGPoint(x: 240 - shift, y: 240), hues)
        ctx.restoreGState()

        // 彩虹上沿高光
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.28))
        ctx.setLineWidth(1)
        ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: lineWidth / 2,
                                                     dy: lineWidth / 2),
                           cornerWidth: max(1, corner - 2),
                           cornerHeight: max(1, corner - 2), transform: nil))
        ctx.strokePath()
    }

    /// 立体卡片：投影 + 上亮下暗渐变 + 顶部高光棱 + 双色描边。
    private func bevelBox(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
                          _ r: CGFloat, _ base: CGColor, _ accent: CGColor,
                          _ ctx: CGContext) {
        let rect = CGRect(x: x, y: y, width: w, height: h)
        let path = CGPath(roundedRect: rect, cornerWidth: r,
                          cornerHeight: r, transform: nil)

        // 投影
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -3), blur: 6,
                      color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.72))
        ctx.setFillColor(CGColor(red: 0.02, green: 0.03, blue: 0.06, alpha: 1))
        ctx.addPath(path)
        ctx.fillPath()
        ctx.restoreGState()

        // 由主题基色派生的上亮下暗面板
        let c = base.components ?? [0.1, 0.12, 0.18, 1]
        let cr = c.count > 0 ? c[0] : 0.1
        let cg = c.count > 1 ? c[1] : 0.12
        let cb = c.count > 2 ? c[2] : 0.18
        let light = CGColor(red: min(1, cr * 1.7 + 0.04),
                            green: min(1, cg * 1.7 + 0.04),
                            blue: min(1, cb * 1.7 + 0.05), alpha: 0.98)
        let dark = CGColor(red: cr * 0.5, green: cg * 0.5,
                           blue: cb * 0.55, alpha: 0.98)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        linear(ctx, CGPoint(x: x, y: y), CGPoint(x: x, y: y + h), [light, dark])
        ctx.restoreGState()

        // 顶部高光棱
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.2))
        ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: x + r, y: y + 1))
        ctx.addLine(to: CGPoint(x: x + w - r, y: y + 1))
        ctx.strokePath()

        // 亮描边 + 内侧暗线
        ctx.setStrokeColor(accent.copy(alpha: 0.9)!)
        ctx.setLineWidth(1.3)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.5))
        ctx.setLineWidth(1)
        ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: 2, dy: 2),
                           cornerWidth: max(1, r - 2), cornerHeight: max(1, r - 2),
                           transform: nil))
        ctx.strokePath()
    }

    // MARK: 1. 卡片仪表（深蓝 CPU MOD / GPU MOD / RAM / HDD / DATE）

    private func drawCardDashboard(_ s: SensorSnapshot, in ctx: CGContext,
                                   phase: TimeInterval) {
        linear(ctx, CGPoint(x: 0, y: 0), CGPoint(x: 240, y: 240),
               [Self.rgb(30, 34, 50), Self.rgb(9, 11, 19)])
        ctx.setStrokeColor(Self.rgb(255, 255, 255).copy(alpha: 0.035)!)
        ctx.setLineWidth(7)
        for i in stride(from: -260, through: 260, by: 28) {
            ctx.move(to: CGPoint(x: CGFloat(i), y: 0))
            ctx.addLine(to: CGPoint(x: CGFloat(i) + 240, y: 240))
        }
        ctx.strokePath()

        let panel = Self.rgb(47, 53, 73)
        let edge  = Self.rgb(132, 146, 186)
        let dim   = Self.rgb(166, 178, 206)
        let white = Self.rgb(244, 247, 255)
        let violet = Self.rgb(160, 110, 255)
        let cyan  = Self.rgb(96, 220, 240)
        let track = Self.rgb(24, 28, 42)

        // 卡片铺满 240×240（外沿留给彩虹外圈），统一立体面板
        bevelBox(7, 9, 110, 102, 10, panel, edge, ctx)
        bevelBox(123, 9, 110, 102, 10, panel, edge, ctx)
        bevelBox(7, 115, 70, 116, 10, panel, edge, ctx)
        bevelBox(81, 115, 78, 116, 10, panel, edge, ctx)
        bevelBox(163, 115, 70, 116, 10, panel, edge, ctx)

        label("CPU MOD", x: 14, y: 27, size: 13, color: white, bold: true,
              relief: true, context: ctx)
        label("GPU MOD", x: 130, y: 27, size: 13, color: white, bold: true,
              relief: true, context: ctx)
        label(s.cpuName, x: 14, y: 40, size: 8.5, color: dim,
              maxWidth: 96, context: ctx)
        label(s.gpuName, x: 130, y: 40, size: 8.5, color: dim,
              maxWidth: 96, context: ctx)

        orbitTicks(CGPoint(x: 42, y: 76), 31, phase,
                   Self.rgb(180, 196, 240).copy(alpha: 0.4)!, ctx)
        orbitTicks(CGPoint(x: 158, y: 76), 31, phase + 1.1,
                   Self.rgb(180, 196, 240).copy(alpha: 0.4)!, ctx)
        ring(CGPoint(x: 42, y: 76), 24, 6, s.cpuUsage / 100, track, violet, ctx)
        ring(CGPoint(x: 158, y: 76), 24, 6, (s.gpuUsage ?? 0) / 100,
             track, violet, ctx)
        label(v(s.cpuUsage), x: 42, y: 83, size: 22, color: white,
              bold: true, relief: true, align: .center, context: ctx)
        label(v(s.gpuUsage), x: 158, y: 83, size: 22, color: white,
              bold: true, relief: true, align: .center, context: ctx)
        label("CPU %", x: 42, y: 104, size: 8, color: dim,
              align: .center, context: ctx)
        label("GPU %", x: 158, y: 104, size: 8, color: dim,
              align: .center, context: ctx)

        label("TEMP", x: 70, y: 58, size: 8, color: dim, context: ctx)
        label(v(s.cpuTemp) + "°", x: 112, y: 73, size: 13, color: white,
              relief: true, align: .right, context: ctx)
        label("CLOCK", x: 70, y: 90, size: 8, color: dim, context: ctx)
        label(v(s.cpuGHz, "%.1f") + "G", x: 112, y: 105, size: 13,
              color: white, relief: true, align: .right, context: ctx)
        label("TEMP", x: 184, y: 58, size: 8, color: dim, context: ctx)
        label(v(s.gpuTemp) + "°", x: 227, y: 73, size: 13, color: white,
              relief: true, align: .right, context: ctx)
        label("VRAM", x: 184, y: 90, size: 8, color: dim, context: ctx)
        label(vramMB(s), x: 227, y: 105, size: 11, color: white,
              relief: true, align: .right, context: ctx)

        label("RAM", x: 14, y: 133, size: 12, color: white, bold: true,
              relief: true, context: ctx)
        ring(CGPoint(x: 42, y: 173), 25, 6, memPct(s) / 100, track, cyan, ctx)
        label(v(memPct(s)), x: 42, y: 180, size: 21, color: white,
              bold: true, relief: true, align: .center, context: ctx)
        label("RAM %", x: 42, y: 196, size: 8, color: dim,
              align: .center, context: ctx)
        label(v(s.memoryUsedGB, "%.1f") + "G", x: 42, y: 220, size: 10,
              color: dim, align: .center, context: ctx)

        label("HDD", x: 88, y: 133, size: 12, color: white, bold: true,
              relief: true, context: ctx)
        label("C:", x: 88, y: 150, size: 9, color: dim, context: ctx)
        label(v(s.diskUsedPercent) + "%", x: 152, y: 150, size: 11,
              color: white, align: .right, context: ctx)
        bar(88, 156, 64, 6, (s.diskUsedPercent ?? 0) / 100, track, cyan, ctx)
        label("NETWORK", x: 88, y: 182, size: 11, color: white, bold: true,
              relief: true, context: ctx)
        label("↓" + v(s.netDownMBps, "%.1f"), x: 88, y: 202, size: 10,
              color: dim, context: ctx)
        label("↑" + v(s.netUpMBps, "%.1f"), x: 152, y: 202, size: 10,
              color: dim, align: .right, context: ctx)
        label("MB/s", x: 120, y: 220, size: 8, color: dim,
              align: .center, context: ctx)

        label("DATE", x: 170, y: 133, size: 12, color: white, bold: true,
              relief: true, context: ctx)
        label(fmt(s.date, "yyyy/M/d"), x: 170, y: 159, size: 12,
              color: white, context: ctx)
        label("TIME", x: 170, y: 184, size: 9, color: dim, context: ctx)
        // 右对齐到卡片内沿，避免 22 号字贴边越界
        label(fmt(s.date, "HH:mm"), x: 228, y: 212, size: 20,
              color: white, bold: true, relief: true,
              align: .right, context: ctx)
        // 秒点呼吸
        let pulse = 0.35 + 0.65 * abs(sin(phase * 2.0))
        ctx.setFillColor(Self.rgb(180, 130, 255).copy(alpha: pulse)!)
        ctx.fill(CGRect(x: 170, y: 174, width: 4, height: 4))
    }

    // MARK: 2. ROG 分割仪表（熔岩橙 + 斜线分割）

    private func drawRogSplit(_ s: SensorSnapshot, in ctx: CGContext,
                              phase: TimeInterval) {
        linear(ctx, CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 240),
               [Self.rgb(28, 10, 8), Self.rgb(6, 6, 9)])
        // 熔岩光晕
        let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                              colors: [Self.rgb(255, 84, 24).copy(alpha: 0.28)!,
                                       Self.rgb(255, 84, 24).copy(alpha: 0)!] as CFArray,
                              locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 30, y: 30),
                               startRadius: 0, endCenter: CGPoint(x: 30, y: 30),
                               endRadius: 190, options: [])
        ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 225, y: 225),
                               startRadius: 0, endCenter: CGPoint(x: 225, y: 225),
                               endRadius: 170, options: [])

        let white = Self.rgb(232, 242, 255)
        let dim = Self.rgb(176, 194, 220)
        let line = Self.rgb(122, 170, 224)
        let orange = Self.rgb(255, 104, 70)
        let track = Self.rgb(42, 46, 58)
        let base = Self.rgb(12, 14, 22)

        // 两张卡铺满 240×240（仅留 3px 给统一外框）
        bevelBox(7, 8, 226, 105, 6, base, line, ctx)
        bevelBox(7, 117, 226, 115, 6, base, line, ctx)
        ctx.setStrokeColor(line)
        ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: 11, y: 33)); ctx.addLine(to: CGPoint(x: 229, y: 33))
        ctx.strokePath()
        // 斜分割
        ctx.setStrokeColor(line.copy(alpha: 0.75)!)
        ctx.move(to: CGPoint(x: 118, y: 33)); ctx.addLine(to: CGPoint(x: 170, y: 111))
        ctx.strokePath()
        ctx.move(to: CGPoint(x: 118, y: 111)); ctx.addLine(to: CGPoint(x: 170, y: 33))
        ctx.strokePath()

        label(s.gpuName, x: 14, y: 27, size: 11, color: white, bold: true,
              relief: true, maxWidth: 96, context: ctx)
        label("CPU", x: 120, y: 27, size: 11, color: white, bold: true,
              relief: true, context: ctx)
        label("TEMP " + v(s.cpuTemp) + "°C", x: 228, y: 27, size: 11,
              color: white, relief: true, align: .right, context: ctx)

        ring(CGPoint(x: 44, y: 74), 23, 7, s.cpuUsage / 100, track, orange, ctx)
        ring(CGPoint(x: 196, y: 74), 23, 7, (s.gpuUsage ?? 0) / 100,
             track, orange, ctx)
        label(v(s.cpuUsage), x: 44, y: 80, size: 21, color: white,
              bold: true, relief: true, align: .center, context: ctx)
        label(v(s.gpuUsage), x: 196, y: 80, size: 21, color: white,
              bold: true, relief: true, align: .center, context: ctx)
        label("SPEED", x: 76, y: 58, size: 9, color: dim, context: ctx)
        label(v(s.cpuGHz, "%.1f") + "GHz", x: 76, y: 76, size: 15,
              color: white, bold: true, relief: true, context: ctx)
        label("VRAM", x: 152, y: 58, size: 9, color: dim, context: ctx)
        label(vramMB(s), x: 152, y: 76, size: 13, color: white,
              relief: true, context: ctx)
        label("TEMP", x: 12, y: 109, size: 8, color: dim, context: ctx)
        bar(38, 104, 58, 6, (s.cpuTemp ?? 0) / 100, track, line, ctx)
        label(v(s.gpuTemp) + "°C", x: 228, y: 109, size: 10,
              color: white, align: .right, context: ctx)

        // 下卡（去掉穿过 NETWORK / HDD 文字的斜分割线，保持读数干净）
        ring(CGPoint(x: 46, y: 173), 23, 7, memPct(s) / 100, track, orange, ctx)
        label(v(memPct(s)), x: 46, y: 179, size: 21, color: white,
              bold: true, relief: true, align: .center, context: ctx)
        label(v(s.memoryTotalGB) + "G", x: 46, y: 220, size: 11, color: white,
              align: .center, context: ctx)
        label("RAM", x: 12, y: 133, size: 10, color: dim, context: ctx)

        label("NETWORK", x: 104, y: 138, size: 10, color: dim, context: ctx)
        label(v(s.netUpMBps, "%.1f") + "↑ " + v(s.netDownMBps, "%.1f") + "↓",
              x: 104, y: 155, size: 10, color: white, context: ctx)
        label("HARD DRIVER", x: 104, y: 176, size: 10, color: dim, context: ctx)
        label("C:", x: 104, y: 192, size: 9, color: dim, context: ctx)
        bar(122, 187, 62, 6, (s.diskUsedPercent ?? 0) / 100, track, line, ctx)
        label("VOL " + v(s.volumePercent) + "%", x: 104, y: 212, size: 9,
              color: dim, context: ctx)
        label(fmt(s.date, "HH:mm"), x: 228, y: 138, size: 19,
              color: white, bold: true, relief: true, align: .right, context: ctx)
        label(fmt(s.date, "yyyy/M/d"), x: 228, y: 156, size: 10,
              color: dim, align: .right, context: ctx)
        _ = phase   // 按用户要求不再绘制横贯扫描线；保留签名与其它主题一致
    }

    // MARK: 3. 英雄红（原创红色能量核心，不使用受版权保护的角色/商标）

    private func drawHeroRed(_ s: SensorSnapshot, in ctx: CGContext,
                             phase: TimeInterval) {
        linear(ctx, CGPoint(x: 0, y: 0), CGPoint(x: 240, y: 240),
               [Self.rgb(176, 26, 22), Self.rgb(96, 12, 14)])
        // 蛛网状放射线（原创几何）
        ctx.setStrokeColor(Self.rgb(255, 255, 255).copy(alpha: 0.13)!)
        ctx.setLineWidth(0.8)
        let origin = CGPoint(x: 176, y: 96)
        for i in 0..<18 {
            let a = CGFloat(i) / 18 * .pi * 2 + CGFloat(phase * 0.08)
            ctx.move(to: origin)
            ctx.addLine(to: CGPoint(x: origin.x + cos(a) * 260,
                                    y: origin.y + sin(a) * 260))
        }
        ctx.strokePath()
        // 中央只保留极淡的能量光晕做背景，避免遮挡右侧进度条文字
        let core = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                              colors: [Self.rgb(255, 170, 140).copy(alpha: 0.16)!,
                                       Self.rgb(255, 60, 50).copy(alpha: 0)!] as CFArray,
                              locations: [0, 1])!
        let pulse = 82 + 8 * sin(phase * 2.2)
        ctx.drawRadialGradient(core, startCenter: CGPoint(x: 168, y: 130),
                               startRadius: 0, endCenter: CGPoint(x: 168, y: 130),
                               endRadius: pulse, options: [])

        let white = Self.rgb(255, 240, 234)
        let pale = Self.rgb(255, 196, 180)
        let frame = Self.rgb(255, 190, 170)
        let track = Self.rgb(120, 22, 22)

        label("VALKYRIE", x: 120, y: 28, size: 14, color: white,
              bold: true, relief: true, align: .center, context: ctx)
        label(s.motherboard, x: 120, y: 40, size: 8, color: pale,
              align: .center, context: ctx)

        func infoBox(_ y: CGFloat, _ title: String, _ value: String,
                     _ sub: [String]) {
            box(12, y, 92, 46, 8, Self.rgb(120, 18, 18).copy(alpha: 0.55)!,
                frame, 1, ctx)
            label(title, x: 18, y: y + 15, size: 8, color: pale, context: ctx)
            label(value, x: 96, y: y + 16, size: 15, color: white,
                  bold: true, relief: true, align: .right, context: ctx)
            if sub.count > 0 {
                label(sub[0], x: 18, y: y + 30, size: 7, color: pale, context: ctx)
            }
            if sub.count > 1 && !sub[1].isEmpty {
                label(sub[1], x: 18, y: y + 40, size: 7, color: pale, context: ctx)
            }
        }

        let gpuLabel = v(s.gpuUsage) + "%"
        let gpuSub = "显卡温度 " + v(s.gpuTemp) + "°"
        let gpuVram = "已用显存 " + v(s.gpuVRAMUsedGB.map { $0 * 1024 }) + "M"
        infoBox(50, "显卡利用率", gpuLabel, [gpuSub, ""])
        infoBox(102, "CPU 利用率", v(s.cpuUsage) + "%",
                ["CPU温度 " + v(s.cpuTemp) + "°", "主频 " + v(s.cpuGHz, "%.1f") + "G"])
        infoBox(154, "内存利用率", v(memPct(s)) + "%",
                ["已用 " + v(s.memoryUsedGB, "%.0f") + "G", "共 " + v(s.memoryTotalGB) + "G"])
        _ = gpuVram

        let bars: [(String, Double)] = [
            ("显卡占用", (s.gpuUsage ?? 0) / 100),
            ("CPU占用", s.cpuUsage / 100),
            ("内存占用", memPct(s) / 100),
            ("分区占用", (s.diskUsedPercent ?? 0) / 100)
        ]
        for (index, item) in bars.enumerated() {
            let y: CGFloat = 72 + CGFloat(index) * 38
            label(item.0, x: 122, y: y, size: 9, color: white, context: ctx)
            bar(122, y + 5, 104, 4, item.1, track, Self.rgb(255, 214, 190), ctx)
        }
        label(fmt(s.date, "HH:mm:ss"), x: 226, y: 222, size: 9,
              color: pale, align: .right, context: ctx)
    }

    // MARK: 4. 太空地球（程序化地球 + 左侧指标）

    private func drawEarthBlue(_ s: SensorSnapshot, in ctx: CGContext,
                               phase: TimeInterval) {
        linear(ctx, CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 240),
               [Self.rgb(14, 24, 62), Self.rgb(58, 120, 210)])
        // 星空
        ctx.setFillColor(Self.rgb(255, 255, 255).copy(alpha: 0.55)!)
        for i in 0..<40 {
            let x = CGFloat((i * 73) % 240)
            let y = CGFloat((i * 47) % 240)
            let tw = 0.3 + 0.7 * abs(sin(phase * 1.4 + Double(i)))
            ctx.setFillColor(Self.rgb(255, 255, 255).copy(alpha: tw * 0.5)!)
            ctx.fill(CGRect(x: x, y: y, width: 1.2, height: 1.2))
        }
        // 地球
        let c = CGPoint(x: 182, y: 126)
        let r: CGFloat = 82
        let planet = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                colors: [Self.rgb(96, 186, 255),
                                         Self.rgb(22, 62, 140),
                                         Self.rgb(6, 12, 30)] as CFArray,
                                locations: [0, 0.55, 1])!
        ctx.saveGState()
        ctx.addArc(center: c, radius: r, startAngle: 0,
                   endAngle: .pi * 2, clockwise: false)
        ctx.clip()
        ctx.drawRadialGradient(planet, startCenter: CGPoint(x: c.x - 30, y: c.y - 34),
                               startRadius: 4, endCenter: c, endRadius: r + 10, options: [])
        // 云带 / 陆地轮廓
        ctx.setStrokeColor(Self.rgb(180, 220, 255).copy(alpha: 0.25)!)
        ctx.setLineWidth(3)
        for i in 0..<5 {
            let yy = c.y - 55 + CGFloat(i) * 26 + CGFloat(sin(phase * 0.4 + Double(i))) * 3
            ctx.move(to: CGPoint(x: c.x - r, y: yy))
            ctx.addCurve(to: CGPoint(x: c.x + r, y: yy + 8),
                         control1: CGPoint(x: c.x - 30, y: yy - 12),
                         control2: CGPoint(x: c.x + 34, y: yy + 18))
        }
        ctx.strokePath()
        // 城市灯光
        for i in 0..<26 {
            let a = CGFloat(i) * 0.83 + CGFloat(phase * 0.06)
            let rr = r * (0.35 + 0.5 * CGFloat((i * 7) % 10) / 10)
            let px = c.x + cos(a) * rr
            let py = c.y + sin(a) * rr * 0.8
            ctx.setFillColor(Self.rgb(255, 214, 130).copy(alpha: 0.75)!)
            ctx.fill(CGRect(x: px, y: py, width: 1.6, height: 1.6))
        }
        ctx.restoreGState()
        // 大气光晕
        ctx.setStrokeColor(Self.rgb(120, 200, 255).copy(alpha: 0.5)!)
        ctx.setLineWidth(2)
        ctx.addArc(center: c, radius: r + 1, startAngle: 0,
                   endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()

        let white = Self.rgb(238, 246, 255)
        let dim = Self.rgb(158, 190, 232)
        let cyan = Self.rgb(96, 208, 255)
        // 深色槽 + 细亮边：进度条呈清晰实线，不再像半透明虚线
        let track = Self.rgb(10, 26, 58).copy(alpha: 0.92)!
        let slot  = Self.rgb(150, 196, 240).copy(alpha: 0.6)!

        label(fmt(s.date, "HH:mm"), x: 16, y: 52, size: 33,
              color: white, bold: true, relief: true, context: ctx)
        label(fmt(s.date, "yyyy/M/d"), x: 16, y: 72, size: 15,
              color: white, bold: true, relief: true, context: ctx)
        ctx.setStrokeColor(cyan)
        ctx.setLineWidth(2)
        ctx.addArc(center: CGPoint(x: 24, y: 96), radius: 8,
                   startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()
        label("CPU温度", x: 38, y: 100, size: 9, color: dim, context: ctx)
        label(v(s.cpuTemp), x: 108, y: 102, size: 22,
              color: white, bold: true, relief: true, align: .right, context: ctx)

        let rows: [(String, Double)] = [
            ("CPU占用 (%)", s.cpuUsage / 100),
            ("GPU占用 (%)", (s.gpuUsage ?? 0) / 100),
            ("内存占用 (%)", memPct(s) / 100)
        ]
        for (index, item) in rows.enumerated() {
            let y: CGFloat = 124 + CGFloat(index) * 30
            label(item.0, x: 16, y: y, size: 9, color: white, context: ctx)
            let barY = y + 5
            // 三条线沿球体圆弧收边：右端与球体保持完全相同间距，
            // CPU / GPU 不再戳进球体，也不会与「内存占用」那条线距离不一。
            let dy = barY + 2.5 - c.y
            let halfChord = sqrt(max(0, r * r - dy * dy))
            let right = c.x - halfChord - 12
            let w = max(56, right - 16)
            box(15.5, barY - 0.5, w + 1, 6, 1.5, track, slot, 0.8, ctx)
            bar(16, barY, w, 5, item.1, track, cyan, ctx)
        }
        label("太空地球 · earth outer space", x: 14, y: 218, size: 8,
              color: dim, context: ctx)
        label("VALKYRIE", x: 226, y: 218, size: 10, color: white,
              bold: true, align: .right, context: ctx)
    }

    // MARK: 5. 赛博 HUD（六圆环 + 上传下载）

    private func drawCyberHUD(_ s: SensorSnapshot, in ctx: CGContext,
                              phase: TimeInterval) {
        linear(ctx, CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 240),
               [Self.rgb(6, 18, 30), Self.rgb(3, 8, 16)])
        // 顶部刻度（统一贴边外框由 render 层叠加）
        ctx.setStrokeColor(Self.rgb(80, 220, 255).copy(alpha: 0.65)!)
        for i in 0..<22 {
            let x: CGFloat = 12 + CGFloat(i) * 10
            let h: CGFloat = (i % 5 == 0) ? 6 : 2.5
            ctx.move(to: CGPoint(x: x, y: 7))
            ctx.addLine(to: CGPoint(x: x, y: 7 + h))
        }
        ctx.strokePath()

        let white = Self.rgb(240, 249, 255)
        let dim = Self.rgb(136, 188, 218)
        let blue = Self.rgb(66, 172, 250)
        let magenta = Self.rgb(236, 82, 244)
        let orange = Self.rgb(255, 182, 66)
        let yellow = Self.rgb(255, 228, 82)
        let track = Self.rgb(24, 40, 58)
        let base = Self.rgb(9, 24, 38)

        // 顶部三条信息框放大、立体化
        // 顶部：主板全称在前，温度跟在后面
        bevelBox(10, 11, 220, 21, 4, base, orange, ctx)
        let boardLine = "ROG STRIX " + s.motherboard + " GAMING  " + v(s.cpuTemp) + "°C"
        label(boardLine, x: 120, y: 26, size: 10, color: white,
              relief: true, align: .center, maxWidth: 212, context: ctx)
        bevelBox(28, 34, 90, 20, 4, base, orange, ctx)
        label("主频 " + v(s.cpuGHz, "%.1f") + " GHz", x: 73, y: 48,
              size: 10, color: white, align: .center, context: ctx)
        bevelBox(122, 34, 90, 20, 4, base, Self.rgb(80, 224, 255), ctx)
        label("显存 " + vramMB(s), x: 167, y: 48,
              size: 10, color: white, align: .center, context: ctx)

        // 中央日期时间放大并加浮雕
        label(fmt(s.date, "yyyy/M/d"), x: 120, y: 86, size: 23,
              color: white, bold: true, relief: true,
              glow: Self.rgb(80, 200, 255).copy(alpha: 0.35)!,
              align: .center, context: ctx)
        label(fmt(s.date, "HH:mm"), x: 120, y: 118, size: 30,
              color: white, bold: true, relief: true, align: .center, context: ctx)

        // CPU / GPU 圆环放大，向两侧靠边，避开中央时间
        ring(CGPoint(x: 30, y: 92), 25, 7, s.cpuUsage / 100, track, blue, ctx)
        ring(CGPoint(x: 210, y: 92), 25, 7, (s.gpuUsage ?? 0) / 100,
             track, magenta, ctx)
        label("CPU", x: 30, y: 76, size: 9, color: dim,
              align: .center, context: ctx)
        label(v(s.cpuUsage), x: 30, y: 100, size: 20, color: white,
              bold: true, relief: true, align: .center, context: ctx)
        label("GPU", x: 210, y: 76, size: 9, color: dim,
              align: .center, context: ctx)
        label(v(s.gpuUsage), x: 210, y: 100, size: 20, color: white,
              bold: true, relief: true, align: .center, context: ctx)
        bevelBox(8, 120, 48, 19, 3, base, orange, ctx)
        label(v(s.cpuTemp) + "°C", x: 32, y: 134, size: 11,
              color: white, align: .center, context: ctx)
        bevelBox(184, 120, 48, 19, 3, base, orange, ctx)
        label(v(s.gpuTemp) + "°C", x: 208, y: 134, size: 11,
              color: white, align: .center, context: ctx)

        // 下排三圆环放大
        let lower: [(CGPoint, String, Double, CGColor)] = [
            (CGPoint(x: 42, y: 178), "RAM", memPct(s), blue),
            (CGPoint(x: 120, y: 178), "SSD", s.diskUsedPercent ?? 0, magenta),
            (CGPoint(x: 198, y: 178), "VOICE", s.volumePercent ?? 0, blue)
        ]
        for item in lower {
            ring(item.0, 27, 7, item.2 / 100, track, item.3, ctx)
            label(item.1, x: item.0.x, y: item.0.y - 11, size: 9,
                  color: dim, align: .center, context: ctx)
            label(v(item.2), x: item.0.x, y: item.0.y + 8, size: 20,
                  color: white, bold: true, relief: true,
                  align: .center, context: ctx)
            label("%", x: item.0.x, y: item.0.y + 21, size: 8,
                  color: dim, align: .center, context: ctx)
        }
        bevelBox(96, 134, 48, 16, 3, base, orange, ctx)
        label(v(s.fanRPM) + " RPM", x: 120, y: 146, size: 8,
              color: white, align: .center, context: ctx)

        // 底部上传/下载框拉到贴边
        bevelBox(6, 208, 110, 24, 4, base, yellow, ctx)
        label("上传 " + v(s.netUpMBps, "%.1f") + " MB/S", x: 61, y: 224,
              size: 10, color: white, align: .center, context: ctx)
        bevelBox(124, 208, 110, 24, 4, base, yellow, ctx)
        label("下载 " + v(s.netDownMBps, "%.1f") + " MB/S", x: 179, y: 224,
              size: 10, color: white, align: .center, context: ctx)
        _ = phase   // 按用户要求不再绘制横贯扫描线；保留签名与其它主题一致
    }

    // MARK: 6. 霓虹描边卡片

    private func drawNeonCards(_ s: SensorSnapshot, in ctx: CGContext,
                               phase: TimeInterval) {
        ctx.setFillColor(Self.rgb(8, 9, 13))
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        let white = Self.rgb(242, 249, 255)
        let dim = Self.rgb(152, 166, 190)
        let track = Self.rgb(36, 40, 54)
        let cyan = Self.rgb(92, 232, 224)
        let violet = Self.rgb(190, 130, 255)
        let orange = Self.rgb(255, 122, 96)
        let green = Self.rgb(112, 240, 176)
        let base = Self.rgb(13, 15, 21)

        func neon(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
                  _ color: CGColor) {
            bevelBox(x, y, w, h, 10, base, color, ctx)
        }

        // 全部卡片贴边铺满 240×240，底部中间补卡消除空白
        neon(7, 8, 110, 98, cyan)
        neon(123, 8, 110, 98, violet)
        neon(7, 110, 226, 48, green)
        neon(7, 162, 70, 72, orange)
        neon(81, 162, 78, 72, violet)
        neon(163, 162, 70, 72, cyan)

        label("CPU", x: 14, y: 26, size: 12, color: cyan, bold: true,
              relief: true, context: ctx)
        label(s.cpuName, x: 42, y: 26, size: 9, color: white,
              maxWidth: 70, context: ctx)
        label("GPU", x: 130, y: 26, size: 12, color: violet, bold: true,
              relief: true, context: ctx)
        label(s.gpuName, x: 158, y: 26, size: 9, color: white,
              maxWidth: 68, context: ctx)

        ring(CGPoint(x: 42, y: 74), 23, 6, s.cpuUsage / 100, track, cyan, ctx)
        ring(CGPoint(x: 156, y: 74), 23, 6, (s.gpuUsage ?? 0) / 100,
             track, violet, ctx)
        label("LOAD", x: 42, y: 62, size: 7, color: dim,
              align: .center, context: ctx)
        label(v(s.cpuUsage), x: 42, y: 82, size: 19, color: white,
              bold: true, relief: true, align: .center, context: ctx)
        label("%", x: 42, y: 96, size: 8, color: dim,
              align: .center, context: ctx)
        label("LOAD", x: 156, y: 62, size: 7, color: dim,
              align: .center, context: ctx)
        label(v(s.gpuUsage), x: 156, y: 82, size: 19, color: white,
              bold: true, relief: true, align: .center, context: ctx)
        label("%", x: 156, y: 96, size: 8, color: dim,
              align: .center, context: ctx)

        label("Temp", x: 70, y: 56, size: 8, color: dim, context: ctx)
        bar(70, 60, 40, 5, (s.cpuTemp ?? 0) / 100, track, cyan, ctx)
        label(v(s.cpuTemp) + "°C", x: 112, y: 56, size: 8, color: white,
              align: .right, context: ctx)
        label("Speed", x: 70, y: 78, size: 8, color: dim, context: ctx)
        label(v(s.cpuGHz, "%.1f") + " GHz", x: 112, y: 92, size: 11,
              color: green, bold: true, relief: true, align: .right, context: ctx)
        label("Temp", x: 184, y: 56, size: 8, color: dim, context: ctx)
        bar(184, 60, 40, 5, (s.gpuTemp ?? 0) / 100, track, violet, ctx)
        label(v(s.gpuTemp) + "°C", x: 226, y: 56, size: 8, color: white,
              align: .right, context: ctx)
        label("Vram", x: 184, y: 78, size: 8, color: dim, context: ctx)
        label(vramMB(s), x: 226, y: 92, size: 10, color: white,
              align: .right, context: ctx)

        label("Network", x: 14, y: 128, size: 12, color: green, bold: true,
              relief: true, context: ctx)
        label("UP " + v(s.netUpMBps, "%.1f") + "  DN " + v(s.netDownMBps, "%.1f"),
              x: 14, y: 150, size: 11, color: white, context: ctx)
        label("VOL " + v(s.volumePercent) + "%", x: 118, y: 130, size: 9,
              color: dim, context: ctx)
        label(fmt(s.date, "HH:mm"), x: 226, y: 130, size: 17,
              color: white, bold: true, relief: true, align: .right, context: ctx)
        label(fmt(s.date, "yyyy/M/d"), x: 226, y: 150, size: 9,
              color: dim, align: .right, context: ctx)

        label("RAM", x: 14, y: 180, size: 12, color: orange, bold: true,
              relief: true, context: ctx)
        label(v(s.memoryTotalGB) + "G", x: 14, y: 194, size: 9,
              color: dim, context: ctx)
        ring(CGPoint(x: 42, y: 208), 19, 5, memPct(s) / 100, track, orange, ctx)
        label(v(memPct(s)), x: 42, y: 213, size: 14, color: white,
              bold: true, relief: true, align: .center, context: ctx)

        // 中间卡：系统信息 + 霓虹盾（原创几何），phase 呼吸
        label("SYSTEM", x: 88, y: 178, size: 10, color: violet, bold: true,
              relief: true, context: ctx)
        let shieldAlpha = 0.55 + 0.45 * abs(sin(phase * 1.6))
        ctx.setStrokeColor(violet.copy(alpha: shieldAlpha)!)
        ctx.setLineWidth(1.6)
        let shield = CGMutablePath()
        shield.move(to: CGPoint(x: 120, y: 184))
        shield.addLine(to: CGPoint(x: 131, y: 190))
        shield.addLine(to: CGPoint(x: 129, y: 212))
        shield.addLine(to: CGPoint(x: 120, y: 220))
        shield.addLine(to: CGPoint(x: 111, y: 212))
        shield.addLine(to: CGPoint(x: 109, y: 190))
        shield.closeSubpath()
        ctx.addPath(shield); ctx.strokePath()
        ctx.setStrokeColor(cyan.copy(alpha: shieldAlpha * 0.75)!)
        ctx.addArc(center: CGPoint(x: 120, y: 201), radius: 6,
                   startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()
        label("FAN " + v(s.fanRPM), x: 88, y: 230, size: 8, color: dim,
              context: ctx)

        label("HDD", x: 170, y: 180, size: 11, color: cyan, bold: true,
              relief: true, context: ctx)
        label("C:", x: 170, y: 195, size: 8, color: dim, context: ctx)
        bar(184, 191, 44, 5, (s.diskUsedPercent ?? 0) / 100, track, cyan, ctx)
        label("Temp " + v(s.diskTemp) + "°C", x: 170, y: 212, size: 8,
              color: dim, context: ctx)
        label("Used " + v(s.diskUsedPercent) + "%", x: 170, y: 228, size: 8,
              color: white, context: ctx)
    }

    // MARK: 7. 紫霓虹圆环

    private func drawPurpleRings(_ s: SensorSnapshot, in ctx: CGContext,
                                 phase: TimeInterval) {
        linear(ctx, CGPoint(x: 0, y: 0), CGPoint(x: 240, y: 240),
               [Self.rgb(46, 16, 68), Self.rgb(10, 6, 22)])
        // 背景竖条
        ctx.setFillColor(Self.rgb(255, 255, 255).copy(alpha: 0.035)!)
        for i in 0..<20 {
            let h = CGFloat(20 + (i * 37) % 90)
            ctx.fill(CGRect(x: CGFloat(i) * 12, y: 240 - h, width: 5, height: h))
        }
        let white = Self.rgb(246, 240, 255)
        let dim = Self.rgb(170, 150, 200)
        let pink = Self.rgb(244, 76, 176)
        let soft = Self.rgb(150, 88, 220).copy(alpha: 0.45)!
        let track = Self.rgb(62, 32, 88)

        let rings: [(CGPoint, String, String, String, Double)] = [
            (CGPoint(x: 52, y: 66), "CPU", v(s.cpuGHz, "%.1f"), v(s.cpuUsage), s.cpuUsage),
            (CGPoint(x: 188, y: 66), "GPU", "USED", v(s.gpuUsage), s.gpuUsage ?? 0),
            (CGPoint(x: 52, y: 176), "RAM", v(s.memoryUsedGB * 1024), v(memPct(s)), memPct(s)),
            (CGPoint(x: 188, y: 176), "TEMP", "GPU", v(s.gpuTemp), s.gpuTemp ?? 0)
        ]
        for (index, item) in rings.enumerated() {
            let c = item.0
            ring(c, 34, 7, item.4 / 100, track, pink, ctx, -.pi * 0.75, .pi * 1.5)
            orbitTicks(c, 41, phase + Double(index), soft, ctx)
            label(item.2, x: c.x, y: c.y - 16, size: 10,
                  color: dim, align: .center, context: ctx)
            label(item.3, x: c.x, y: c.y + 8, size: 26,
                  color: white, bold: true, relief: true,
                  align: .center, context: ctx)
            label(item.1, x: c.x, y: c.y + 24, size: 10,
                  color: dim, align: .center, context: ctx)
        }

        label(fmt(s.date, "HH:mm"), x: 120, y: 106, size: 30,
              color: white, bold: true, relief: true,
              align: .center, context: ctx)
        label(fmt(s.date, "yyyy/M/d"), x: 120, y: 126, size: 10,
              color: dim, align: .center, context: ctx)
        label("USED " + v(memPct(s)), x: 120, y: 152, size: 9,
              color: dim, align: .center, context: ctx)
        label("VOL " + v(s.volumePercent), x: 120, y: 166, size: 9,
              color: dim, align: .center, context: ctx)
        label("UP " + v(s.netUpMBps, "%.1f"), x: 120, y: 190, size: 9,
              color: white, align: .center, context: ctx)
        label("DOWN " + v(s.netDownMBps, "%.1f"), x: 120, y: 204, size: 9,
              color: white, align: .center, context: ctx)
        label("VALKYRIE · " + s.cpuName, x: 120, y: 230, size: 8,
              color: dim, align: .center, context: ctx)
    }

    // MARK: 8. 蓝色科技半环仪表

    private func drawTechArcs(_ s: SensorSnapshot, in ctx: CGContext,
                              phase: TimeInterval) {
        linear(ctx, CGPoint(x: 0, y: 0), CGPoint(x: 240, y: 240),
               [Self.rgb(46, 108, 186), Self.rgb(14, 46, 106)])
        // 电路纹理
        ctx.setStrokeColor(Self.rgb(255, 255, 255).copy(alpha: 0.08)!)
        ctx.setLineWidth(1)
        for i in 0..<14 {
            let y = CGFloat(14 + i * 17)
            ctx.move(to: CGPoint(x: 0, y: y))
            ctx.addLine(to: CGPoint(x: 240, y: y))
            ctx.addLine(to: CGPoint(x: 240 - CGFloat(i % 5) * 22, y: y + 8))
        }
        ctx.strokePath()

        let white = Self.rgb(236, 246, 255)
        let dim = Self.rgb(164, 200, 240)
        let red = Self.rgb(255, 78, 62)
        let track = Self.rgb(210, 228, 250).copy(alpha: 0.75)!

        func gauge(_ c: CGPoint, _ title: String, _ value: Double) {
            ring(c, 30, 7, value / 100, track, white, ctx, .pi, .pi)
            ctx.setStrokeColor(red)
            ctx.setLineWidth(3)
            let a = .pi + .pi * max(0, min(1, CGFloat(value / 100)))
            ctx.addArc(center: c, radius: 30, startAngle: a - 0.16,
                       endAngle: a + 0.02, clockwise: false)
            ctx.strokePath()
            label("0", x: c.x - 30, y: c.y + 12, size: 7, color: dim, context: ctx)
            label("50", x: c.x, y: c.y - 28, size: 7, color: dim,
                  align: .center, context: ctx)
            label("100", x: c.x + 30, y: c.y + 12, size: 7, color: dim,
                  align: .right, context: ctx)
            label(title, x: c.x, y: c.y + 32, size: 10, color: white,
                  align: .center, context: ctx)
            label(v(value), x: c.x, y: c.y + 6, size: 16, color: white,
                  bold: true, relief: true, align: .center, context: ctx)
        }

        gauge(CGPoint(x: 48, y: 106), "CPU", s.cpuUsage)
        gauge(CGPoint(x: 128, y: 74), "GPU", s.gpuUsage ?? 0)
        gauge(CGPoint(x: 172, y: 160), "Memory", memPct(s))

        // 右侧温度竖条
        let tx: CGFloat = 216
        let barRect = CGRect(x: tx, y: 26, width: 9, height: 158)
        ctx.setFillColor(Self.rgb(226, 238, 255).copy(alpha: 0.85)!)
        ctx.fill(barRect)
        let tf = max(0, min(1, CGFloat((s.cpuTemp ?? 0) / 100))) * barRect.height
        if tf > 0 {
            ctx.setFillColor(Self.rgb(150, 60, 255))
            ctx.fill(CGRect(x: tx, y: barRect.maxY - tf, width: 9, height: tf))
        }
        ctx.setStrokeColor(Self.rgb(255, 255, 255).copy(alpha: 0.6)!)
        ctx.setLineWidth(1)
        for i in 0...5 {
            let y = barRect.maxY - CGFloat(i) * barRect.height / 5
            ctx.move(to: CGPoint(x: tx + 9, y: y))
            ctx.addLine(to: CGPoint(x: tx + 14, y: y))
        }
        ctx.strokePath()
        label("100", x: 230, y: 30, size: 7, color: dim, align: .right, context: ctx)
        label("0", x: 230, y: 184, size: 7, color: dim, align: .right, context: ctx)
        label("Temp", x: 216, y: 202, size: 8, color: white,
              align: .center, context: ctx)

        label(fmt(s.date, "yyyy-MM-dd  HH:mm:ss"), x: 12, y: 226, size: 11,
              color: white, context: ctx)
        // 扫描光点
        let px = CGFloat(phase * 40).truncatingRemainder(dividingBy: 240)
        ctx.setFillColor(Self.rgb(140, 220, 255).copy(alpha: 0.5)!)
        ctx.fill(CGRect(x: px, y: 210, width: 3, height: 3))
    }

    // MARK: 9. 深蓝罗盘 HUD

    private func drawCompassHUD(_ s: SensorSnapshot, in ctx: CGContext,
                                phase: TimeInterval) {
        linear(ctx, CGPoint(x: 0, y: 0), CGPoint(x: 240, y: 240),
               [Self.rgb(10, 14, 44), Self.rgb(4, 6, 22)])
        let white = Self.rgb(228, 244, 255)
        let dim = Self.rgb(126, 156, 204)
        let cyan = Self.rgb(86, 230, 246)
        let pink = Self.rgb(240, 76, 190)
        let track = Self.rgb(26, 34, 62)

        label("NETWORK", x: 12, y: 26, size: 11, color: cyan,
              bold: true, context: ctx)
        let ul = v(s.netUpMBps, "%.1f")
        let dl = v(s.netDownMBps, "%.1f")
        label("UL: " + ul + " M", x: 12, y: 42, size: 9, color: white, context: ctx)
        label("DL: " + dl + " M", x: 12, y: 56, size: 9, color: white, context: ctx)
        label(fmt(s.date, "yyyy/M/d"), x: 228, y: 30, size: 14,
              color: white, bold: true, align: .right, context: ctx)
        label(fmt(s.date, "HH:mm"), x: 228, y: 52, size: 20,
              color: white, bold: true, align: .right, context: ctx)

        let c = CGPoint(x: 120, y: 118)
        // 外圈旋转刻度
        orbitTicks(c, 54, phase, cyan.copy(alpha: 0.55)!, ctx)
        orbitTicks(c, 46, -phase * 0.7, pink.copy(alpha: 0.45)!, ctx)
        ring(c, 40, 6, s.cpuUsage / 100, track, cyan, ctx)
        ctx.setStrokeColor(Self.rgb(86, 230, 246).copy(alpha: 0.5)!)
        ctx.setLineWidth(1)
        ctx.addArc(center: c, radius: 34, startAngle: 0,
                   endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()
        label(v(s.cpuUsage), x: 120, y: 126, size: 34, color: pink,
              bold: true, relief: true, align: .center, context: ctx)
        label("CPU", x: 120, y: 140, size: 9, color: dim,
              align: .center, context: ctx)

        // 左右小圆
        ring(CGPoint(x: 42, y: 110), 19, 4,
             (s.cpuGHz ?? 0) / 5.5, track, cyan, ctx)
        label(v(s.cpuGHz, "%.1f"), x: 42, y: 115, size: 12, color: white,
              bold: true, align: .center, context: ctx)
        label("GHz", x: 42, y: 128, size: 7, color: dim,
              align: .center, context: ctx)
        ring(CGPoint(x: 198, y: 110), 19, 4,
             (s.gpuUsage ?? 0) / 100, track, pink, ctx)
        label(v(s.gpuUsage), x: 198, y: 115, size: 12, color: white,
              bold: true, align: .center, context: ctx)
        label("GPU", x: 198, y: 128, size: 7, color: dim,
              align: .center, context: ctx)

        label("RAM STATUS", x: 12, y: 176, size: 10, color: pink,
              bold: true, context: ctx)
        label(v(s.memoryUsedGB * 1024) + "M", x: 12, y: 192, size: 10,
              color: white, context: ctx)
        bar(12, 198, 84, 4, memPct(s) / 100, track, cyan, ctx)
        ring(CGPoint(x: 74, y: 214), 13, 3, memPct(s) / 100, track, pink, ctx)
        label(v(memPct(s)), x: 74, y: 218, size: 9, color: white,
              bold: true, align: .center, context: ctx)

        label("GPU RAM", x: 228, y: 176, size: 10, color: cyan,
              bold: true, align: .right, context: ctx)
        label(vramMB(s), x: 228, y: 192, size: 10, color: white,
              align: .right, context: ctx)
        let vramFrac = (s.gpuVRAMTotalGB ?? 0) > 0
            ? (s.gpuVRAMUsedGB ?? 0) / s.gpuVRAMTotalGB! : 0
        bar(144, 198, 84, 4, vramFrac, track, pink, ctx)
        ring(CGPoint(x: 166, y: 214), 13, 3, vramFrac, track, cyan, ctx)
        label(v(s.gpuTemp), x: 166, y: 218, size: 9, color: white,
              bold: true, align: .center, context: ctx)

        label(s.cpuName, x: 120, y: 234, size: 11, color: white,
              bold: true, align: .center, context: ctx)
    }

    // MARK: 12. 双向波纹（用户提供的特写图 + 4.7s 实拍视频复刻）

    /// 标准三角波 -1...1：用于生成截图里那种尖锐的锯齿齿形。
    private func triangle(_ x: CGFloat) -> CGFloat {
        2 / .pi * asin(sin(x))
    }

    /// 确定性伪随机噪声：同一个齿在每一帧都得到相同的值，不会闪烁；
    /// 但不同齿的高度、尖点位置各不相同，得到参考图那种不规则锯齿。
    private func waveNoise(_ n: Int) -> CGFloat {
        var x = UInt64(bitPattern: Int64(n &* 2654435761 &+ 1013904223))
        x ^= x >> 13
        x &*= 1274126177
        x ^= x >> 16
        return CGFloat(x & 0xFFFF) / 65535.0
    }

    /// 双向波纹：约 22 枚尖三角齿。注解明确指出「这条线不是一成不变的，
    /// 是有变化的 —— 有时候平有时候尖」。所以齿高跨度很大（0.10…1.0，
    /// 有的几乎被抹平、有的很尖），并且叠加：
    ///  · 沿圆周的空间包络 —— 6 点方向最尖、12 点方向最平；
    ///  · 随时间缓慢呼吸的整体幅度 —— 同一段波浪时平时尖。
    private func dualWaveAmplitude(_ a: CGFloat, _ t: CGFloat,
                                   _ envelope: CGFloat) -> CGFloat {
        // a 的范围是 0…1.5π（约 4.71 rad），乘 4.6 恰好约 22 齿
        let pos = a * 4.6 + t * 1.1
        let i = Int(floor(pos))
        let f = pos - CGFloat(i)
        let tri: CGFloat = 1 - abs(2 * f - 1)     // 0 → 1 → 0，对称尖三角
        // 齿高随机且跨度极大：接近 0 的齿几乎平直，接近 1 的齿很尖
        let h = 0.10 + waveNoise(i) * 0.90
        // 空间包络：a=π/2（6 点）最尖，a=1.5π（12 点）最平
        let spatial: CGFloat = 0.22 + 0.78 * (0.5 + 0.5 * sin(a))
        // 时间呼吸：整圈幅度在 0.5…1.0 之间缓慢起伏
        let breath: CGFloat = 0.5 + 0.5 * (0.5 + 0.5 * sin(t * 0.6))
        return (tri * h * 2 - 1) * envelope * spatial * breath
    }

    /// 带渐变与流光的粗弧段（洋红 / 青色两条数据弧）。
    private func waveArc(_ c: CGPoint, _ r: CGFloat, _ start: CGFloat,
                         _ sweep: CGFloat, _ colors: [CGColor],
                         _ phase: TimeInterval, _ ctx: CGContext) {
        guard sweep > 0.02 else { return }
        let arc = CGMutablePath()
        arc.addArc(center: c, radius: r, startAngle: start,
                   endAngle: start + sweep, clockwise: false)

        // 外辉光
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 11,
                      color: colors.last?.copy(alpha: 0.85))
        ctx.setStrokeColor(colors[0].copy(alpha: 0.32)!)
        ctx.setLineWidth(19)
        ctx.setLineCap(.butt)
        ctx.addPath(arc)
        ctx.strokePath()
        ctx.restoreGState()

        // 主体：沿弦方向的线性渐变填进描边区域
        ctx.saveGState()
        ctx.addPath(arc)
        ctx.setLineWidth(12)
        ctx.setLineCap(.butt)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        let p0 = CGPoint(x: c.x + cos(start) * r, y: c.y + sin(start) * r)
        let p1 = CGPoint(x: c.x + cos(start + sweep) * r,
                         y: c.y + sin(start + sweep) * r)
        linear(ctx, p0, p1, colors)
        ctx.restoreGState()

        // 流光：一小段亮白沿弧循环移动
        let travel = CGFloat((phase * 0.55).truncatingRemainder(dividingBy: 1))
        let head = start + sweep * travel
        let tail = max(start, head - 0.15)
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.55))
        ctx.setLineWidth(12)
        ctx.setLineCap(.butt)
        ctx.addArc(center: c, radius: r, startAngle: tail,
                   endAngle: head, clockwise: false)
        ctx.strokePath()
    }

    /// 参考图里的粉/青弧是「等宽色带」而非细描边，用填充环形扇区实现。
    /// from → to 可为负向（粉弧从 3 点向上走），因此按差值决定绘制方向。
    private func bandArc(_ c: CGPoint, _ centerR: CGFloat, _ from: CGFloat,
                         _ to: CGFloat, _ width: CGFloat,
                         _ colors: [CGColor], _ ctx: CGContext) {
        let sweep = to - from
        guard abs(sweep) > 0.02, colors.count >= 2 else { return }
        let clockwise = sweep < 0
        let inner = centerR - width / 2
        let outer = centerR + width / 2
        let path = CGMutablePath()
        path.addArc(center: c, radius: outer, startAngle: from,
                    endAngle: to, clockwise: clockwise)
        path.addArc(center: c, radius: inner, startAngle: to,
                    endAngle: from, clockwise: !clockwise)
        path.closeSubpath()
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        linear(ctx, CGPoint(x: c.x + cos(from) * centerR, y: c.y + sin(from) * centerR),
               CGPoint(x: c.x + cos(to) * centerR, y: c.y + sin(to) * centerR), colors)
        ctx.restoreGState()
        // 细微亮边，模拟实拍里的发光边
        ctx.setStrokeColor(colors.last!.copy(alpha: 0.55)!)
        ctx.setLineWidth(0.8)
        ctx.addPath(path)
        ctx.strokePath()
    }

    private func thousands(_ x: Double?) -> String {
        guard let x else { return "--" }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: x)) ?? "\(Int(x))"
    }

    private func drawDualWave(_ s: SensorSnapshot, in ctx: CGContext,
                              phase: TimeInterval) {
        // 参考图是暖黑棕底，不是蓝紫渐变
        linear(ctx, CGPoint(x: 0, y: 0), CGPoint(x: 240, y: 240),
               [Self.rgb(26, 19, 15), Self.rgb(7, 5, 4)])
        let halo: [CGColor] = [
            CGColor(red: 0.16, green: 0.10, blue: 0.07, alpha: 0.45),
            CGColor(red: 0.03, green: 0.02, blue: 0.01, alpha: 0)
        ]
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                              colors: halo as CFArray, locations: [0, 1]) {
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: 120, y: 120),
                                   startRadius: 0,
                                   endCenter: CGPoint(x: 120, y: 120),
                                   endRadius: 122, options: [])
        }
        // 屏幕微尘质感
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.28))
        for item in [(43.0, 52.0, 0.9), (196.0, 62.0, 0.7), (36.0, 168.0, 0.8),
                     (205.0, 186.0, 0.7), (74.0, 205.0, 0.6), (170.0, 42.0, 0.6)] {
            ctx.fillEllipse(in: CGRect(x: item.0, y: item.1,
                                       width: item.2, height: item.2))
        }

        let c = CGPoint(x: 116, y: 124)
        // 实测：12 点白线 r≈88、6 点 r≈119、3 点 r≈98、9 点 r≈107
        // —— 圆心略偏上、半径约 103；锯齿线紧贴白线内侧约 7px。
        let radius: CGFloat = 104         // 外侧光滑白圆线主半径
        let waveR: CGFloat = 97           // 锯齿线：紧贴白线内侧
        let warm = Self.rgb(255, 248, 231)
        let t = CGFloat(phase * 0.5)   // 波形流动速度：放慢，避免齿滚得太快

        // ① 外侧光滑白圆线：3→6→9→12 点走主半径；12 点处径向内凹一个直角台阶，
        //    然后「右上象限 12→3 点」继续走细白线（参考图注解「这里有条线」），
        //    到 3 点再径向外扩回主半径 —— 整条白线是闭合的一圈，不是只画四分之三。
        let notchR = radius - 9
        let outline = CGMutablePath()
        outline.addArc(center: c, radius: radius, startAngle: 0,
                       endAngle: 1.5 * .pi, clockwise: false)   // 3→6→9→12 点
        outline.addLine(to: CGPoint(x: c.x, y: c.y - notchR))   // 12 点内凹台阶
        outline.addArc(center: c, radius: notchR, startAngle: -0.5 * .pi,
                       endAngle: 0, clockwise: false)           // 12→3 点细白线
        outline.addLine(to: CGPoint(x: c.x + radius, y: c.y))   // 3 点外扩台阶
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 5,
                      color: CGColor(red: 1, green: 0.94, blue: 0.78, alpha: 0.40))
        ctx.setStrokeColor(warm.copy(alpha: 0.95)!)
        ctx.setLineWidth(1.7)
        ctx.addPath(outline)
        ctx.strokePath()
        ctx.restoreGState()

        // ② 锯齿波浪线：在白圆线内侧、紧贴白线，只画 3→6→9→12 点（右上粉弧段没有）。
        let wave = CGMutablePath()
        let steps = 480
        let span = 1.5 * .pi
        for i in 0...steps {
            let a = CGFloat(i) / CGFloat(steps) * span
            var envelope: CGFloat = 1
            if a < 0.025 { envelope = a / 0.025 }                 // 3 点几乎立刻满幅
            if a > span - 0.025 { envelope = (span - a) / 0.025 }  // 12 点同样
            let r = waveR + dualWaveAmplitude(a, t, envelope) * 7.6
            let p = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
            if i == 0 { wave.move(to: p) } else { wave.addLine(to: p) }
        }
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 4,
                      color: CGColor(red: 1, green: 0.93, blue: 0.76, alpha: 0.42))
        ctx.setStrokeColor(warm.copy(alpha: 0.95)!)
        ctx.setLineWidth(1.7)
        ctx.addPath(wave)
        ctx.strokePath()
        ctx.restoreGState()

        // ③ 两条数据宽带（按用户 13:34 要求）：青色 = CPU 占用率，粉红 = GPU 占用率。
        //    两条弧的起点都锚在 3 点（正右）：粉弧向上（负角）长到 12 点，
        //    青弧向下（正角）长到 6 点；起点不动，末端随占用率伸缩。
        // 粉弧在白线外侧；青弧移到锯齿波形线（waveR≈97）内侧，不再压住波形。
        let cpu = max(0, min(100, s.cpuUsage))
        let gpu = max(0, min(100, s.gpuUsage ?? 0))
        // 长度严格随占用率走：0% 时只有一小截，100% 时到顶/到底。
        let pinkSweep = 0.12 + gpu / 100 * 1.38             // 粉弧长度 ← GPU
        let cyanSweep = 0.12 + cpu / 100 * 1.33             // 青弧长度 ← CPU
        // 粉弧起点适度下移（略偏上），青弧起点仍略偏下，两者留空隙
        let pinkStart: CGFloat = -0.03
        let cyanStart: CGFloat = 0.09
        bandArc(c, notchR + 9, pinkStart, pinkStart - pinkSweep, 12,
                [Self.rgb(236, 26, 198), Self.rgb(255, 62, 190)], ctx)
        // 波形振幅最大约 7.6px，waveR-8≈89 是波形最内侧；青弧放 radius-24=80
        bandArc(c, radius - 24, cyanStart, cyanStart + cyanSweep, 12,
                [Self.rgb(40, 214, 226), Self.rgb(96, 246, 234)], ctx)

        // 中央数据：每 5 秒在「GPU 温度 / 转速」与「CPU 占用 / 频率」之间轮换，
        // 与实拍视频里的数据轮播一致；日期时间始终为系统实时值。
        let page = Int((phase + 2.2) / 5.0) % 2
        let tag: String, big: String, sub: String
        if page == 0 {
            tag = "GPU"
            big = v(s.gpuTemp, "%.0f") + "°C"
            sub = thousands(s.fanRPM) + " RPM"
        } else {
            tag = "CPU"
            big = v(s.cpuUsage, "%.0f") + "%"
            sub = v(s.cpuGHz, "%.2f") + " GHz"
        }
        var bigSize: CGFloat = 37
        while bigSize > 22 && measure(big, size: bigSize, bold: true, ctx) > 150 {
            bigSize -= 1
        }

        label(fmt(s.date, "yyyy/MM/dd"), x: 120, y: 72, size: 16,
              color: warm, bold: true, align: .center, context: ctx)
        label(fmt(s.date, "HH:mm"), x: 120, y: 111, size: 41,
              color: warm, bold: true, relief: true, align: .center,
              context: ctx)

        ctx.setStrokeColor(warm.copy(alpha: 0.85)!)
        ctx.setLineWidth(1.4)
        ctx.move(to: CGPoint(x: 56, y: 128))
        ctx.addLine(to: CGPoint(x: 99, y: 128))
        ctx.move(to: CGPoint(x: 141, y: 128))
        ctx.addLine(to: CGPoint(x: 184, y: 128))
        ctx.strokePath()
        label(tag, x: 120, y: 133, size: 12, color: warm, bold: true,
              align: .center, context: ctx)

        label(big, x: 120, y: 169, size: bigSize, color: warm,
              bold: true, relief: true,
              glow: CGColor(red: 1, green: 0.86, blue: 0.58, alpha: 0.5),
              align: .center, context: ctx)
        label(sub, x: 120, y: 191, size: 16, color: warm, bold: true,
              align: .center, context: ctx)
    }

    // MARK: - Pixel conversion

    /// CGImage(RGBA) → UYVY 4:2:2，BT.601 studio swing，长度 240*240*2。
    func uyvyPixels(from image: CGImage) -> Data {
        let width = image.width
        let height = image.height
        let bytesPerRow = width * 4
        var rgba = [UInt8](repeating: 0, count: bytesPerRow * height)
        rgba.withUnsafeMutableBytes { raw in
            let context = CGContext(
                data: raw.baseAddress,
                width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }

        var output = Data(capacity: width * height * 2)
        for row in 0..<height {
            let rowStart = row * bytesPerRow
            for column in stride(from: 0, to: width, by: 2) {
                let i0 = rowStart + column * 4
                let i1 = i0 + 4
                let r0 = Int(rgba[i0]), g0 = Int(rgba[i0 + 1]), b0 = Int(rgba[i0 + 2])
                let r1 = Int(rgba[i1]), g1 = Int(rgba[i1 + 1]), b1 = Int(rgba[i1 + 2])

                let y0 = clamp((66 * r0 + 129 * g0 + 25 * b0 + 4096) >> 8)
                let y1 = clamp((66 * r1 + 129 * g1 + 25 * b1 + 4096) >> 8)
                let u0 = (-38 * r0 - 74 * g0 + 112 * b0 + 32768) >> 8
                let u1 = (-38 * r1 - 74 * g1 + 112 * b1 + 32768) >> 8
                let v0 = (112 * r0 - 94 * g0 - 18 * b0 + 32768) >> 8
                let v1 = (112 * r1 - 94 * g1 - 18 * b1 + 32768) >> 8

                output.append(UInt8(clamp((u0 + u1) >> 1)))
                output.append(UInt8(y0))
                output.append(UInt8(clamp((v0 + v1) >> 1)))
                output.append(UInt8(y1))
            }
        }
        return output
    }

    private func clamp(_ value: Int) -> Int {
        min(255, max(0, value))
    }
}

extension CGImage {
    var nsImage: NSImage { NSImage(cgImage: self, size: NSSize(width: width, height: height)) }
}
