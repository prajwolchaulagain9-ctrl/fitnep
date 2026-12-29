// Run from the repository root with: swift scripts/prepare_launcher_icons.swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum IconError: Error {
    case invalidArtwork, renderFailed, invalidAssetSize(String), writeFailed(String)
}

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
// Match AppColors in lib/view/theme/app_theme.dart and the Android adaptive backgrounds.
let graphite = CGColor(colorSpace: colorSpace, components: [37.0 / 255, 48.0 / 255, 44.0 / 255, 1])!
let sage = (red: 131, green: 201, blue: 165)

let linen = CGColor(colorSpace: colorSpace, components: [233.0 / 255, 237.0 / 255, 220.0 / 255, 1])!
let olive = (red: 82, green: 97, blue: 59)

func launcherMark(ink: (red: Int, green: Int, blue: Int)) throws -> CGImage {
    let source = URL(fileURLWithPath: "lib/view/assets/images/fitnep_logo.png")
    // The source badge has a 641 × 615 canvas. Crop to the yoga pose and arc.
    let symbolBounds = CGRect(x: 170, y: 49, width: 301, height: 341)
    guard let file = CGImageSourceCreateWithURL(source as CFURL, nil),
          let badge = CGImageSourceCreateImageAtIndex(file, 0, nil),
          let symbol = badge.cropping(to: symbolBounds) else {
        throw IconError.invalidArtwork
    }

    let width = symbol.width
    let height = symbol.height
    guard let canvas = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: width * 4, space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    ), let data = canvas.data else { throw IconError.renderFailed }

    canvas.draw(symbol, in: CGRect(x: 0, y: 0, width: width, height: height))
    let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
    for offset in stride(from: 0, to: width * height * 4, by: 4) {
        // Warm artwork has more red than blue. Make the source navy transparent.
        let warm = Int(pixels[offset]) - Int(pixels[offset + 2])
        let alpha = min(255, max(0, (warm - 12) * 2))
        pixels[offset] = UInt8(ink.red * alpha / 255)
        pixels[offset + 1] = UInt8(ink.green * alpha / 255)
        pixels[offset + 2] = UInt8(ink.blue * alpha / 255)
        pixels[offset + 3] = UInt8(alpha)
    }
    guard let mark = canvas.makeImage() else { throw IconError.renderFailed }
    return mark
}

func writeIcon(_ mark: CGImage, to path: String, size: Int, fill: CGFloat,
               background: CGColor = graphite, opaque: Bool = true, cornerRadius: CGFloat = 0) throws {
    let alpha = opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast
    guard let canvas = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8,
        bytesPerRow: size * 4, space: colorSpace,
        bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    ) else { throw IconError.renderFailed }

    let bounds = CGRect(x: 0, y: 0, width: size, height: size)
    canvas.setFillColor(background)
    if opaque {
        canvas.fill(bounds)
    } else if cornerRadius > 0 {
        let radius = bounds.width * cornerRadius
        canvas.addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
        canvas.fillPath()
    }

    let height = bounds.height * fill
    let width = height * CGFloat(mark.width) / CGFloat(mark.height)
    canvas.interpolationQuality = .high
    canvas.draw(mark, in: CGRect(
        x: (bounds.width - width) / 2, y: (bounds.height - height) / 2,
        width: width, height: height
    ))

    let url = URL(fileURLWithPath: path)
    guard let image = canvas.makeImage(),
          let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw IconError.writeFailed(path)
    }
    CGImageDestinationAddImage(output, image, nil)
    guard CGImageDestinationFinalize(output) else { throw IconError.writeFailed(path) }
}

struct AppIconCatalog: Decodable {
    struct Entry: Decodable, Hashable {
        let filename: String
        let size: String
        let scale: String?
    }
    let images: [Entry]
}

let darkMark = try launcherMark(ink: sage)
let lightMark = try launcherMark(ink: olive)
let android = "android/app/src/main/res"
let ios = "ios/Runner/Assets.xcassets/AppIcon.appiconset"
for (density, size) in [("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)] {
    try writeIcon(darkMark, to: "\(android)/mipmap-\(density)/ic_launcher.png",
                  size: size, fill: 0.73, opaque: false, cornerRadius: 0.21)
    try writeIcon(lightMark, to: "\(android)/mipmap-\(density)/ic_launcher_linen.png",
                  size: size, fill: 0.73, background: linen, opaque: false, cornerRadius: 0.21)
}
// The adaptive mask applies to the central portion of a 108 dp layer.
let adaptiveFill: CGFloat = 0.54
try writeIcon(darkMark, to: "\(android)/drawable-nodpi/fitnep_launcher_foreground.png",
              size: 324, fill: adaptiveFill, opaque: false)
try writeIcon(lightMark, to: "\(android)/drawable-nodpi/fitnep_launcher_linen_foreground.png",
              size: 324, fill: adaptiveFill, opaque: false)
let monochromeMark = try launcherMark(ink: (red: 255, green: 255, blue: 255))
try writeIcon(monochromeMark, to: "\(android)/drawable-nodpi/fitnep_launcher_monochrome.png",
              size: 324, fill: adaptiveFill, opaque: false)

let catalog = try JSONDecoder().decode(AppIconCatalog.self, from: Data(contentsOf: URL(fileURLWithPath: "\(ios)/Contents.json")))
for icon in Set(catalog.images) {
    guard let points = Double(icon.size.prefix(while: { $0 != "x" })),
          let scale = Double((icon.scale ?? "1x").dropLast()) else { throw IconError.invalidAssetSize(icon.size) }
    let dark = icon.filename == "Icon-App-Dark.png"
    try writeIcon(dark ? darkMark : lightMark, to: "\(ios)/\(icon.filename)",
                  size: Int((points * scale).rounded()), fill: 0.73, background: dark ? graphite : linen)
}
let appleAssets = "ios/Runner/Assets.xcassets"
try writeIcon(darkMark, to: "\(appleAssets)/AppIcon-Dark.appiconset/Icon.png", size: 1024, fill: 0.73)
try writeIcon(lightMark, to: "\(appleAssets)/AppIcon-Light.appiconset/Icon.png",
              size: 1024, fill: 0.73, background: linen)

// The installed web icon is supplied by the manifest.
try writeIcon(darkMark, to: "web/favicon.png", size: 32, fill: 0.80)
for size in [192, 512] {
    try writeIcon(darkMark, to: "web/icons/Icon-\(size).png", size: size, fill: 0.73)
    try writeIcon(darkMark, to: "web/icons/Icon-maskable-\(size).png", size: size, fill: 0.65)
}
