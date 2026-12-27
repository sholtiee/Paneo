import AppKit
import CoreImage

/// The same raster is displayed by all the windows in a group. Rendering never
/// reads NSWindow or NSScreen state and runs off the main thread.
struct WallpaperRaster {
    let settings: WallpaperSettings
    let size: CGSize
    let scale: CGFloat
    static let context = CIContext(options: [.cacheIntermediates: false])

    var pixelScale: CGFloat {
        let target = settings.resolution == 0 ? scale : CGFloat(settings.resolution) / size.height
        // Bound both working-set size and extreme aspect ratios on arrays of monitors.
        return min(target, 8192 / max(size.width, size.height), sqrt(12_000_000 / (size.width * size.height)))
    }

    func scene(_ frame: Data) throws -> CGImage {
        guard frame.count <= 524288, let json = try JSONSerialization.jsonObject(with: frame) as? [String: Any],
              let commands = json["commands"] as? [[Any]], commands.count <= 4096,
              let background = json["background"] as? String,
              let ctx = CGContext(data: nil, width: max(1, Int((size.width * pixelScale).rounded())),
                                  height: max(1, Int((size.height * pixelScale).rounded())), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw WallpaperError.invalidFrame }
        ctx.translateBy(x: 0, y: CGFloat(ctx.height))
        ctx.scaleBy(x: CGFloat(ctx.width) / size.width, y: -CGFloat(ctx.height) / size.height)
        ctx.setFillColor(try color(background))
        ctx.fill(CGRect(origin: .zero, size: size))
        ctx.setLineCap(.round)
        for command in commands {
            guard let shape = command.first as? String else { throw WallpaperError.invalidFrame }
            let count: Int
            switch shape {
            case "circle": count = 3
            case "line": count = 5
            case "rect": count = 4
            default: throw WallpaperError.invalidFrame
            }
            guard command.count == count + 3, let hex = command[count + 1] as? String,
                  let opacity = command[count + 2] as? Double, (0...1).contains(opacity)
            else { throw WallpaperError.invalidFrame }
            func number(_ index: Int) throws -> CGFloat {
                guard let value = command[index] as? Double, abs(value) <= 1e6 else { throw WallpaperError.invalidFrame }
                return value
            }
            let point = try CGPoint(x: number(1), y: number(2))
            let ink = try color(hex)
            ctx.setAlpha(opacity)
            if shape == "line" {
                ctx.setStrokeColor(ink)
                guard try number(5) >= 0 else { throw WallpaperError.invalidFrame }
                ctx.setLineWidth(try number(5))
                ctx.move(to: point)
                ctx.addLine(to: try CGPoint(x: number(3), y: number(4)))
                ctx.strokePath()
            } else {
                ctx.setFillColor(ink)
                if shape == "circle" {
                    let r = try number(3)
                    guard r >= 0 else { throw WallpaperError.invalidFrame }
                    ctx.fillEllipse(in: CGRect(x: point.x - r, y: point.y - r, width: 2 * r, height: 2 * r))
                } else {
                    let w = try number(3), h = try number(4)
                    guard w >= 0, h >= 0 else { throw WallpaperError.invalidFrame }
                    ctx.fill(CGRect(origin: point, size: CGSize(width: w, height: h)))
                }
            }
        }
        guard let image = ctx.makeImage() else { throw WallpaperError.invalidFrame }
        return try render(image)
    }

    private func color(_ hex: String) throws -> CGColor {
        guard hex.count == 7, hex.first == "#", let rgb = UInt32(hex.dropFirst(), radix: 16) else {
            throw WallpaperError.invalidFrame
        }
        return CGColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                       blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    private var needsFilters: Bool {
        settings.brightness != 0 || settings.saturation != 1 || settings.contrast != 1 || settings.blur > 0
    }

    func render(_ image: CGImage) throws -> CGImage {
        if !needsFilters { return image }
        return try render(CIImage(cgImage: image))
    }

    func render(_ input: CIImage) throws -> CGImage {
        var image = input
        let ratio = min(1, size.height * pixelScale / image.extent.height)
        if ratio < 1 { image = image.transformed(by: CGAffineTransform(scaleX: ratio, y: ratio)) }
        let bounds = image.extent
        if needsFilters {
            image = image.applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: settings.brightness,
                                             kCIInputSaturationKey: settings.saturation, kCIInputContrastKey: settings.contrast])
            if settings.blur > 0 {
                image = image.clampedToExtent().applyingGaussianBlur(sigma: settings.blur * pixelScale)
            }
        }
        guard let result = Self.context.createCGImage(image, from: bounds) else { throw WallpaperError.invalidFrame }
        return result
    }
}
