import AVFoundation
import ImageIO
import Testing
@testable import SnapumaCore

/// Uses a small movie made on the spot: 2 seconds, 20 frames per second, 64 × 48.
@Suite struct VideoExportTests {
    private func movie() async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mov")
        let w = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 48])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        w.add(input); w.startWriting(); w.startSession(atSourceTime: .zero)
        for i in 0..<40 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            var b: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 48, kCVPixelFormatType_32BGRA, nil, &b)
            CVPixelBufferLockBaseAddress(b!, []); memset(CVPixelBufferGetBaseAddress(b!)!, Int32(i * 6), CVPixelBufferGetDataSize(b!)); CVPixelBufferUnlockBaseAddress(b!, [])
            adaptor.append(b!, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 20))
        }
        w.endSession(atSourceTime: CMTime(value: 2, timescale: 1))
        input.markAsFinished(); await w.finishWriting()
        return url
    }
    private let middle = CMTimeRange(start: CMTime(value: 1, timescale: 2), duration: CMTime(value: 1, timescale: 1))

    @Test(arguments: [VideoFormat.mp4, .mov]) func trims(_ f: VideoFormat) async throws {
        let src = try await movie(), out = src.deletingPathExtension().appendingPathExtension("out.\(f.rawValue)")
        defer { for u in [src, out] { try? FileManager.default.removeItem(at: u) } }
        try await VideoExport.export(src, range: middle, format: f, gifFPS: 10, gifScale: 1, to: out)
        #expect(abs(try await AVURLAsset(url: out).load(.duration).seconds - 1) < 0.1)
    }

    @Test func gifHasTheAskedFramesAndSize() async throws {
        let src = try await movie(), out = src.deletingPathExtension().appendingPathExtension("gif")
        defer { for u in [src, out] { try? FileManager.default.removeItem(at: u) } }
        try await VideoExport.export(src, range: middle, format: .gif, gifFPS: 10, gifScale: 0.5, to: out)
        let g = try #require(CGImageSourceCreateWithURL(out as CFURL, nil)), first = try #require(CGImageSourceCreateImageAtIndex(g, 0, nil))
        #expect(CGImageSourceGetCount(g) == 10)
        #expect(first.width == 32 && first.height == 24)
    }
}
