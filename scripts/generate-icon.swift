#!/usr/bin/env swift
import AppKit
import Foundation

// LocalImage macOS 네이티브 스퀘어클 아이콘 (1024x1024) 생성 후 .icns 변환
let outputDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let icnsPath = (outputDir as NSString).appendingPathComponent("AppIcon.icns")

let fm = FileManager.default
try fm.createDirectory(atPath: outputDir, withIntermediateDirectories: true)

func renderIconPNG(size: Int) -> Data? {
    let s = CGFloat(size)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        NSGraphicsContext.restoreGraphicsState()
        return nil
    }
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let inset = s * 0.095
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let corner = rect.width * 0.225
    let bgPath = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    // 은은한 하단 그림자
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.035, color: NSColor.black.withAlphaComponent(0.32).cgColor)
    ctx.addPath(bgPath)
    ctx.setFillColor(NSColor(calibratedRed: 0.12, green: 0.08, blue: 0.24, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // 배경 그라데이션 (딥 인디고 -> 바이올렛 -> 로즈/코랄)
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        NSColor(calibratedRed: 0.09, green: 0.07, blue: 0.22, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.28, green: 0.13, blue: 0.48, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.62, green: 0.22, blue: 0.52, alpha: 1.0).cgColor
    ] as CFArray
    if let grad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.56, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: rect.minX, y: rect.minY),
            end: CGPoint(x: rect.maxX, y: rect.maxY),
            options: []
        )
    }

    // 상단 좌측 글로우
    let glowColors = [
        NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.45, alpha: 0.34).cgColor,
        NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.45, alpha: 0.0).cgColor
    ] as CFArray
    if let radial = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            radial,
            startCenter: CGPoint(x: rect.maxX - rect.width * 0.28, y: rect.maxY - rect.height * 0.26),
            startRadius: 0,
            endCenter: CGPoint(x: rect.maxX - rect.width * 0.28, y: rect.maxY - rect.height * 0.26),
            endRadius: rect.width * 0.65,
            options: []
        )
    }

    // 내부 유리 테두리
    ctx.addPath(bgPath)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.20).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.008))
    ctx.strokePath()

    // 중앙 프레임(캔버스) 심볼
    let cx = s * 0.5
    let cy = s * 0.49
    let frameW = rect.width * 0.58
    let frameH = rect.height * 0.48
    let frameRect = CGRect(x: cx - frameW / 2, y: cy - frameH / 2, width: frameW, height: frameH)
    let frameCorner = frameH * 0.20
    let framePath = CGPath(roundedRect: frameRect, cornerWidth: frameCorner, cornerHeight: frameCorner, transform: nil)

    ctx.addPath(framePath)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.14).cgColor)
    ctx.fillPath()
    ctx.addPath(framePath)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.90).cgColor)
    ctx.setLineWidth(max(1.5, s * 0.022))
    ctx.strokePath()

    // 캔버스 내부 추상 산맥 실루엣
    ctx.saveGState()
    ctx.addPath(framePath)
    ctx.clip()

    let mtn = CGMutablePath()
    mtn.move(to: CGPoint(x: frameRect.minX - frameW * 0.05, y: frameRect.minY))
    mtn.addLine(to: CGPoint(x: frameRect.minX + frameW * 0.30, y: frameRect.minY + frameH * 0.54))
    mtn.addLine(to: CGPoint(x: frameRect.minX + frameW * 0.56, y: frameRect.minY + frameH * 0.24))
    mtn.addLine(to: CGPoint(x: frameRect.minX + frameW * 0.76, y: frameRect.minY + frameH * 0.44))
    mtn.addLine(to: CGPoint(x: frameRect.maxX + frameW * 0.05, y: frameRect.minY))
    mtn.closeSubpath()

    ctx.addPath(mtn)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.32).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // 우상단 4-포인트 AI 스파크(별)
    let sx = frameRect.maxX - frameW * 0.24
    let sy = frameRect.maxY - frameH * 0.28
    let rOuter = frameH * 0.24
    let rInner = frameH * 0.075
    let spark = CGMutablePath()
    spark.move(to: CGPoint(x: sx, y: sy + rOuter))
    spark.addQuadCurve(to: CGPoint(x: sx + rOuter, y: sy), control: CGPoint(x: sx + rInner, y: sy + rInner))
    spark.addQuadCurve(to: CGPoint(x: sx, y: sy - rOuter), control: CGPoint(x: sx + rInner, y: sy - rInner))
    spark.addQuadCurve(to: CGPoint(x: sx - rOuter, y: sy), control: CGPoint(x: sx - rInner, y: sy - rInner))
    spark.addQuadCurve(to: CGPoint(x: sx, y: sy + rOuter), control: CGPoint(x: sx - rInner, y: sy + rInner))
    spark.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.04, color: NSColor(calibratedRed: 1.0, green: 0.78, blue: 0.55, alpha: 0.90).cgColor)
    ctx.addPath(spark)
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let icnsEntries: [(String, Int)] = [
    ("icp4", 16), ("icp5", 32), ("icp6", 64),
    ("ic07", 128), ("ic08", 256), ("ic09", 512), ("ic10", 1024),
    ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512)
]

var body = Data()
var cachedPNGs: [Int: Data] = [:]

for (chunkType, px) in icnsEntries {
    let pngData: Data
    if let cached = cachedPNGs[px] {
        pngData = cached
    } else if let rendered = renderIconPNG(size: px) {
        cachedPNGs[px] = rendered
        pngData = rendered
    } else {
        continue
    }

    body.append(contentsOf: chunkType.utf8)
    var chunkLen = UInt32(8 + pngData.count).bigEndian
    withUnsafeBytes(of: &chunkLen) { body.append(contentsOf: $0) }
    body.append(pngData)
}

var icnsData = Data()
icnsData.append(contentsOf: "icns".utf8)
var totalLen = UInt32(8 + body.count).bigEndian
withUnsafeBytes(of: &totalLen) { icnsData.append(contentsOf: $0) }
icnsData.append(body)

try icnsData.write(to: URL(fileURLWithPath: icnsPath))
print("Generated: \(icnsPath) (\(icnsData.count) bytes)")
