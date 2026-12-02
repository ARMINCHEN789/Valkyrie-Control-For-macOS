import AppKit
import CoreGraphics

let width = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil, width: width, height: width,
    bitsPerComponent: 8, bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else { fatalError("context") }

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor {
    CGColor(red: r/255, green: g/255, blue: b/255, alpha: 1)
}

// 深色圆角底板
let backgroundPath = CGPath(
    roundedRect: CGRect(x: 0, y: 0, width: width, height: width),
    cornerWidth: 224, cornerHeight: 224, transform: nil
)
ctx.addPath(backgroundPath)
ctx.setFillColor(rgb(10, 16, 30))
ctx.fillPath()

ctx.saveGState()
ctx.addPath(backgroundPath)
ctx.clip()
ctx.drawLinearGradient(
    CGGradient(
        colorsSpace: colorSpace,
        colors: [rgb(24, 52, 86).copy(alpha: 0.85)!, rgb(10, 16, 30).copy(alpha: 0)!] as CFArray,
        locations: [0, 1]
    )!,
    start: CGPoint(x: 80, y: 1024),
    end: CGPoint(x: 980, y: 100),
    options: []
)
ctx.restoreGState()

// 圆形副屏意象
let center = CGPoint(x: 512, y: 512)
ctx.setStrokeColor(rgb(64, 216, 236).copy(alpha: 0.95)!)
ctx.setLineWidth(30)
ctx.setShadow(offset: .zero, blur: 28, color: rgb(64, 216, 236).copy(alpha: 0.6)!)
ctx.addArc(center: center, radius: 320, startAngle: 0, endAngle: .pi * 2, clockwise: true)
ctx.strokePath()
ctx.setShadow(offset: .zero, blur: 0, color: nil)

ctx.setStrokeColor(rgb(92, 142, 255).copy(alpha: 0.5)!)
ctx.setLineWidth(8)
ctx.addArc(center: center, radius: 270, startAngle: 0, endAngle: .pi * 2, clockwise: true)
ctx.strokePath()

// 文字：CoreText 在 identity textMatrix 下，字形相对 CGContext 的左下坐标系是正的
func drawText(_ text: String, fontSize: CGFloat, baselineFromTop: CGFloat, color: CGColor) {
    let font = CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
    let attributes: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor(cgColor: color) ?? .white
    ]
    let attributed = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attributes as CFDictionary)!
    let line = CTLineCreateWithAttributedString(attributed)
    let textWidth = CTLineGetImageBounds(line, ctx).width
    ctx.saveGState()
    ctx.textMatrix = .identity
    ctx.textPosition = CGPoint(x: center.x - textWidth / 2, y: CGFloat(width) - baselineFromTop)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

drawText("VK", fontSize: 190, baselineFromTop: 575, color: rgb(240, 248, 255))
drawText("VALKYRIE", fontSize: 38, baselineFromTop: 636, color: rgb(96, 220, 240))
drawText("MAC CONTROL", fontSize: 27, baselineFromTop: 681, color: rgb(150, 190, 230))

// 扇叶点缀
ctx.setFillColor(rgb(64, 216, 236).copy(alpha: 0.9)!)
for index in 0..<3 {
    let angle = -CGFloat.pi/2 + CGFloat(index) * .pi * 2/3
    let x = center.x + cos(angle) * 390
    let y = center.y + sin(angle) * 390
    ctx.addArc(center: CGPoint(x: x, y: y), radius: 13, startAngle: 0, endAngle: .pi * 2, clockwise: true)
    ctx.fillPath()
}

let image = ctx.makeImage()!
let representation = NSBitmapImageRep(cgImage: image)
guard let data = representation.representation(using: .png, properties: [:]) else {
    fatalError("png")
}
let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
try data.write(to: URL(fileURLWithPath: output))
print("wrote \(output)")
