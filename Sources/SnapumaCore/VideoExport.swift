import AVFoundation
import ImageIO
import UniformTypeIdentifiers

public enum VideoExportError: LocalizedError {
    case failed(String)
    public var errorDescription: String? { if case .failed(let s) = self { return s }; return nil }
}

public enum VideoExport {
    /// Writes the chosen part of a recording. MP4 and MOV keep the original quality.
    public static func export(_ source: URL, range: CMTimeRange?, format: VideoFormat, gifFPS: Double, gifScale: Double, pointScale: Double = 1, to target: URL) async throws {
        try? FileManager.default.removeItem(at: target)
        let asset = AVURLAsset(url: source)
        if format == .gif { return try await gif(asset, range: range, fps: gifFPS, scale: gifScale / max(1, pointScale), to: target) }
        guard let s = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { throw VideoExportError.failed("This recording cannot be exported.") }
        if let range { s.timeRange = range }
        try await s.export(to: target, as: format == .mp4 ? .mp4 : .mov)
    }

    static func gif(_ asset: AVURLAsset, range: CMTimeRange?, fps: Double, scale: Double, to target: URL) async throws {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw VideoExportError.failed("The recording has no picture.") }
        let duration = try await asset.load(.duration), size = try await track.load(.naturalSize)
        let r = range ?? CMTimeRange(start: .zero, duration: duration)
        let fps = min(50, max(1, fps)), count = max(1, Int((r.duration.seconds * fps).rounded()))
        let gen = AVAssetImageGenerator(asset: asset)
        gen.maximumSize = CGSize(width: size.width * scale, height: size.height * scale)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.5 / fps, preferredTimescale: 600); gen.requestedTimeToleranceAfter = .zero
        guard let dest = CGImageDestinationCreateWithURL(target as CFURL, UTType.gif.identifier as CFString, count, nil) else { throw VideoExportError.failed("The GIF file could not be created.") }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        // GIF players only know hundredths of a second.
        let delay = (100 / fps).rounded() / 100
        let props = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay, kCGImagePropertyGIFUnclampedDelayTime: delay]] as CFDictionary
        var last: CGImage?
        for i in 0..<count {
            try Task.checkCancellation()
            let t = r.start + CMTime(seconds: Double(i) / fps, preferredTimescale: 600)
            if let f = try? await gen.image(at: t).image { last = f }
            guard let last else { continue }
            CGImageDestinationAddImage(dest, last, props)
        }
        guard last != nil, CGImageDestinationFinalize(dest) else { throw VideoExportError.failed("The GIF file could not be written.") }
    }

    /// Browsers play only the first sound track, so computer sound and microphone become one. The picture is copied unchanged.
    public static func mixAudio(_ source: URL, to target: URL, type: AVFileType) async throws {
        try? FileManager.default.removeItem(at: target)
        let asset = AVURLAsset(url: source)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw VideoExportError.failed("The recording has no picture.") }
        let reader = try AVAssetReader(asset: asset), writer = try AVAssetWriter(outputURL: target, fileType: type)
        let vOut = AVAssetReaderTrackOutput(track: video, outputSettings: nil)
        let aOut = AVAssetReaderAudioMixOutput(audioTracks: audio, audioSettings: nil)
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: try await video.load(.formatDescriptions).first)
        let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        reader.add(vOut); reader.add(aOut); writer.add(vIn); writer.add(aIn)
        guard reader.startReading(), writer.startWriting() else { throw reader.error ?? writer.error ?? VideoExportError.failed("The sound could not be mixed.") }
        writer.startSession(atSourceTime: .zero)
        await withTaskGroup(of: Void.self) { g in
            for (input, output, name) in [(vIn, vOut as AVAssetReaderOutput, "v"), (aIn, aOut as AVAssetReaderOutput, "a")] {
                g.addTask {
                    await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                        var finished = false
                        input.requestMediaDataWhenReady(on: DispatchQueue(label: "mix.\(name)")) {
                            while input.isReadyForMoreMediaData && !finished {
                                if let b = output.copyNextSampleBuffer(), input.append(b) { continue }
                                finished = true; input.markAsFinished(); c.resume()
                            }
                        }
                    }
                }
            }
        }
        await writer.finishWriting()
        guard writer.status == .completed, reader.status != .failed else { throw writer.error ?? reader.error ?? VideoExportError.failed("The sound could not be mixed.") }
    }

    public static let audioSettings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 160_000]
}
