#!/usr/bin/env swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Generates a crisp standard macOS AppIcon.icns directly in pure Swift + CoreGraphics
// (no external tools or IconServices XPC dependency required).
guard CommandLine.arguments.count == 2 else {
    fputs("Usage: generate-icon.swift <output-icns-path>\n", stderr)
    exit(1)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])

func renderIconPNGData(size: Int) -> Data? {
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: size * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        return nil
    }

    let s = CGFloat(size)
    let inset = s * 0.08
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = cardRect.width * 0.225

    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    let colors = [
        CGColor(red: 0.07, green: 0.13, blue: 0.23, alpha: 1.0),
        CGColor(red: 0.06, green: 0.35, blue: 0.42, alpha: 1.0)
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
            options: []
        )
    }
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.20))
    ctx.setLineWidth(max(1.0, s * 0.015))
    ctx.strokePath()
    ctx.restoreGState()

    ctx.saveGState()
    let shieldW = s * 0.46
    let shieldH = s * 0.52
    let cx = s * 0.5
    let cy = s * 0.51
    let topY = cy + shieldH * 0.48
    let shoulderY = cy + shieldH * 0.28
    let bottomY = cy - shieldH * 0.52

    let shield = CGMutablePath()
    shield.move(to: CGPoint(x: cx, y: topY))
    shield.addLine(to: CGPoint(x: cx + shieldW * 0.5, y: shoulderY))
    shield.addLine(to: CGPoint(x: cx + shieldW * 0.46, y: cy - shieldH * 0.04))
    shield.addQuadCurve(
        to: CGPoint(x: cx, y: bottomY),
        control: CGPoint(x: cx + shieldW * 0.36, y: cy - shieldH * 0.38)
    )
    shield.addQuadCurve(
        to: CGPoint(x: cx - shieldW * 0.46, y: cy - shieldH * 0.04),
        control: CGPoint(x: cx - shieldW * 0.36, y: cy - shieldH * 0.38)
    )
    shield.addLine(to: CGPoint(x: cx - shieldW * 0.5, y: shoulderY))
    shield.closeSubpath()

    ctx.addPath(shield)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.94))
    ctx.fillPath()

    let lockColor = CGColor(red: 0.07, green: 0.19, blue: 0.29, alpha: 1.0)
    let bodyW = shieldW * 0.42
    let bodyH = shieldH * 0.26
    let bodyRect = CGRect(x: cx - bodyW / 2, y: cy - bodyH * 0.72, width: bodyW, height: bodyH)
    let bodyPath = CGPath(roundedRect: bodyRect, cornerWidth: bodyW * 0.18, cornerHeight: bodyW * 0.18, transform: nil)
    ctx.addPath(bodyPath)
    ctx.setFillColor(lockColor)
    ctx.fillPath()

    let shackleRadius = bodyW * 0.28
    ctx.setStrokeColor(lockColor)
    ctx.setLineWidth(max(1.2, s * 0.032))
    ctx.addArc(
        center: CGPoint(x: cx, y: bodyRect.maxY - shackleRadius * 0.1),
        radius: shackleRadius,
        startAngle: 0,
        endAngle: .pi,
        clockwise: false
    )
    ctx.strokePath()
    ctx.restoreGState()

    let dotD = s * 0.135
    let dotRect = CGRect(x: cardRect.maxX - dotD * 1.45, y: cardRect.minY + dotD * 0.55, width: dotD, height: dotD)
    ctx.setFillColor(CGColor(red: 0.20, green: 0.85, blue: 0.46, alpha: 1.0))
    ctx.fillEllipse(in: dotRect)

    guard let cgImage = ctx.makeImage() else { return nil }
    let mutableData = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(mutableData, UTType.png.identifier as CFString, 1, nil) else {
        return nil
    }
    CGImageDestinationAddImage(dest, cgImage, nil)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return mutableData as Data
}

func appendUInt32BE(_ value: UInt32, to data: inout Data) {
    var big = value.bigEndian
    withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
}

// Standard macOS PNG-backed ICNS chunk types (16px through 1024px @2x).
let chunks: [(fourCC: String, size: Int)] = [
    ("icp4", 16),
    ("ic11", 32),
    ("icp5", 32),
    ("ic12", 64),
    ("ic07", 128),
    ("ic13", 256),
    ("ic08", 256),
    ("ic14", 512),
    ("ic09", 512),
    ("ic10", 1024)
]

var body = Data()
for entry in chunks {
    guard let png = renderIconPNGData(size: entry.size) else {
        fputs("Failed to render \(entry.size)px icon\n", stderr)
        exit(1)
    }
    body.append(contentsOf: entry.fourCC.utf8)
    appendUInt32BE(UInt32(8 + png.count), to: &body)
    body.append(png)
}

var icns = Data("icns".utf8)
appendUInt32BE(UInt32(8 + body.count), to: &icns)
icns.append(body)

try icns.write(to: outputURL, options: .atomic)
