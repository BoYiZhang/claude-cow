// 生成 ClaudeCow 应用图标：薄荷绿底色 + Clawd 像素形象，输出 1024x1024 PNG。
// 仅依赖 AppKit（Command Line Tools 自带），用 NSBitmapImageRep 离屏绘制，
// 不需要 NSApplication 或窗口服务器。
//
// 用法：swift tools/make_icon.swift
// 产物：Resources/icon-1024.png（再由 sips/iconutil 生成 AppIcon.icns）

import AppKit
import Foundation

let canvas = 1024

// 以脚本自身位置定位仓库根目录，保证在任意 cwd 下执行都能写到 Resources/。
let scriptURL = URL(fileURLWithPath: #filePath)
let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let outputURL = repoRoot.appendingPathComponent("Resources/icon-1024.png")

guard let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: canvas,
    pixelsHigh: canvas,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    FileHandle.standardError.write(Data("错误：无法创建 \(canvas)x\(canvas) 位图\n".utf8))
    exit(1)
}
bitmap.size = NSSize(width: canvas, height: canvas)

guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
    FileHandle.standardError.write(Data("错误：无法创建绘图上下文\n".utf8))
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context

let fullRect = NSRect(x: 0, y: 0, width: canvas, height: canvas)
NSColor.clear.setFill()
fullRect.fill()

// 薄荷绿圆角底：与 App 默认主题一致，让橙色 Clawd 有足够对比。
let inset: CGFloat = 72
let tileRect = fullRect.insetBy(dx: inset, dy: inset)
let tilePath = NSBezierPath(roundedRect: tileRect, xRadius: 220, yRadius: 220)
let topColor = NSColor(srgbRed: 0.902, green: 0.957, blue: 0.925, alpha: 1.0)
let bottomColor = NSColor(srgbRed: 0.796, green: 0.902, blue: 0.847, alpha: 1.0)
if let gradient = NSGradient(colors: [topColor, bottomColor]) {
    gradient.draw(in: tilePath, angle: -90)
} else {
    topColor.setFill()
    tilePath.fill()
}

// 内层细描边，增加一点边界感。
let borderPath = NSBezierPath(
    roundedRect: tileRect.insetBy(dx: 8, dy: 8),
    xRadius: 212,
    yRadius: 212
)
borderPath.lineWidth = 4
NSColor(srgbRed: 0.309, green: 0.620, blue: 0.494, alpha: 0.22).setStroke()
borderPath.stroke()

// Clawd 像素网格：20x14 格，与 App 内 ClawdSprite 形状一致。
let cell: CGFloat = 42
let gridWidth: CGFloat = 20
let gridHeight: CGFloat = 14
let spriteWidth = gridWidth * cell
let spriteHeight = gridHeight * cell
let originX = (CGFloat(canvas) - spriteWidth) / 2
let originY = (CGFloat(canvas) - spriteHeight) / 2

func gridRect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
    NSRect(
        x: originX + x * cell,
        y: CGFloat(canvas) - originY - (y + h) * cell,
        width: w * cell,
        height: h * cell
    )
}

let bodyColor = NSColor(srgbRed: 0.851, green: 0.467, blue: 0.341, alpha: 1.0)
let eyeColor = NSColor(srgbRed: 0.165, green: 0.122, blue: 0.106, alpha: 1.0)

// Clawd 本体：左右小钳、身体、两条腿，带轻微投影。
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
shadow.shadowBlurRadius = 26
shadow.shadowOffset = NSSize(width: 0, height: -14)
NSGraphicsContext.saveGraphicsState()
shadow.set()
bodyColor.setFill()
gridRect(0, 3, 20, 4).fill()      // 左右小钳
gridRect(3, 0, 14, 10).fill()    // 身体
gridRect(5, 10, 3, 3).fill()     // 左腿
gridRect(12, 10, 3, 3).fill()    // 右腿
NSGraphicsContext.restoreGraphicsState()

// 两只黑色方眼。
eyeColor.setFill()
gridRect(5, 2, 2, 2).fill()
gridRect(13, 2, 2, 2).fill()

context.flushGraphics()
NSGraphicsContext.restoreGraphicsState()

guard let pngData = bitmap.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write(Data("错误：PNG 编码失败\n".utf8))
    exit(1)
}

do {
    try FileManager.default.createDirectory(
        at: outputURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    try pngData.write(to: outputURL)
    print("已生成 \(outputURL.path)")
} catch {
    FileHandle.standardError.write(Data("错误：写入 \(outputURL.path) 失败：\(error)\n".utf8))
    exit(1)
}
