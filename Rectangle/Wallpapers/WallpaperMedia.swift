import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

struct WallpaperClip {
    let start: Double
    let end: Double

    init(settings: WallpaperSettings, duration: Double) throws {
        start = settings.start
        end = settings.end == 0 ? duration : min(settings.end, duration)
        guard duration.isFinite, start >= 0, start < end else { throw WallpaperError.invalidTrim }
    }

    func position(_ elapsed: Double, looping: Bool) -> Double {
        start + (looping ? elapsed.truncatingRemainder(dividingBy: end - start) : min(elapsed, end - start))
    }
}

/// Keep only frame timing and decode the frame that is actually going to be shown.
struct WallpaperGIF {
    let source: CGImageSource
    let timestamps: [Double]
    let clip: WallpaperClip

    init(url: URL, settings: WallpaperSettings) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetType(source) as String? == UTType.gif.identifier,
              (1...20000).contains(CGImageSourceGetCount(source)) else { throw WallpaperError.invalidMedia }
        self.source = source
        var duration = 0.0
        var times = [Double]()
        for index in 0..<CGImageSourceGetCount(source) {
            guard let info = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                  let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int,
                  (1...16384).contains(width), (1...16384).contains(height), width * height <= 32_000_000
            else { throw WallpaperError.invalidMedia }
            let gif = info[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? gif?[kCGImagePropertyGIFDelayTime] as? Double ?? 0.1
            duration += delay < 0.011 ? 0.1 : delay
            times.append(duration)
        }
        timestamps = times
        clip = try WallpaperClip(settings: settings, duration: duration)
    }

    func index(at position: Double) -> Int {
        var low = 0, high = timestamps.count
        while low < high {
            let mid = (low + high) / 2
            if position < timestamps[mid] { high = mid } else { low = mid + 1 }
        }
        return min(low, timestamps.count - 1)
    }

    func frame(at index: Int, raster: WallpaperRaster) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceShouldCache: false, kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: max(raster.size.width, raster.size.height) * raster.pixelScale
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else {
            throw WallpaperError.invalidMedia
        }
        return try raster.render(image)
    }
}

/// A single AVPlayer clock and decoded pixel stream back a whole display group.
@MainActor
final class WallpaperMovie {
    private let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
    ])
    private let player: AVPlayer
    private let item: AVPlayerItem
    private let settings: WallpaperSettings
    private let transform: CGAffineTransform
    private let start: CMTime
    private var seeking = false
    private var playing = false
    private(set) var finished = false
    private var observer: NSObjectProtocol?
    let fps: Int

    init(url: URL, settings: WallpaperSettings) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw WallpaperError.invalidMedia }
        transform = try await track.load(.preferredTransform)
        let nominal = try await track.load(.nominalFrameRate)
        fps = nominal.isFinite && nominal > 0 ? Int(min(60, nominal.rounded(.up))) : 30
        let clip = try await WallpaperClip(settings: settings, duration: asset.load(.duration).seconds)
        try Task.checkCancellation()
        self.settings = settings
        start = CMTime(seconds: clip.start, preferredTimescale: 600)
        item = AVPlayerItem(asset: asset)
        item.forwardPlaybackEndTime = CMTime(seconds: clip.end, preferredTimescale: 600)
        item.add(output)
        player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.actionAtItemEnd = .pause
        observer = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                                           object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.settings.loop { self.rewind() } else { self.finished = true }
            }
        }
        if clip.start > 0 { rewind() }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    private func rewind() {
        seeking = true
        player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.seeking = false
                if self.playing { self.player.rate = Float(self.settings.speed) }
            }
        }
    }

    func setPlaying(_ enabled: Bool, volume: Double) {
        player.isMuted = volume == 0
        player.volume = Float(volume)
        guard enabled != playing else { return }
        playing = enabled
        if !enabled { player.pause() }
        else if !seeking && !finished { player.rate = Float(settings.speed) }
    }

    func frame() throws -> CIImage? {
        if item.status == .failed || player.status == .failed { throw item.error ?? player.error ?? WallpaperError.invalidMedia }
        guard !seeking else { return nil }
        let time = item.currentTime()
        guard output.hasNewPixelBuffer(forItemTime: time),
              let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) else { return nil }
        return CIImage(cvPixelBuffer: buffer).transformed(by: transform)
    }
}
