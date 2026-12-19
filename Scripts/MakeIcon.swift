import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
}

func round(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: radius,
           cornerHeight: radius, transform: nil)
}

func render(_ pixels: Int) throws -> Data {
    guard let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw CocoaError(.fileWriteUnknown)
    }
    let scale = CGFloat(pixels) / 1024
    ctx.scaleBy(x: scale, y: scale)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -13), blur: 27, color: color(0.15, 0.13, 0.10, 0.24))
    ctx.setFillColor(color(0.86, 0.83, 0.76))
    ctx.addPath(round(89, 89, 846, 846, 187))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(round(89, 89, 846, 846, 187))
    ctx.clip()
    let gradient = CGGradient(colorsSpace: space, colors: [
        color(0.985, 0.963, 0.917), color(0.835, 0.818, 0.761)
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 180, y: 922), end: CGPoint(x: 831, y: 96),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()

    let graphite = color(0.185, 0.213, 0.185)
    ctx.setStrokeColor(graphite)
    ctx.setLineWidth(27)
    ctx.setLineCap(.round)
    for position: CGFloat in [388, 512, 636] {
        ctx.move(to: CGPoint(x: position, y: 271))
        ctx.addLine(to: CGPoint(x: position, y: 229))
        ctx.move(to: CGPoint(x: position, y: 753))
        ctx.addLine(to: CGPoint(x: position, y: 795))
        ctx.move(to: CGPoint(x: 272, y: position))
        ctx.addLine(to: CGPoint(x: 228, y: position))
        ctx.move(to: CGPoint(x: 752, y: position))
        ctx.addLine(to: CGPoint(x: 796, y: position))
    }
    ctx.strokePath()
    ctx.setFillColor(graphite)
    ctx.addPath(round(288, 288, 448, 448, 68))
    ctx.fillPath()

    let levels: [(CGFloat, CGFloat)] = [(391, 111), (490, 182), (589, 255)]
    for (x, height) in levels {
        ctx.setFillColor(color(0.44, 0.51, 0.42))
        ctx.addPath(round(x, 381, 44, height, 14))
        ctx.fillPath()
        ctx.setFillColor(color(0.80, 0.84, 0.71))
        ctx.addPath(round(x, 381 + height - 40, 44, 40, 14))
        ctx.fillPath()
    }

    let png = NSMutableData()
    guard let image = ctx.makeImage(),
          let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    return png as Data
}

func chunk(_ type: String, _ payload: Data) -> Data {
    var record = Data(type.utf8)
    var size = UInt32(payload.count + 8).bigEndian
    withUnsafeBytes(of: &size) { record.append(contentsOf: $0) }
    record.append(payload)
    return record
}

let representations = [("icp4", 16), ("icp5", 32), ("icp6", 64), ("ic07", 128), ("ic08", 256),
                       ("ic09", 512), ("ic10", 1024), ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512)]
var data = Data()
var rendered: [Int: Data] = [:]
for (type, pixels) in representations {
    let png = try rendered[pixels] ?? render(pixels)
    rendered[pixels] = png
    data.append(chunk(type, png))
}
try chunk("icns", data).write(to: output, options: .atomic)
