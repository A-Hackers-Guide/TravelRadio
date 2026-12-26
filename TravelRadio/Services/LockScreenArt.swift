import AVFoundation
import MediaPlayer
import UIKit

/// Full-screen lock screen art: a large still picture for every song or station, and looping
/// animated artwork (iOS 26) made from the song's music video, or a slow zoom over the cover
/// when there is no video.
enum LockScreenArt {
    /// Still artwork big enough for the full-screen lock screen (small logos are centred on a
    /// blurred, enlarged copy of themselves).
    static func fullSize(_ img: UIImage, side: CGFloat = 1200) -> UIImage {
        let px = img.size.width * img.scale
        if px >= side * 0.8 && abs(img.size.width - img.size.height) < 2 { return img }
        let size = CGSize(width: side, height: side)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        return UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            UIColor.black.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
            // Background: the image filling the square, blurred and darkened.
            if let blurred = blur(img, radius: 40) {
                blurred.draw(in: aspectFill(img.size, in: size))
                UIColor.black.withAlphaComponent(0.35).setFill(); ctx.fill(CGRect(origin: .zero, size: size), blendMode: .normal)
            }
            // Foreground: the image itself, as large as fits with a margin.
            let inner = CGSize(width: side * 0.7, height: side * 0.7)
            let r = aspectFit(img.size, in: inner)
            img.draw(in: r.offsetBy(dx: (side - inner.width) / 2, dy: (side - inner.height) / 2))
        }
    }

    // MARK: Animated artwork

    private static let cache: URL = {
        let u = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("LockArt", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()

    struct Animated {
        var id: String
        var square: URL
        var tall: URL
        var preview: UIImage
    }

    /// Whether this iOS shows animated artwork at all.
    static var supported: Bool {
        if #available(iOS 26.0, *) { return !MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys.isEmpty }
        return false
    }

    /// Build (or reuse) square and tall looping clips for a song. Uses the music video preview
    /// when there is one, else animates the still cover.
    static func make(id rawID: String, videoURL: URL?, cover: UIImage) async -> Animated? {
        guard supported else { return nil }
        let id = String(rawID.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.prefix(80)) + "-\(stableHash(rawID) % 1_000_000)"
        let square = cache.appendingPathComponent("\(id)-1x1.mp4")
        let tall = cache.appendingPathComponent("\(id)-3x4.mp4")
        let fm = FileManager.default
        if !(ready(square) && ready(tall)) {
            var made = false
            if let v = videoURL, let local = await download(v) {
                defer { try? fm.removeItem(at: local) }
                let a = await crop(local, to: CGSize(width: 1080, height: 1080), out: square)
                let b = await crop(local, to: CGSize(width: 1080, height: 1440), out: tall)
                made = a && b
            }
            if !made {
                let a = await zoom(cover, size: CGSize(width: 1080, height: 1080), out: square)
                let b = await zoom(cover, size: CGSize(width: 1080, height: 1440), out: tall)
                guard a && b else { return nil }
            }
            trim()
        }
        return Animated(id: id, square: square, tall: tall, preview: cover)
    }

    /// The now-playing keys for an animated artwork, only those this iOS supports.
    static func keys(for a: Animated) -> [String: Any] {
        guard #available(iOS 26.0, *) else { return [:] }
        let supported = Set(MPNowPlayingInfoCenter.supportedAnimatedArtworkKeys)
        var out: [String: Any] = [:]
        for (key, url, ratio) in [(MPNowPlayingInfoProperty1x1AnimatedArtwork, a.square, CGSize(width: 1, height: 1)),
                                  (MPNowPlayingInfoProperty3x4AnimatedArtwork, a.tall, CGSize(width: 3, height: 4))] where supported.contains(key) {
            let preview = a.preview
            out[key] = MPMediaItemAnimatedArtwork(artworkID: "\(a.id)-\(ratio.width)x\(ratio.height)", previewImageRequestHandler: { size, done in
                done(Self.cover(preview, size: size.width > 0 ? size : CGSize(width: 1080 * ratio.width / ratio.height, height: 1080)))
            }, videoAssetFileURLRequestHandler: { _, done in
                done(url)
            })
        }
        return out
    }

    // MARK: Helpers

    private static func download(_ url: URL) async -> URL? {
        guard let (tmp, resp) = try? await URLSession.shared.download(from: url),
              (resp as? HTTPURLResponse)?.statusCode ?? 200 < 400 else { return nil }
        let dest = cache.appendingPathComponent(UUID().uuidString + ".m4v")
        try? FileManager.default.moveItem(at: tmp, to: dest)
        return dest
    }

    /// Centre-crop a video to `size`, drop its sound, keep at most 10 s.
    private static func crop(_ src: URL, to size: CGSize, out: URL) async -> Bool {
        let asset = AVURLAsset(url: src)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let natural = try? await track.load(.naturalSize),
              let transform = try? await track.load(.preferredTransform),
              let duration = try? await asset.load(.duration) else { return false }
        let shown = natural.applying(transform)
        let w = abs(shown.width), h = abs(shown.height)
        guard w > 0, h > 0 else { return false }
        let scale = max(size.width / w, size.height / h)
        let tx = (size.width - w * scale) / 2, ty = (size.height - h * scale) / 2

        let comp = AVMutableComposition()
        let length = CMTimeMinimum(duration, CMTime(seconds: 10, preferredTimescale: 600))
        // Skip the first couple of seconds (often a black fade-in) when the clip is long enough.
        let start = duration.seconds > 20 ? CMTime(seconds: 3, preferredTimescale: 600) : .zero
        guard let ct = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              (try? ct.insertTimeRange(CMTimeRange(start: start, duration: length), of: track, at: .zero)) != nil else { return false }

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: length)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: ct)
        // Normalise orientation, then scale and centre.
        var t = transform
        let r = CGRect(origin: .zero, size: natural).applying(transform)
        t = t.concatenating(CGAffineTransform(translationX: -r.minX, y: -r.minY))
        t = t.concatenating(CGAffineTransform(scaleX: scale, y: scale)).concatenating(CGAffineTransform(translationX: tx, y: ty))
        layer.setTransform(t, at: .zero)
        instruction.layerInstructions = [layer]
        let video = AVMutableVideoComposition()
        video.renderSize = size
        video.frameDuration = CMTime(value: 1, timescale: 30)
        video.instructions = [instruction]

        let part = out.appendingPathExtension("part")
        try? FileManager.default.removeItem(at: part)
        guard let export = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHEVC1920x1080) else { return false }
        export.videoComposition = video
        do {
            try await export.export(to: part, as: .mp4)
            return finish(part, out)
        } catch {
            try? FileManager.default.removeItem(at: part)
            return false
        }
    }

    /// A slow zoom in and back out over the cover, 8 s, loops cleanly.
    private static func zoom(_ img: UIImage, size: CGSize, out: URL) async -> Bool {
        let part = out.appendingPathExtension("part")
        try? FileManager.default.removeItem(at: part)
        guard let writer = try? AVAssetWriter(outputURL: part, fileType: .mp4) else { return false }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 2_500_000],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height,
        ])
        writer.add(input)
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)
        let fps = 24, frames = fps * 8
        let base = cover(img, size: CGSize(width: size.width * 1.15, height: size.height * 1.15))
        guard let cg = base.cgImage else { return false }
        for i in 0..<frames {
            while !input.isReadyForMoreMediaData { try? await Task.sleep(nanoseconds: 2_000_000) }
            // 1.0 → 1.15 → 1.0 with an ease, plus a gentle drift.
            let phase = Double(i) / Double(frames)
            let z = 1.0 + 0.15 * (1 - cos(phase * 2 * .pi)) / 2
            let drift = sin(phase * 2 * .pi) * 0.03
            guard let pool = adaptor.pixelBufferPool else { break }
            var buf: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buf)
            guard let pb = buf else { break }
            CVPixelBufferLockBaseAddress(pb, [])
            if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: Int(size.width), height: Int(size.height),
                                   bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
                                   space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                let w = size.width * z / 1.0, h = size.height * z / 1.0
                let rect = CGRect(x: (size.width - w) / 2 + drift * size.width, y: (size.height - h) / 2, width: w, height: h)
                ctx.interpolationQuality = .high
                ctx.draw(cg, in: rect)
            }
            CVPixelBufferUnlockBaseAddress(pb, [])
            adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { try? FileManager.default.removeItem(at: part); return false }
        return finish(part, out)
    }

    /// A finished clip: present and not empty.
    private static func ready(_ u: URL) -> Bool {
        ((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) > 10_000
    }

    /// Clips are written to a .part file and renamed when complete, so a clip cut short
    /// (app closed mid-export) is never reused.
    private static func finish(_ part: URL, _ out: URL) -> Bool {
        try? FileManager.default.removeItem(at: out)
        guard (try? FileManager.default.moveItem(at: part, to: out)) != nil else { return false }
        return ready(out)
    }

    /// String.hashValue changes every launch; the cache needs the same name each time.
    private static func stableHash(_ s: String) -> UInt64 {
        s.utf8.reduce(5381 as UInt64) { ($0 &* 33) ^ UInt64($1) }
    }

    /// The image scaled to fill `size` exactly (centre crop).
    static func cover(_ img: UIImage, size: CGSize) -> UIImage {
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            img.draw(in: aspectFill(img.size, in: size))
        }
    }

    private static func aspectFill(_ s: CGSize, in box: CGSize) -> CGRect {
        let k = max(box.width / max(s.width, 1), box.height / max(s.height, 1))
        let w = s.width * k, h = s.height * k
        return CGRect(x: (box.width - w) / 2, y: (box.height - h) / 2, width: w, height: h)
    }

    private static func aspectFit(_ s: CGSize, in box: CGSize) -> CGRect {
        let k = min(box.width / max(s.width, 1), box.height / max(s.height, 1))
        let w = s.width * k, h = s.height * k
        return CGRect(x: (box.width - w) / 2, y: (box.height - h) / 2, width: w, height: h)
    }

    private static func blur(_ img: UIImage, radius: Double) -> UIImage? {
        guard let ci = CIImage(image: img) else { return nil }
        let f = CIFilter(name: "CIGaussianBlur")
        f?.setValue(ci.clampedToExtent(), forKey: kCIInputImageKey)
        f?.setValue(radius * Double(max(img.size.width, 1)) / 600, forKey: kCIInputRadiusKey)
        guard let outImg = f?.outputImage?.cropped(to: ci.extent),
              let cg = CIContext().createCGImage(outImg, from: ci.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// Keep the clip cache under ~150 MB, oldest first.
    private static func trim() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: cache, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) else { return }
        let info = files.map { u -> (URL, Date, Int) in
            let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return (u, v?.contentModificationDate ?? .distantPast, v?.fileSize ?? 0)
        }.sorted { $0.1 > $1.1 }
        // Leftover downloads and half-written clips from an earlier run.
        for (u, date, _) in info where ["m4v", "part"].contains(u.pathExtension) && date < Date().addingTimeInterval(-600) {
            try? fm.removeItem(at: u)
        }
        var total = 0
        for (u, _, size) in info {
            total += size
            if total > 150_000_000 { try? fm.removeItem(at: u) }
        }
    }
}
