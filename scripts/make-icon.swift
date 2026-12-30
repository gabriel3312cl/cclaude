// Genera Resources/AppIcon.icns: dos tarjetas superpuestas (naranja y azul) con un destello,
// que representan dos perfiles de la misma app.
// Uso: swift scripts/make-icon.swift
import AppKit

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
let resources = root.appendingPathComponent("Resources")
let iconset = resources.appendingPathComponent("AppIcon.iconset")

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func drawSpark(_ ctx: CGContext, center: CGPoint, radius: CGFloat, width: CGFloat) {
    ctx.saveGState()
    ctx.setStrokeColor(color(0xFFFFFF))
    ctx.setLineCap(.round)
    ctx.setLineWidth(width)
    for i in 0..<10 {
        let angle = CGFloat(i) * .pi / 5 + .pi / 2
        // Rayos alternados largos y cortos, como un destello dibujado a mano.
        let length = i % 2 == 0 ? radius : radius * 0.78
        ctx.move(to: CGPoint(x: center.x + cos(angle) * radius * 0.16, y: center.y + sin(angle) * radius * 0.16))
        ctx.addLine(to: CGPoint(x: center.x + cos(angle) * length, y: center.y + sin(angle) * length))
    }
    ctx.strokePath()
    ctx.restoreGState()
}

func drawCard(_ ctx: CGContext, center: CGPoint, size: CGFloat, rotation: CGFloat, top: UInt32, bottom: UInt32) {
    ctx.saveGState()
    ctx.translateBy(x: center.x, y: center.y)
    ctx.rotate(by: rotation)
    let rect = CGRect(x: -size / 2, y: -size / 2, width: size, height: size)
    let path = CGPath(roundedRect: rect, cornerWidth: size * 0.23, cornerHeight: size * 0.23, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.04), blur: size * 0.12, color: color(0x1A1A2E, 0.35))
    ctx.addPath(path)
    ctx.setFillColor(color(bottom))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: [color(top), color(bottom)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size / 2), end: CGPoint(x: 0, y: -size / 2), options: [])
    ctx.restoreGState()

    drawSpark(ctx, center: .zero, radius: size * 0.3, width: size * 0.065)
    ctx.restoreGState()
}

func render(px: Int) -> CGImage {
    let s = CGFloat(px) / 1024
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: s, y: s)

    // Fondo: squircle estándar de macOS (824 pt dentro de 1024) con sombra suave.
    let base = CGRect(x: 100, y: 100, width: 824, height: 824)
    let basePath = CGPath(roundedRect: base, cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: color(0x000000, 0.3))
    ctx.addPath(basePath)
    ctx.setFillColor(color(0xF4F1EA))
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(basePath)
    ctx.clip()
    let bg = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                        colors: [color(0xFBF9F4), color(0xE9E4D8)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    ctx.restoreGState()

    // Perfil de atrás (azul) y perfil de adelante (naranja).
    drawCard(ctx, center: CGPoint(x: 600, y: 600), size: 400, rotation: 0.17, top: 0x6FA8F5, bottom: 0x3D6FD9)
    drawCard(ctx, center: CGPoint(x: 432, y: 432), size: 400, rotation: -0.09, top: 0xE8906F, bottom: 0xC9603F)
    return ctx.makeImage()!
}

let fm = FileManager.default
try? fm.removeItem(at: iconset)
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        let png = NSBitmapImageRep(cgImage: render(px: base * scale)).representation(using: .png, properties: [:])!
        try png.write(to: iconset.appendingPathComponent(name))
    }
}
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", resources.appendingPathComponent("AppIcon.icns").path]
try iconutil.run()
iconutil.waitUntilExit()
try? fm.copyItem(at: iconset.appendingPathComponent("icon_512x512@2x.png"),
                 to: resources.appendingPathComponent("AppIcon-preview.png"))
try fm.removeItem(at: iconset)
print(iconutil.terminationStatus == 0 ? "Listo: Resources/AppIcon.icns" : "iconutil falló")
