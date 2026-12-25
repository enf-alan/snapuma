import AVFoundation
import ScreenCaptureKit
import SnapumaCore

/// Records one area of a display into a movie file.
final class RecordEngine: NSObject, SCStreamOutput, SCStreamDelegate {
    private let queue = DispatchQueue(label: "io.github.enf-alan.snapuma.record", qos: .userInteractive)
    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var video: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var system: AVAssetWriterInput?
    private var mic: AVAssetWriterInput?
    private var clock = PauseClock()
    private var lastBuffer: CVPixelBuffer?
    private var lastTime = CMTime.negativeInfinity
    private let url: URL
    private(set) var scale = 1.0
    /// Called on the main queue when macOS ends the recording, for example because the display went away.
    var failed: (Error) -> Void = { _ in }

    override init() {
        try? FileManager.default.createDirectory(at: TempFiles.folder, withIntermediateDirectories: true)
        url = TempFiles.folder.appendingPathComponent("recording-\(UUID().uuidString).mp4")
    }

    private static var now: CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

    func start(area: Area, keep: Set<CGWindowID>, settings s: Settings) async throws {
        let filter = try await Capture.filter(displayID: area.displayID, keep: keep)
        scale = Double(filter.pointPixelScale)
        // H.264 ends at about 4096 × 2304; both sides must be even.
        let px = CGSize(width: area.rect.width * scale, height: area.rect.height * scale)
        let shrink = min(1, 4096 / max(px.width, px.height), 2304 / min(px.width, px.height))
        let w = max(2, Int(px.width * shrink) / 2 * 2), h = max(2, Int(px.height * shrink) / 2 * 2)
        scale *= shrink

        let c = SCStreamConfiguration()
        c.sourceRect = area.rect
        c.width = w; c.height = h
        c.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(s.videoFPS))
        c.queueDepth = 6
        c.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        c.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        c.colorSpaceName = CGColorSpace.sRGB
        c.showsCursor = s.recordCursor
        c.showMouseClicks = s.showClicks
        c.capturesAudio = s.recordSystemAudio
        c.excludesCurrentProcessAudio = true
        c.sampleRate = 48000; c.channelCount = 2
        if !s.microphoneID.isEmpty { c.captureMicrophone = true; c.microphoneCaptureDeviceID = s.microphoneID }

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let rate = min(80_000_000, max(800_000, Double(w * h * s.videoFPS) * s.videoQuality.bitsPerPixel))
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(rate), AVVideoExpectedSourceFrameRateKey: s.videoFPS, AVVideoMaxKeyFrameIntervalDurationKey: 1, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
        ])
        v.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: nil)
        writer.add(v); video = v
        func sound() -> AVAssetWriterInput {
            let i = AVAssetWriterInput(mediaType: .audio, outputSettings: VideoExport.audioSettings)
            i.expectsMediaDataInRealTime = true; writer.add(i)
            return i
        }
        if c.capturesAudio { system = sound() }
        if c.captureMicrophone { mic = sound() }
        guard writer.startWriting() else { throw writer.error ?? VideoExportError.failed("The recording file could not be created.") }
        writer.startSession(atSourceTime: .zero)
        self.writer = writer

        let stream = SCStream(filter: filter, configuration: c, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if c.capturesAudio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
        if c.captureMicrophone { try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue) }
        try await stream.startCapture()
        self.stream = stream
    }

    func setPaused(_ on: Bool) { let t = Self.now; queue.async { on ? self.clock.pause(at: t) : self.clock.resume(at: t) } }
    var elapsed: Double { queue.sync { clock.elapsed(at: Self.now).seconds } }

    func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
        guard b.isValid, writer?.status == .writing else { return }
        let t = b.presentationTimeStamp
        if type == .screen {
            // Frames without a picture only say that nothing changed.
            guard let info = (CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
                  let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete, let pixels = b.imageBuffer else { return }
            clock.start(at: t)
            lastBuffer = pixels
            if let m = clock.movieTime(for: t) { append(pixels, at: m) }
        } else if let m = clock.movieTime(for: t), let input = type == .audio ? system : mic, input.isReadyForMoreMediaData {
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48000), presentationTimeStamp: m, decodeTimeStamp: .invalid)
            var copy: CMSampleBuffer?
            if let d = b.formatDescription?.audioStreamBasicDescription?.mSampleRate, d > 0 { timing.duration = CMTime(value: 1, timescale: CMTimeScale(d)) }
            CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: b, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &copy)
            if let copy { input.append(copy) }
        }
    }

    private func append(_ p: CVPixelBuffer, at m: CMTime) {
        guard m > lastTime, video?.isReadyForMoreMediaData == true else { return }
        if adaptor?.append(p, withPresentationTime: m) == true { lastTime = m }
    }

    func stream(_ s: SCStream, didStopWithError e: Error) { stream = nil; onMain { self.failed(e) } }

    /// Ends the recording and returns the finished movie.
    func stop() async throws -> URL {
        let t = Self.now
        try? await stream?.stopCapture()
        stream = nil
        let tracks = queue.sync { () -> Int in
            let end = clock.elapsed(at: t)
            // A still screen sends no new frames: repeat the last one so that the movie keeps its full length.
            if let p = lastBuffer { append(p, at: end) }
            lastBuffer = nil
            [video, system, mic].forEach { $0?.markAsFinished() }
            if end > .zero { writer?.endSession(atSourceTime: end) }
            return (system == nil ? 0 : 1) + (mic == nil ? 0 : 1)
        }
        guard let writer else { throw VideoExportError.failed("Nothing was recorded.") }
        await writer.finishWriting()
        guard writer.status == .completed, lastTime >= .zero else { throw writer.error ?? VideoExportError.failed("Nothing was recorded.") }
        guard tracks == 2 else { return url }
        let mixed = url.deletingPathExtension().appendingPathExtension("mixed.mp4")
        do { try await VideoExport.mixAudio(url, to: mixed, type: .mp4); try? FileManager.default.removeItem(at: url); return mixed }
        catch { return url } // Two separate sound tracks are still better than no recording.
    }

    func cancel() async {
        try? await stream?.stopCapture()
        stream = nil
        queue.sync { writer?.cancelWriting(); lastBuffer = nil }
        try? FileManager.default.removeItem(at: url)
    }
}
