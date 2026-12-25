// Rysuje ikonę programu i zapisuje Resources/AppIcon.icns (oraz podgląd PNG, jeśli podasz ścieżkę).
// Użycie: swift Resources/make-icon.swift [podgląd.png]
import AppKit

func color(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, alpha: 1)
}

/// Rysunek w układzie 1024×1024, przeskalowany do `size` pikseli.
func png(_ size: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: Double(size) / 1024, y: Double(size) / 1024)

    func fill(_ path: CGPath, _ top: UInt32, _ bottom: UInt32, from: Double, to: Double) {
        c.saveGState()
        c.addPath(path)
        c.clip()
        let gradient = CGGradient(colorsSpace: space, colors: [color(top), color(bottom)] as CFArray, locations: nil)!
        c.drawLinearGradient(gradient, start: CGPoint(x: 0, y: from), end: CGPoint(x: 0, y: to),
                             options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    }

    // Tło: kwadrat o zaokrąglonych rogach z marginesem, jak w ikonach macOS.
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -12 * Double(size) / 1024), blur: 28 * Double(size) / 1024,
                color: CGColor(gray: 0, alpha: 0.35))
    c.addPath(tile)
    c.setFillColor(color(0x1E1E20))
    c.fillPath()
    c.restoreGState()
    fill(tile, 0x3A3A40, 0x17171A, from: 924, to: 100)

    func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

    // Trochę oddechu od krawędzi kafelka: rysunek pomniejszony i wyśrodkowany.
    c.translateBy(x: 512, y: 512)
    c.scaleBy(x: 0.92, y: 0.92)
    c.translateBy(x: -518, y: -513)

    // Ptak śpiewający w prawo: głowa, otwarty dziób, brzuch i ogon.
    let bird = CGMutablePath()
    bird.move(to: point(412, 742))
    bird.addCurve(to: point(542, 668), control1: point(474, 746), control2: point(522, 716))
    bird.addLine(to: point(650, 660))                                   // górna część dzioba
    bird.addLine(to: point(556, 610))                                   // kącik
    bird.addLine(to: point(626, 556))                                   // dolna część dzioba
    bird.addLine(to: point(540, 560))
    bird.addCurve(to: point(372, 338), control1: point(552, 446), control2: point(484, 358))
    bird.addCurve(to: point(168, 262), control1: point(320, 328), control2: point(262, 298))
    bird.addCurve(to: point(236, 420), control1: point(188, 324), control2: point(208, 374))
    bird.addCurve(to: point(286, 610), control1: point(268, 474), control2: point(276, 546))
    bird.addCurve(to: point(412, 742), control1: point(298, 690), control2: point(346, 738))
    bird.closeSubpath()
    fill(bird, 0xFFC04D, 0xFF7A1A, from: 742, to: 262)

    // Skrzydło i oko w kolorze tła.
    let wing = CGMutablePath()
    wing.move(to: point(318, 544))
    wing.addCurve(to: point(468, 484), control1: point(378, 566), control2: point(446, 542))
    wing.addCurve(to: point(260, 388), control1: point(434, 404), control2: point(346, 376))
    wing.addCurve(to: point(318, 544), control1: point(300, 436), control2: point(316, 488))
    wing.closeSubpath()
    c.addPath(wing)
    c.addEllipse(in: CGRect(x: 440, y: 632, width: 46, height: 46))
    c.setFillColor(color(0x262629))
    c.fillPath()

    // Pogłos: trzy coraz słabsze fale od dzioba.
    c.setLineWidth(40)
    c.setLineCap(.round)
    for (radius, alpha) in [(104.0, 1.0), (178, 0.65), (252, 0.35)] {
        c.addArc(center: point(596, 610), radius: radius, startAngle: -0.66, endAngle: 0.66, clockwise: false)
        c.setStrokeColor(color(0xFFA033).copy(alpha: alpha)!)
        c.strokePath()
    }

    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try png(points).write(to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
    try png(points * 2).write(to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", resources.appendingPathComponent("AppIcon.icns").path]
try iconutil.run()
iconutil.waitUntilExit()
try FileManager.default.removeItem(at: iconset)
if CommandLine.arguments.count > 1 { try png(1024).write(to: URL(fileURLWithPath: CommandLine.arguments[1])) }
exit(iconutil.terminationStatus)
