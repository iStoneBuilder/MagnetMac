// make-icon.swift — MagnetMac 应用图标生成器（CoreGraphics 矢量绘制）
//
// 用法：
//   swift Scripts/make-icon.swift --variant a|b --iconset <dir> [--preview <png>]
//
// 设计说明（macOS 图标规范）：
// - 1024 画布，圆角矩形徽章内缩 82pt、圆角半径 192pt（≈0.2237 比例，贴合 macOS Big Sur+ 图标形状）
// - 每个尺寸以矢量重绘（非位图缩放），保证 16px 仍可辨识
// - 主题：磁力（马蹄形磁铁）+ 下载（向下箭头）；深色徽章在深浅色桌面均成立
// 变体：
//   a = 磁铁精修稿（历史方案）：靛紫渐变 + 镀铬磁铁 + 红磁极 + 白箭头
//   b = 磁铁扁平稿（历史方案）：青蓝渐变 + 白磁铁 + 琥珀磁极/箭头
//   c = 闪电+下方箭头（当前采用）：靛紫渐变 + 琥珀闪电 + 白箭头
//   d = 闪电+下方箭头（备选摆法）：青蓝渐变 + 白闪电 + 琥珀箭头
//   e = 草图稿：单笔画闪电+底部弯成下载箭头（描边风格），靛紫渐变 + 白线
//   f = 草图稿备选配色：深 navy 渐变 + 琥珀线
// 责任说明：图标为原创矢量绘制，不引用任何第三方素材。

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - 绘制

enum Variant: String {
    /// a = 磁铁稿（历史方案）
    case a
    /// b = 磁铁扁平稿（历史方案）
    case b
    /// c = 闪电+下方箭头（当前采用）：靛紫渐变 + 琥珀闪电 + 白色箭头
    case c
    /// d = 闪电+下方箭头（备选摆法）：青蓝渐变 + 白色闪电 + 琥珀箭头
    case d
    /// e = 草图稿（单笔画闪电+底部弯成下载箭头）：品牌靛紫渐变 + 白色细描边
    case e
    /// f = 草图稿备选配色：深navy渐变 + 琥珀色描边
    case f
}

struct IconStyle {
    let bgTop: CGColor
    let bgBottom: CGColor
    let bodyTop: CGColor
    let bodyBottom: CGColor
    let tip: CGColor
    let arrow: CGColor
    let highlightAlpha: CGFloat
}

let styles: [Variant: IconStyle] = [
    .a: IconStyle(
        bgTop: CGColor(red: 0.26, green: 0.22, blue: 0.78, alpha: 1),   // indigo
        bgBottom: CGColor(red: 0.55, green: 0.20, blue: 0.88, alpha: 1), // violet
        bodyTop: CGColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1),
        bodyBottom: CGColor(red: 0.71, green: 0.76, blue: 0.85, alpha: 1), // silver
        tip: CGColor(red: 0.90, green: 0.24, blue: 0.24, alpha: 1),     // red poles
        arrow: CGColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1),
        highlightAlpha: 0.10
    ),
    .b: IconStyle(
        bgTop: CGColor(red: 0.05, green: 0.58, blue: 0.53, alpha: 1),   // teal
        bgBottom: CGColor(red: 0.05, green: 0.45, blue: 0.62, alpha: 1), // blue
        bodyTop: CGColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1),
        bodyBottom: CGColor(red: 0.92, green: 0.96, blue: 1.00, alpha: 1),
        tip: CGColor(red: 0.96, green: 0.62, blue: 0.10, alpha: 1),     // amber poles
        arrow: CGColor(red: 0.99, green: 0.87, blue: 0.45, alpha: 1),
        highlightAlpha: 0.06
    ),
    .c: IconStyle(
        bgTop: CGColor(red: 0.26, green: 0.22, blue: 0.78, alpha: 1),
        bgBottom: CGColor(red: 0.55, green: 0.20, blue: 0.88, alpha: 1),
        bodyTop: CGColor(red: 0.99, green: 0.88, blue: 0.28, alpha: 1), // amber bolt top
        bodyBottom: CGColor(red: 0.96, green: 0.62, blue: 0.10, alpha: 1), // amber bolt bottom
        tip: CGColor(red: 0.96, green: 0.62, blue: 0.10, alpha: 1),
        arrow: CGColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1),
        highlightAlpha: 0.10
    ),
    .d: IconStyle(
        bgTop: CGColor(red: 0.05, green: 0.58, blue: 0.53, alpha: 1),
        bgBottom: CGColor(red: 0.05, green: 0.45, blue: 0.62, alpha: 1),
        bodyTop: CGColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1),
        bodyBottom: CGColor(red: 0.92, green: 0.96, blue: 1.00, alpha: 1),
        tip: CGColor(red: 0.99, green: 0.87, blue: 0.45, alpha: 1),
        arrow: CGColor(red: 0.96, green: 0.62, blue: 0.10, alpha: 1),
        highlightAlpha: 0.06
    ),
    .e: IconStyle(
        bgTop: CGColor(red: 0.26, green: 0.22, blue: 0.78, alpha: 1),
        bgBottom: CGColor(red: 0.55, green: 0.20, blue: 0.88, alpha: 1),
        bodyTop: CGColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1),
        bodyBottom: CGColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1),
        tip: CGColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1),
        arrow: CGColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1), // 描边主体色
        highlightAlpha: 0.10
    ),
    .f: IconStyle(
        bgTop: CGColor(red: 0.12, green: 0.11, blue: 0.29, alpha: 1), // deep navy
        bgBottom: CGColor(red: 0.19, green: 0.18, blue: 0.55, alpha: 1),
        bodyTop: CGColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1),
        bodyBottom: CGColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1),
        tip: CGColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1),
        arrow: CGColor(red: 0.98, green: 0.75, blue: 0.14, alpha: 1), // amber stroke
        highlightAlpha: 0.08
    ),
]

/// 在 1024 坐标系内绘制（调用方通过 CGContext scale 适配任意尺寸）
func drawIcon(size: Int, variant: Variant, ctx: CGContext) {
    guard let style = styles[variant] else { return }
    let s = CGFloat(size) / 1024.0
    ctx.saveGState()
    ctx.scaleBy(x: s, y: s)

    // 徽章圆角矩形（macOS 形状：内缩 82、圆角 192）
    let badge = CGRect(x: 82, y: 82, width: 860, height: 860)
    let radius: CGFloat = 192
    let badgePath = CGPath(roundedRect: badge, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.saveGState()
    ctx.addPath(badgePath)
    ctx.clip()
    // 背景渐变
    let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                        colors: [style.bgTop, style.bgBottom] as CFArray,
                        locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 82, y: 942), end: CGPoint(x: 942, y: 82),
                           options: [.drawsAfterEndLocation])
    // 顶部柔和高光
    if style.highlightAlpha > 0 {
        let hl = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                            colors: [CGColor(red: 1, green: 1, blue: 1, alpha: style.highlightAlpha),
                                     CGColor(red: 1, green: 1, blue: 1, alpha: 0)] as CFArray,
                            locations: [0, 1])!
        ctx.drawLinearGradient(hl, start: CGPoint(x: 512, y: 942), end: CGPoint(x: 512, y: 560),
                               options: [.drawsAfterEndLocation])
    }
    ctx.restoreGState()

    // e/f 变体：草图单笔画闪电+底部箭头（描边风格）
    if variant == .e || variant == .f {
        drawSketchStroke(style: style, ctx: ctx)
        ctx.restoreGState()
        return
    }

    // c/d 变体：闪电主体 + 下方下载箭头
    if variant == .c || variant == .d {
        drawBoltAndArrow(style: style, ctx: ctx)
        ctx.restoreGState()
        return
    }

    // ---- 马蹄形磁铁（开口向下）----
    let cx: CGFloat = 512, cy: CGFloat = 507
    let R: CGFloat = 240, r: CGFloat = 132
    let legBottom: CGFloat = 337
    let magnet = CGMutablePath()
    magnet.move(to: CGPoint(x: cx - R, y: legBottom))
    magnet.addLine(to: CGPoint(x: cx - R, y: cy))
    magnet.addArc(center: CGPoint(x: cx, y: cy), radius: R, startAngle: .pi, endAngle: 0,
                  clockwise: true) // 外弧（经过顶部）
    magnet.addLine(to: CGPoint(x: cx + R, y: legBottom))
    magnet.addLine(to: CGPoint(x: cx + r, y: legBottom))
    magnet.addLine(to: CGPoint(x: cx + r, y: cy))
    magnet.addArc(center: CGPoint(x: cx, y: cy), radius: r, startAngle: 0, endAngle: .pi,
                  clockwise: false) // 内弧（经过顶部）
    magnet.addLine(to: CGPoint(x: cx - r, y: legBottom))
    magnet.closeSubpath()

    let bodyGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                              colors: [style.bodyTop, style.bodyBottom] as CFArray,
                              locations: [0, 1])!
    ctx.saveGState()
    ctx.addPath(magnet)
    ctx.clip()
    ctx.drawLinearGradient(bodyGrad, start: CGPoint(x: cx, y: cy + R), end: CGPoint(x: cx, y: legBottom),
                           options: [.drawsAfterEndLocation])
    ctx.restoreGState()

    // 磁极（腿底红色/琥珀色带）
    let tipH: CGFloat = 74
    ctx.setFillColor(style.tip)
    ctx.fill(CGRect(x: cx - R, y: legBottom, width: R - r, height: tipH))
    ctx.fill(CGRect(x: cx + r, y: legBottom, width: R - r, height: tipH))

    // ---- 下载箭头（U 口中央、指向下）----
    let arrow = CGMutablePath()
    let shaftW: CGFloat = 42
    arrow.move(to: CGPoint(x: cx - shaftW, y: 607))
    arrow.addLine(to: CGPoint(x: cx + shaftW, y: 607))
    arrow.addLine(to: CGPoint(x: cx + shaftW, y: 417))
    arrow.addLine(to: CGPoint(x: cx + 88, y: 417))
    arrow.addLine(to: CGPoint(x: cx, y: 277))
    arrow.addLine(to: CGPoint(x: cx - 88, y: 417))
    arrow.addLine(to: CGPoint(x: cx - shaftW, y: 417))
    arrow.closeSubpath()
    ctx.setFillColor(style.arrow)
    ctx.addPath(arrow)
    ctx.fillPath()

    ctx.restoreGState()
}

/// 草图稿（e/f）：单笔画闪电，尾端顺势弯成向下的下载箭头——闪电的尾巴就是箭杆，
/// 箭尖处两笔短弧构成箭头翼。还原 docs/sketches/icon-sketch.jpg 构图，描边风格。
func drawSketchStroke(style: IconStyle, ctx: CGContext) {
    // 主笔：顶起笔 → 左下斜折 → 右上折返 → 长尾弯向下箭尖（箭杆=闪电尾）
    let stroke = CGMutablePath()
    stroke.move(to: CGPoint(x: 572, y: 845))
    stroke.addLine(to: CGPoint(x: 402, y: 500))
    stroke.addLine(to: CGPoint(x: 632, y: 575))
    stroke.addCurve(to: CGPoint(x: 512, y: 200),
                    control1: CGPoint(x: 602, y: 380),
                    control2: CGPoint(x: 527, y: 270))
    // 箭头左翼（自箭尖向左上，长弧保证与箭杆/折返留空）
    stroke.move(to: CGPoint(x: 512, y: 200))
    stroke.addLine(to: CGPoint(x: 362, y: 310))
    // 箭头右翼（自箭尖向右上，浅角张开）
    stroke.move(to: CGPoint(x: 512, y: 200))
    stroke.addLine(to: CGPoint(x: 662, y: 310))

    ctx.saveGState()
    ctx.setStrokeColor(style.arrow)
    ctx.setLineWidth(88)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.addPath(stroke)
    ctx.strokePath()
    ctx.restoreGState()
}

/// 闪电 + 下方箭头（c/d 变体主视觉）：闪电象征速度/能量，下方箭头表下载方向。
/// 闪电轮廓取自经典 zap 形（六点多边形），每尺寸矢量重绘保证小尺寸可辨识。
func drawBoltAndArrow(style: IconStyle, ctx: CGContext) {
    let cx: CGFloat = 512
    // 闪电（y 向上）：顶尖 → 左中 → 内折 → 底尖 → 右中 → 内折
    let bolt = CGMutablePath()
    bolt.move(to: CGPoint(x: cx + 48, y: 860))
    bolt.addLine(to: CGPoint(x: cx - 192, y: 584))
    bolt.addLine(to: CGPoint(x: cx - 24, y: 584))
    bolt.addLine(to: CGPoint(x: cx - 48, y: 404))
    bolt.addLine(to: CGPoint(x: cx + 192, y: 630))
    bolt.addLine(to: CGPoint(x: cx + 24, y: 630))
    bolt.closeSubpath()

    let boltGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                              colors: [style.bodyTop, style.bodyBottom] as CFArray,
                              locations: [0, 1])!
    ctx.saveGState()
    ctx.addPath(bolt)
    ctx.clip()
    ctx.drawLinearGradient(boltGrad, start: CGPoint(x: cx, y: 860), end: CGPoint(x: cx, y: 404),
                           options: [.drawsAfterEndLocation])
    ctx.restoreGState()

    // 下方下载箭头
    let arrow = CGMutablePath()
    let shaftW: CGFloat = 44
    arrow.move(to: CGPoint(x: cx - shaftW, y: 360))
    arrow.addLine(to: CGPoint(x: cx + shaftW, y: 360))
    arrow.addLine(to: CGPoint(x: cx + shaftW, y: 230))
    arrow.addLine(to: CGPoint(x: cx + 105, y: 230))
    arrow.addLine(to: CGPoint(x: cx, y: 150))
    arrow.addLine(to: CGPoint(x: cx - 105, y: 230))
    arrow.addLine(to: CGPoint(x: cx - shaftW, y: 230))
    arrow.closeSubpath()
    ctx.setFillColor(style.arrow)
    ctx.addPath(arrow)
    ctx.fillPath()
}

func renderPNG(size: Int, variant: Variant) -> CGImage {
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                        bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    // 透明底
    ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))
    drawIcon(size: size, variant: variant, ctx: ctx)
    return ctx.makeImage()!
}

func writePNG(_ image: CGImage, to url: URL) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

// MARK: - CLI

let args = CommandLine.arguments
func argValue(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

let variant = Variant(rawValue: argValue("--variant") ?? "a") ?? .a
guard let iconsetDir = argValue("--iconset") else {
    FileHandle.standardError.write("--iconset <dir> 必填\n".data(using: .utf8)!)
    exit(2)
}

let iconsetName: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]

let fm = FileManager.default
try? fm.removeItem(atPath: iconsetDir)
try! fm.createDirectory(atPath: iconsetDir, withIntermediateDirectories: true)
for (name, size) in iconsetName {
    let img = renderPNG(size: size, variant: variant)
    writePNG(img, to: URL(fileURLWithPath: iconsetDir).appendingPathComponent("\(name).png"))
}
if let previewPath = argValue("--preview") {
    writePNG(renderPNG(size: 1024, variant: variant), to: URL(fileURLWithPath: previewPath))
}
print("iconset written: \(iconsetDir) (variant \(variant.rawValue))")
