import AVFoundation
import UIKit

/// Records only frames displayed during live processing, using wall-clock timestamps.
@MainActor
final class LiveRecorder {
  let url: URL
  private let pendingURL: URL
  private let writer: AVAssetWriter
  private let input: AVAssetWriterInput
  private let adaptor: AVAssetWriterInputPixelBufferAdaptor
  private var startTime: CFTimeInterval?
  private let outputSize: CGSize

  init(kind: DemoKind) throws {
    outputSize = FrameRenderer.outputSize(for: kind)
    url = URL.documentsDirectory.appending(
      path: "\(kind.rawValue)-live-verified-\(UUID().uuidString).mp4")
    pendingURL = url.deletingLastPathComponent().appending(
      path: ".pending-\(UUID().uuidString).mp4")
    writer = try AVAssetWriter(outputURL: pendingURL, fileType: .mp4)
    input = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: Int(outputSize.width), AVVideoHeightKey: Int(outputSize.height),
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 12_000_000]
      ])
    input.expectsMediaDataInRealTime = true
    adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
        kCVPixelBufferWidthKey as String: Int(outputSize.width),
        kCVPixelBufferHeightKey as String: Int(outputSize.height),
        kCVPixelBufferCGImageCompatibilityKey as String: true,
        kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
      ])
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? RecordingError.failed }
    writer.startSession(atSourceTime: .zero)
  }

  func append(_ image: UIImage, at hostTime: CFTimeInterval) throws {
    guard writer.status == .writing else { throw writer.error ?? RecordingError.failed }
    guard input.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool else { return }
    var output: CVPixelBuffer?
    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &output) == kCVReturnSuccess,
      let buffer = output, let cgImage = image.cgImage
    else { throw RecordingError.failed }
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    guard
      let context = CGContext(
        data: CVPixelBufferGetBaseAddress(buffer),
        width: Int(outputSize.width), height: Int(outputSize.height),
        bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)
    else {
      throw RecordingError.failed
    }
    context.draw(cgImage, in: CGRect(origin: .zero, size: outputSize))
    if startTime == nil { startTime = hostTime }
    let elapsed = hostTime - (startTime ?? hostTime)
    guard
      adaptor.append(
        buffer, withPresentationTime: CMTime(seconds: elapsed, preferredTimescale: 600))
    else {
      throw writer.error ?? RecordingError.failed
    }
  }

  func finish() async throws -> URL {
    input.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else { throw writer.error ?? RecordingError.failed }
    try FileManager.default.moveItem(at: pendingURL, to: url)
    return url
  }

  func cancel() {
    writer.cancelWriting()
    try? FileManager.default.removeItem(at: pendingURL)
  }

  enum RecordingError: Error { case failed }
}
