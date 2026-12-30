import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum IconError: Error {
    case missingOutputDirectory, colorSpace, bitmap, gradient, png(URL)
}

guard let outputPath = CommandLine.arguments.dropFirst().first else {
    throw IconError.missingOutputDirectory
}
guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { throw IconError.colorSpace }

let output = URL(fileURLWithPath: outputPath, isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func render(size: Int, fullBleed: Bool = false) throws -> CGImage {
    let alpha: CGImageAlphaInfo = fullBleed ? .noneSkipLast : .premultipliedLast
    guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                              bytesPerRow: 0, space: colorSpace,
                              bitmapInfo: alpha.rawValue) else {
        throw IconError.bitmap
    }
    let scale = CGFloat(size) / 1024
    ctx.scaleBy(x: scale, y: scale)

    func fill(_ path: CGPath, _ ink: CGColor) {
        ctx.setFillColor(ink)
        ctx.addPath(path)
        ctx.fillPath()
    }

    func gradient(_ path: CGPath, _ from: UInt32, _ to: UInt32, _ start: CGPoint, _ end: CGPoint) throws {
        guard let paint = CGGradient(colorsSpace: colorSpace, colors: [color(from), color(to)] as CFArray,
                                     locations: [0, 1]) else { throw IconError.gradient }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.drawLinearGradient(paint, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }

    func polygon(_ vertices: [(CGFloat, CGFloat)], _ ink: CGColor) {
        let path = CGMutablePath()
        path.addLines(between: vertices.map { CGPoint(x: $0.0, y: $0.1) })
        path.closeSubpath()
        fill(path, ink)
    }

    func shadowed(_ path: CGPath, _ ink: CGColor, blur: CGFloat, offset: CGFloat) {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: offset), blur: blur * scale, color: color(0x08152f, alpha: 0.36))
        fill(path, ink)
        ctx.restoreGState()
    }

    let tile = fullBleed ? CGPath(rect: CGRect(x: 0, y: 0, width: 1024, height: 1024), transform: nil)
                         : rounded(CGRect(x: 96, y: 96, width: 832, height: 832), 184)
    if !fullBleed { shadowed(tile, color(0x132a51), blur: 32, offset: -15 * scale) }
    try gradient(tile, 0x2b6276, 0x182549, CGPoint(x: 265, y: 900), CGPoint(x: 730, y: 125))
    if !fullBleed {
        let rim = rounded(CGRect(x: 98, y: 98, width: 828, height: 828), 182)
        ctx.setStrokeColor(color(0xffffff, alpha: 0.17))
        ctx.setLineWidth(4)
        ctx.addPath(rim)
        ctx.strokePath()
    }

    ctx.saveGState()
    ctx.translateBy(x: 492, y: 567)
    ctx.rotate(by: .pi / 13)
    let rear = rounded(CGRect(x: -254, y: -197, width: 508, height: 394), 47)
    shadowed(rear, color(0x7fc7c9), blur: 28, offset: -12 * scale)
    try gradient(rear, 0xd4f9e8, 0x78b9cc, CGPoint(x: -170, y: 190), CGPoint(x: 214, y: -120))
    fill(rounded(CGRect(x: -231, y: -174, width: 462, height: 348), 30), color(0x478b9f))
    ctx.restoreGState()

    let front = rounded(CGRect(x: 236, y: 302, width: 531, height: 403), 49)
    shadowed(front, color(0xf4fcf8), blur: 28, offset: -13 * scale)
    let landscape = rounded(CGRect(x: 260, y: 326, width: 483, height: 355), 31)
    try gradient(landscape, 0xa5e4dc, 0x58aaca, CGPoint(x: 421, y: 666), CGPoint(x: 591, y: 332))

    ctx.saveGState()
    ctx.addPath(landscape)
    ctx.clip()
    fill(CGPath(ellipseIn: CGRect(x: 577, y: 547, width: 82, height: 82), transform: nil), color(0xffe6a4))
    polygon([(255, 432), (399, 603), (543, 423), (628, 512), (749, 395), (749, 317), (255, 317)], color(0x286277))
    polygon([(348, 542), (399, 603), (452, 537), (410, 555), (390, 539), (379, 552)], color(0xe0f5eb))
    polygon([(255, 375), (366, 472), (476, 388), (559, 462), (749, 347), (749, 319), (255, 319)], color(0x183b59))
    ctx.restoreGState()

    let badge = CGPath(ellipseIn: CGRect(x: 595, y: 199, width: 252, height: 252), transform: nil)
    shadowed(badge, color(0x132847), blur: 24, offset: -8 * scale)
    let badgeFace = CGPath(ellipseIn: CGRect(x: 607, y: 211, width: 228, height: 228), transform: nil)
    try gradient(badgeFace, 0x89efb5, 0x39c4a5, CGPoint(x: 672, y: 424), CGPoint(x: 772, y: 224))
    ctx.setStrokeColor(color(0x12374a))
    ctx.setLineWidth(33)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.addLines(between: [CGPoint(x: 666, y: 328), CGPoint(x: 704, y: 291), CGPoint(x: 780, y: 367)])
    ctx.strokePath()

    guard let image = ctx.makeImage() else { throw IconError.bitmap }
    return image
}

func savePNG(_ image: CGImage, as filename: String) throws {
    let url = output.appendingPathComponent(filename)
    guard let png = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw IconError.png(url)
    }
    CGImageDestinationAddImage(png, image, nil)
    guard CGImageDestinationFinalize(png) else { throw IconError.png(url) }
}

if CommandLine.arguments.dropFirst(2).first == "--ios" {
    try savePNG(render(size: 1024, fullBleed: true), as: "AppIcon.png")
} else {
    for points in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let suffix = scale == 2 ? "@2x" : ""
            try savePNG(render(size: points * scale), as: "icon_\(points)x\(points)\(suffix).png")
        }
    }
}
