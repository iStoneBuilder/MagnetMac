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
//   g = 精修稿·实心粗体（当前采用）：品牌靛紫渐变 + 实心白闪电箭头 + 速度线 + 斜切
//   h = 精修稿·渐变光感：深 navy 渐变 + 琥珀渐变高光闪电箭头 + 速度线 + 斜切
//   i = 参考稿·玻璃蓝 link+下载箭头 + 放射光线（无文档形状，当前采用）
//   j = 参考稿备选：更深蓝 + 更密光线
//   k = i 稿暗色优化变体（运行时暗黑模式 Dock 图标用）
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
    /// g = 精修稿·实心粗体：品牌靛紫渐变徽章 + 实心白色闪电箭头 + 速度线（采用）
    case g
    /// h = 精修稿·渐变光感：深 navy 徽章 + 琥珀渐变+高光闪电箭头 + 速度线
    case h
    /// i = 参考稿·玻璃蓝 link+下载箭头：冰白放射光线徽章 + 玻璃质感链条与箭头（无文档形状，采用）
    case i
    /// j = 参考稿备选：更深的蓝 + 更密光线
    case j
    /// k = i 稿的暗色优化变体：深navy底 + 高对比亮蓝母题（运行时暗黑模式用）
    case k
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
    .g: IconStyle(
        bgTop: CGColor(red: 0.26, green: 0.22, blue: 0.78, alpha: 1),
        bgBottom: CGColor(red: 0.55, green: 0.20, blue: 0.88, alpha: 1),
        bodyTop: CGColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1),
        bodyBottom: CGColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1),
        tip: CGColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1),
        arrow: CGColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1), // 实心字形
        highlightAlpha: 0.10
    ),
    .h: IconStyle(
        bgTop: CGColor(red: 0.10, green: 0.09, blue: 0.22, alpha: 1), // deep navy
        bgBottom: CGColor(red: 0.19, green: 0.18, blue: 0.55, alpha: 1),
        bodyTop: CGColor(red: 0.99, green: 0.83, blue: 0.30, alpha: 1), // amber light
        bodyBottom: CGColor(red: 0.95, green: 0.58, blue: 0.08, alpha: 1), // amber deep
        tip: CGColor(red: 0.99, green: 0.83, blue: 0.30, alpha: 1),
        arrow: CGColor(red: 0.99, green: 0.83, blue: 0.30, alpha: 1),
        highlightAlpha: 0.08
    ),
    .i: IconStyle(
        bgTop: CGColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1),      // ice white
        bgBottom: CGColor(red: 0.86, green: 0.92, blue: 0.99, alpha: 1),    // pale blue
        bodyTop: CGColor(red: 0.38, green: 0.65, blue: 0.98, alpha: 1),     // blue light
        bodyBottom: CGColor(red: 0.11, green: 0.31, blue: 0.93, alpha: 1),  // blue deep
        tip: CGColor(red: 0.58, green: 0.77, blue: 0.98, alpha: 1),         // rays
        arrow: CGColor(red: 0.38, green: 0.65, blue: 0.98, alpha: 1),
        highlightAlpha: 0.0
    ),
    .j: IconStyle(
        bgTop: CGColor(red: 0.92, green: 0.96, blue: 1.00, alpha: 1),
        bgBottom: CGColor(red: 0.73, green: 0.86, blue: 0.98, alpha: 1),
        bodyTop: CGColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 1),
        bodyBottom: CGColor(red: 0.12, green: 0.25, blue: 0.85, alpha: 1),
        tip: CGColor(red: 0.38, green: 0.65, blue: 0.98, alpha: 1),
        arrow: CGColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 1),
        highlightAlpha: 0.0
    ),
    .k: IconStyle(
        bgTop: CGColor(red: 0.04, green: 0.06, blue: 0.16, alpha: 1),      // deep navy
        bgBottom: CGColor(red: 0.10, green: 0.14, blue: 0.42, alpha: 1),
        bodyTop: CGColor(red: 0.55, green: 0.80, blue: 1.00, alpha: 1),     // bright sky
        bodyBottom: CGColor(red: 0.15, green: 0.40, blue: 0.95, alpha: 1),
        tip: CGColor(red: 0.35, green: 0.55, blue: 0.98, alpha: 1),         // rays(暗底低对比)
        arrow: CGColor(red: 0.55, green: 0.80, blue: 1.00, alpha: 1),
        highlightAlpha: 0.0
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

    // i/j/k 变体：参考稿·玻璃蓝 link+下载箭头 + 放射光线（无文档形状；k 为暗色优化）
    if variant == .i || variant == .j || variant == .k {
        drawGlassLinkArrow(variant: variant, style: style, ctx: ctx)
        ctx.restoreGState()
        return
    }

    // g/h 变体：精修稿·粗壮几何闪电+实心箭头+速度线（斜切制造速度感）
    if variant == .g || variant == .h {
        drawBoldLightning(variant: variant, style: style, ctx: ctx)
        ctx.restoreGState()
        return
    }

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

/// 圆角多边形路径（二次曲线倒角，r 为倒角半径）
func roundedPolygonPath(_ pts: [CGPoint], radius r: CGFloat) -> CGMutablePath {
    let path = CGMutablePath()
    let n = pts.count
    for k in 0..<n {
        let prev = pts[(k + n - 1) % n]
        let cur = pts[k]
        let next = pts[(k + 1) % n]
        let inV = CGVector(dx: cur.x - prev.x, dy: cur.y - prev.y)
        let outV = CGVector(dx: next.x - cur.x, dy: next.y - cur.y)
        let inL = max(hypot(inV.dx, inV.dy), 0.001)
        let outL = max(hypot(outV.dx, outV.dy), 0.001)
        let trim = min(r, inL * 0.45, outL * 0.45)
        let p1 = CGPoint(x: cur.x - inV.dx / inL * trim, y: cur.y - inV.dy / inL * trim)
        let p2 = CGPoint(x: cur.x + outV.dx / outL * trim, y: cur.y + outV.dy / outL * trim)
        if k == 0 { path.move(to: p1) } else { path.addLine(to: p1) }
        path.addQuadCurve(to: p2, control: cur)
    }
    path.closeSubpath()
    return path
}

/// 参考稿（i/j）：玻璃质感蓝色主体 = 链条链接(link) + 向下下载箭头；背景放射光线/速度线；
/// 按用户要求去掉参考图背后的白色文档/页面形状。玻璃/高光用顶部白色渐隐叠层实现，
/// 保证小尺寸下形体仍清晰。
func drawGlassLinkArrow(variant: Variant, style: IconStyle, ctx: CGContext) {
    let cx: CGFloat = 512, cy: CGFloat = 512
    let rayCount = variant == .j ? 24 : 18
    let rayAlpha: CGFloat = variant == .j ? 0.5 : (variant == .k ? 0.22 : 0.38)
    // 暗色优化：互锁 halo 用深底色调（白 halo 在暗底会发白）、高光/描边/柔光降 alpha
    let dark = variant == .k
    let haloColor = dark
        ? CGColor(red: 0.04, green: 0.06, blue: 0.16, alpha: 0.95)
        : CGColor(red: 1, green: 1, blue: 1, alpha: 0.95)
    let glossAlpha: CGFloat = dark ? 0.55 : 0.85
    let rimAlpha: CGFloat = dark ? 0.55 : 0.90
    let glowAlpha: CGFloat = dark ? 0.18 : 0.55

    // ---- 放射光线（速度/能量）----
    ctx.saveGState()
    let badge = CGRect(x: 82, y: 82, width: 860, height: 860)
    ctx.addPath(CGPath(roundedRect: badge, cornerWidth: 192, cornerHeight: 192, transform: nil))
    ctx.clip()
    let rayColor = style.tip
    for k in 0..<rayCount {
        let step: CGFloat = (.pi * 2) / CGFloat(rayCount)
        let a = CGFloat(k) * step + step / 2
        let spread: CGFloat = .pi / CGFloat(rayCount) * 0.42
        let r0: CGFloat = 150, R: CGFloat = 620
        let ray = CGMutablePath()
        ray.move(to: CGPoint(x: cx + cos(a - spread) * r0, y: cy + sin(a - spread) * r0))
        ray.addLine(to: CGPoint(x: cx + cos(a - spread * 0.35) * R, y: cy + sin(a - spread * 0.35) * R))
        ray.addLine(to: CGPoint(x: cx + cos(a + spread * 0.35) * R, y: cy + sin(a + spread * 0.35) * R))
        ray.addLine(to: CGPoint(x: cx + cos(a + spread) * r0, y: cy + sin(a + spread) * r0))
        ray.closeSubpath()
        ctx.setFillColor(rayColor.copy(alpha: rayAlpha)!)
        ctx.addPath(ray)
        ctx.fillPath()
    }
    // 中心柔光
    let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [CGColor(red: 1, green: 1, blue: 1, alpha: glowAlpha),
                                   CGColor(red: 1, green: 1, blue: 1, alpha: 0)] as CFArray,
                          locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: cx, y: cy + 60), startRadius: 0,
                           endCenter: CGPoint(x: cx, y: cy + 60), endRadius: 420, options: [])
    ctx.restoreGState()

    // ---- 玻璃蓝主体：链条链接 + 向下箭头 ----
    let motif = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                           colors: [style.bodyTop, style.bodyBottom] as CFArray,
                           locations: [0, 1])!
    func fillMotif(_ path: CGPath) {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.drawLinearGradient(motif, start: CGPoint(x: cx, y: 760), end: CGPoint(x: cx, y: 180),
                               options: [.drawsAfterEndLocation])
        ctx.restoreGState()
    }
    func glossOnClip(_ path: CGPath, topY: CGFloat, bottomY: CGFloat) {
        // 玻璃高光：形体上半部白色渐隐
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                           colors: [CGColor(red: 1, green: 1, blue: 1, alpha: glossAlpha),
                                    CGColor(red: 1, green: 1, blue: 1, alpha: 0.05)] as CFArray,
                           locations: [0, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: cx, y: topY), end: CGPoint(x: cx, y: bottomY),
                               options: [.drawsAfterEndLocation])
        ctx.restoreGState()
    }

    // 链条：两个互锁圆环描边（stadium 环），先白色 halo 再渐变环形成互锁间隙
    func linkPath(center: CGPoint, angle: CGFloat) -> CGPath {
        var t = CGAffineTransform.identity
        t = t.translatedBy(x: center.x, y: center.y)
        t = t.rotated(by: angle)
        let w: CGFloat = 120, h: CGFloat = 210   // 环外尺寸
        let rect = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
        return CGPath(roundedRect: rect, cornerWidth: w / 2, cornerHeight: w / 2, transform: &t)
    }
    let linkA = linkPath(center: CGPoint(x: 430, y: 640), angle: -.pi / 4.5)
    let linkB = linkPath(center: CGPoint(x: 590, y: 540), angle: -.pi / 4.5)
    // 向下箭头（圆角多边形：杆+三角头）
    let arrow = roundedPolygonPath([
        CGPoint(x: 512 - 78, y: 560),
        CGPoint(x: 512 + 78, y: 560),
        CGPoint(x: 512 + 78, y: 400),
        CGPoint(x: 512 + 195, y: 400),
        CGPoint(x: 512, y: 185),
        CGPoint(x: 512 - 195, y: 400),
        CGPoint(x: 512 - 78, y: 400),
    ], radius: 34)

    // 环带渐变填充：描边转轮廓后裁剪再铺渐变（clip 到环带而非整块矩形）
    func fillRing(_ path: CGPath) {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setLineWidth(58)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        ctx.drawLinearGradient(motif, start: CGPoint(x: cx, y: 760), end: CGPoint(x: cx, y: 180),
                               options: [.drawsAfterEndLocation])
        // 玻璃高光：环带顶部白色渐隐
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                           colors: [CGColor(red: 1, green: 1, blue: 1, alpha: 0.55),
                                    CGColor(red: 1, green: 1, blue: 1, alpha: 0.0)] as CFArray,
                           locations: [0, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: cx, y: 780), end: CGPoint(x: cx, y: 520),
                               options: [.drawsAfterEndLocation])
        ctx.restoreGState()
    }

    // 互锁绘制顺序：A halo → B halo → A 环 → B 环 → 箭头（箭头压在最前，参考图式层叠）
    ctx.setStrokeColor(haloColor)
    ctx.setLineWidth(84)
    ctx.addPath(linkA); ctx.strokePath()
    ctx.addPath(linkB); ctx.strokePath()
    fillRing(linkA)
    fillRing(linkB)

    // 箭头：渐变填充 + 玻璃高光 + 细白描边提升小尺寸辨识
    fillMotif(arrow)
    glossOnClip(arrow, topY: 560, bottomY: 330)
    ctx.addPath(arrow)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: rimAlpha))
    ctx.setLineWidth(14)
    ctx.strokePath()
}

/// 精修稿（g/h）：保留「单笔画闪电尾端弯成向下箭头」的一笔构图，但改为成品级
/// 粗壮几何形体：粗描边主笔（150/1024）+ 实心三角箭头 + 两道速度线 + 整体斜切
/// （italic shear ≈8°）制造加速度感。g=实心白形；h=琥珀渐变+顶部高光光感。
func drawBoldLightning(variant: Variant, style: IconStyle, ctx: CGContext) {
    ctx.saveGState()
    // 斜切：x' = x + 0.14y（顶部右倾，速度/加速度感）
    ctx.concatenate(CGAffineTransform(a: 1, b: 0, c: 0.14, d: 1, tx: -0.14 * 512, ty: 0))
    // 居中补偿（斜切+速度线使形心偏左）
    ctx.translateBy(x: 40, y: 0)

    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                          colors: [style.bodyTop, style.bodyBottom] as CFArray,
                          locations: [0, 1])!

    // 主笔中心线：顶起笔 → 左下斜折 → 右上折返 → 长尾弯向箭尖
    let spine = CGMutablePath()
    spine.move(to: CGPoint(x: 572, y: 820))
    spine.addLine(to: CGPoint(x: 402, y: 485))
    spine.addLine(to: CGPoint(x: 632, y: 555))
    spine.addCurve(to: CGPoint(x: 512, y: 230),
                   control1: CGPoint(x: 580, y: 360),
                   control2: CGPoint(x: 522, y: 265))

    // 实心三角箭头（尾端即箭杆，箭头明确朝下=下载）
    let head = CGMutablePath()
    head.move(to: CGPoint(x: 512, y: 150))
    head.addLine(to: CGPoint(x: 362, y: 305))
    head.addLine(to: CGPoint(x: 662, y: 305))
    head.closeSubpath()

    // 速度线（拖曳在闪电首笔斜上方、贴近主体，与运动方向相反=速度感）
    let slash1 = CGMutablePath()
    slash1.move(to: CGPoint(x: 300, y: 742))
    slash1.addLine(to: CGPoint(x: 362, y: 620))
    let slash2 = CGMutablePath()
    slash2.move(to: CGPoint(x: 258, y: 600))
    slash2.addLine(to: CGPoint(x: 300, y: 518))

    func fillGlyph(colorOrGradient: CGColor?) {
        if let colorOrGradient {
            // 实心：主笔描边转轮廓后填充（保证与三角同色系无缝）
            ctx.addPath(spine)
            ctx.setLineWidth(150)
            ctx.replacePathWithStrokedPath()
            ctx.setFillColor(colorOrGradient)
            ctx.fillPath()
            ctx.addPath(head)
            ctx.setFillColor(colorOrGradient)
            ctx.fillPath()
        } else {
            // 渐变：先裁剪到字形轮廓（描边轮廓 ∪ 三角），再铺渐变——避免铺满徽章；
            // saveGState/restore 必须包住 clip，否则会泄漏到速度线等后续绘制
            ctx.saveGState()
            ctx.addPath(spine)
            ctx.setLineWidth(150)
            ctx.replacePathWithStrokedPath()
            ctx.addPath(head)
            ctx.clip()
            ctx.drawLinearGradient(grad, start: CGPoint(x: 512, y: 870),
                                   end: CGPoint(x: 512, y: 150),
                                   options: [.drawsAfterEndLocation])
            ctx.restoreGState()
        }
    }

    if variant == .g {
        fillGlyph(colorOrGradient: style.arrow)
        ctx.setStrokeColor(style.arrow)
    } else {
        fillGlyph(colorOrGradient: nil)
        // 光感：顶部 35% 区域叠白色高光
        ctx.saveGState()
        ctx.addPath(spine)
        ctx.setLineWidth(150)
        ctx.replacePathWithStrokedPath()
        ctx.addPath(head)
        ctx.clip()
        let hl = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                            colors: [CGColor(red: 1, green: 1, blue: 1, alpha: 0.30),
                                     CGColor(red: 1, green: 1, blue: 1, alpha: 0)] as CFArray,
                            locations: [0, 1])!
        ctx.drawLinearGradient(hl, start: CGPoint(x: 512, y: 900), end: CGPoint(x: 512, y: 480),
                               options: [.drawsAfterEndLocation])
        ctx.restoreGState()
        ctx.setStrokeColor(style.tip)
    }

    ctx.setLineWidth(56)
    ctx.setLineCap(.round)
    ctx.addPath(slash1)
    ctx.strokePath()
    ctx.setLineWidth(44)
    ctx.addPath(slash2)
    ctx.strokePath()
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
