import Foundation
import AppKit
import AVFoundation
import CoreMedia
import ImageIO

enum MediaKind: String {
    case still
    case gif
    case video
}

enum MediaError: LocalizedError {
    case unsupported
    case decode(String)

    var errorDescription: String? {
        switch self {
        case .unsupported:
            return "不支持的格式。请使用 PNG / JPG / GIF / MP4 / MOV 文件。"
        case .decode(let detail):
            return "媒体解码失败：\(detail)"
        }
    }
}

/// Myth.Cool 风格动态注入：静态图片、GIF 动图、视频帧解码，
/// 输出 240×240 原始帧交给 StreamEngine 推流。所有解码都在调用方后台队列执行。
final class MediaInjector {

    private(set) var kind: MediaKind = .still
    private(set) var displayName = ""
    private(set) var isLoaded = false

    private var stillImage: CGImage?
    private var gifFrames: [CGImage] = []
    private var gifDelays: [TimeInterval] = []
    private var gifLoopDuration: TimeInterval = 0
    private var startDate = Date()

    private var sourceURL: URL?
    private var reader: AVAssetReader?
    private var trackOutput: AVAssetReaderTrackOutput?
    private var videoDuration: TimeInterval = 0
    private var lastVideoTime: TimeInterval = -1
    private var lastVideoImage: CGImage?

    // MARK: - Load

    func load(url: URL) throws {
        clear()
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "gif":
            try loadGIF(url: url)
        case "mp4", "mov", "m4v", "avi":
            try loadVideo(url: url)
        case "png", "jpg", "jpeg", "tif", "tiff", "heic", "bmp":
            try loadStill(url: url)
        default:
            throw MediaError.unsupported
        }
        sourceURL = url
        displayName = url.lastPathComponent
        startDate = Date()
        isLoaded = true
    }

    private func loadStill(url: URL) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw MediaError.decode("无法读取图片")
        }
        stillImage = image
        kind = .still
    }

    private func loadGIF(url: URL) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw MediaError.decode("无法读取 GIF")
        }
        let count = CGImageSourceGetCount(source)
        var total: TimeInterval = 0
        for index in 0..<count {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else { continue }
            gifFrames.append(image)
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gifProperties = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            var delay = (gifProperties?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                ?? (gifProperties?[kCGImagePropertyGIFDelayTime] as? Double) ?? 0.1
            if delay < 0.02 || delay > 2 { delay = 0.1 }
            gifDelays.append(delay)
            total += delay
        }
        guard !gifFrames.isEmpty, total > 0 else {
            throw MediaError.decode("GIF 中没有可用帧")
        }
        gifLoopDuration = total
        kind = .gif
    }

    private func loadVideo(url: URL) throws {
        let asset = AVAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else {
            throw MediaError.decode("文件中没有视频轨道")
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        let newReader = try AVAssetReader(asset: asset)
        guard newReader.canAdd(output) else {
            throw MediaError.decode("无法建立视频读取器")
        }
        newReader.add(output)
        guard newReader.startReading() else {
            throw MediaError.decode("视频解码启动失败")
        }
        reader?.cancelReading()
        reader = newReader
        trackOutput = output
        videoDuration = CMTimeGetSeconds(asset.duration)
        lastVideoTime = -1
        lastVideoImage = nil
        kind = .video
    }

    // MARK: - Frames

    /// 根据墙钟时间取当前帧；GIF 和视频都会循环播放。
    func frame(at date: Date) -> CGImage? {
        guard isLoaded else { return nil }
        switch kind {
        case .still:
            return stillImage

        case .gif:
            guard gifLoopDuration > 0 else { return gifFrames.first }
            let elapsed = date.timeIntervalSince(startDate)
                .truncatingRemainder(dividingBy: gifLoopDuration)
            var accumulated: TimeInterval = 0
            for (index, delay) in gifDelays.enumerated() {
                accumulated += delay
                if elapsed < accumulated { return gifFrames[index] }
            }
            return gifFrames.last

        case .video:
            guard let output = trackOutput else { return nil }
            var target = date.timeIntervalSince(startDate)
            if videoDuration > 0 {
                target = target.truncatingRemainder(dividingBy: videoDuration)
            }
            // 检测到循环回绕：重建读取器（AVAssetReader 不支持回退）
            if target + 0.5 < lastVideoTime, let url = sourceURL {
                try? loadVideo(url: url)
                guard let restarted = trackOutput else { return lastVideoImage }
                return nextFrame(from: restarted, target: target)
            }
            return nextFrame(from: output, target: target)
        }
    }

    private func nextFrame(from output: AVAssetReaderTrackOutput, target: TimeInterval) -> CGImage? {
        var guardCount = 0
        while let sample = output.copyNextSampleBuffer(), guardCount < 900 {
            guardCount += 1
            let timestamp = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
            if timestamp >= target - 0.02 {
                lastVideoTime = timestamp
                if let image = image(from: sample) { lastVideoImage = image }
                return lastVideoImage
            }
        }
        return lastVideoImage
    }

    private func image(from sample: CMSampleBuffer) -> CGImage? {
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }

        // kCVPixelFormatType_32BGRA 在内存中的排列
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue
            | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(
            data: base, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info
        ) else { return nil }
        return context.makeImage()
    }

    // MARK: - Clear

    func clear() {
        reader?.cancelReading()
        reader = nil
        trackOutput = nil
        stillImage = nil
        gifFrames.removeAll()
        gifDelays.removeAll()
        gifLoopDuration = 0
        lastVideoImage = nil
        lastVideoTime = -1
        videoDuration = 0
        sourceURL = nil
        displayName = ""
        kind = .still
        isLoaded = false
    }

    deinit { clear() }
}
