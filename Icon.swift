// Rysuje ikonę MetaDrag (biały pikselowy kursor na czarnym tle) i zapisuje ją jako zestaw .iconset.
// Użycie: xcrun swift Icon.swift sciezka/AppIcon.iconset
import AppKit

let background = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
let foreground = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

// Siatka ma 16×16 pól, kursor zaczyna się w polu (5, 3), licząc od lewego górnego rogu.
let cursor = [
    "X......",
    "XX.....",
    "XXX....",
    "XXXX...",
    "XXXXX..",
    "XXXXXX.",
    "XXXXXXX",
    "XXXXX..",
    "XX.XX..",
    "X...XX.",
]

let out = URL(fileURLWithPath: CommandLine.arguments[1])

func save(_ size: Int, _ name: String) throws {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let unit = CGFloat(size) / 16

    // Tło
    let body = CGRect(x: 1.5 * unit, y: 1.5 * unit, width: 13 * unit, height: 13 * unit)
    ctx.addPath(CGPath(roundedRect: body, cornerWidth: 2.925 * unit, cornerHeight: 2.925 * unit, transform: nil))
    ctx.setFillColor(background)
    ctx.fillPath()

    // Kursor
    ctx.setFillColor(foreground)
    for (y, row) in cursor.enumerated() {
        for (x, char) in row.enumerated() where char == "X" {
            ctx.fill(CGRect(x: CGFloat(5 + x) * unit, y: CGFloat(12 - y) * unit, width: unit, height: unit))
        }
    }

    let png = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
    try png.write(to: out.appendingPathComponent(name))
}

try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try save(size, "icon_\(size)x\(size).png")
    try save(size * 2, "icon_\(size)x\(size)@2x.png")
}