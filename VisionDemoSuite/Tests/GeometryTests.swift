import AVFoundation
import CoreImage
import XCTest

@testable import OCR

final class GeometryTests: XCTestCase {
  @MainActor func testPlaybackResumesAfterSceneReactivation() async {
    let model = PlaybackModel()
    defer { model.stop() }
    await model.load()
    XCTAssertTrue(model.isPlaying)
    model.setSceneActive(false)
    XCTAssertFalse(model.isPlaying)
    model.setSceneActive(true)
    XCTAssertTrue(model.isPlaying)
    model.stop()
    model.setSceneActive(true)
    XCTAssertFalse(model.isPlaying, "A stopped model must not restart without loading")
  }

  @MainActor func testConcurrentLoadsReleasePlaybackAfterStop() async {
    weak var releasedModel: PlaybackModel?
    await loadConcurrentlyAndStop { releasedModel = $0 }
    XCTAssertNil(releasedModel, "Overlapping loads must not leave an orphaned display link")
  }

  @MainActor private func loadConcurrentlyAndStop(_ observe: (PlaybackModel) -> Void) async {
    let model = PlaybackModel()
    // Keep display ticks from launching analysis while checking resource ownership.
    model.setSceneActive(false)
    observe(model)
    async let first: Void = model.load()
    async let second: Void = model.load()
    _ = await (first, second)
    model.stop()
  }

  @MainActor func testStoppedPlaybackCanLoadAgain() async {
    let model = PlaybackModel()
    defer { model.stop() }
    await model.load()
    XCTAssertTrue(model.isPlaying)
    model.stop()
    XCTAssertNil(model.frame)
    XCTAssertNil(model.presentation)
    XCTAssertFalse(model.analysis.hasVisibleResults)
    await model.load()
    XCTAssertTrue(model.isPlaying)
  }

  @MainActor func testKnownQRCodeDecodes() async throws {
    let payload = "https://example.com/vision-demo"
    let filter = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator"))
    filter.setValue(Data(payload.utf8), forKey: "inputMessage")
    let code = try XCTUnwrap(filter.outputImage).transformed(by: .init(scaleX: 12, y: 12))
    let extent = code.extent.insetBy(dx: -48, dy: -48)
    let padded = code.composited(over: CIImage(color: .white).cropped(to: extent))
    let image = try XCTUnwrap(CIContext().createCGImage(padded, from: extent))
    let result = try await VisionProcessor().analyze(image, kind: .codes)
    XCTAssertTrue(result.detections.contains { $0.label == payload })
  }

  @MainActor func testBundledCodeFootageDecodes() async throws {
    let url = try XCTUnwrap(Bundle.main.url(forResource: "codes", withExtension: "mp4"))
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    generator.appliesPreferredTrackTransform = true
    let processor = VisionProcessor()
    var decoded = 0
    for sample in 0..<12 {
      let frame = try await generator.image(
        at: CMTime(seconds: Double(sample), preferredTimescale: 600))
      let result = try await processor.analyze(frame.image, kind: .codes)
      // Motion and framing can make individual samples unreadable; require a
      // real decode across the clip, not a detection in every sampled frame.
      for detection in result.detections {
        XCTAssertEqual(detection.corners.count, 4, "QR overlays must follow all four corners")
      }
      decoded += result.detections.filter { !$0.label.isEmpty && $0.label != "Undecoded code" }.count
    }
    XCTAssertGreaterThan(decoded, 0, "The bundled real footage must contain a readable code")
  }

  func testRecordingRejectsMissingAndFailedAnalysis() {
    var evidence = RecordingEvidence()
    XCTAssertFalse(evidence.canExport)
    for _ in 0..<10 { evidence.observe(false) }
    XCTAssertFalse(evidence.canExport)
    for _ in 0..<3 { evidence.observe(true) }
    XCTAssertTrue(evidence.canExport)
    evidence.failed = true
    XCTAssertFalse(evidence.canExport)
  }

  func testPersonOverlayLeavesBackgroundTransparent() {
    let extent = CGRect(x: 0, y: 0, width: 2, height: 1)
    let mask = CIImage(color: .white).cropped(to: CGRect(x: 1, y: 0, width: 1, height: 1))
      .composited(over: CIImage(color: .black).cropped(to: extent))
    let overlay = PersonOverlay.image(mask: mask, extent: extent)
    var pixels = [UInt8](repeating: 0, count: 8)
    CIContext().render(
      overlay, toBitmap: &pixels, rowBytes: 8, bounds: extent,
      format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
    XCTAssertEqual(pixels[3], 0, "Background must be transparent")
    XCTAssertEqual(Int(pixels[7]), 115, accuracy: 2, "Person tint must be translucent")
  }

  @MainActor func testPortraitFillDoesNotDistort() {
    let output = CGRect(x: 0, y: 0, width: 1080, height: 1920)
    XCTAssertEqual(FrameRenderer.fill(CGSize(width: 720, height: 1280), inside: output), output)
  }

  @MainActor func testLandscapeFillCentersCrop() {
    let output = CGRect(x: 0, y: 0, width: 1080, height: 1920)
    let rect = FrameRenderer.fill(CGSize(width: 1920, height: 1080), inside: output)
    XCTAssertEqual(rect.height, 1920)
    XCTAssertEqual(rect.midX, output.midX, accuracy: 0.001)
    XCTAssertLessThan(rect.minX, 0)
  }

  @MainActor func testVisionOriginMapsToBottomLeft() {
    let rect = CGRect(x: 12, y: 20, width: 100, height: 200)
    XCTAssertEqual(FrameRenderer.point(.zero, in: rect), CGPoint(x: 12, y: 220))
    XCTAssertEqual(FrameRenderer.point(CGPoint(x: 1, y: 1), in: rect), CGPoint(x: 112, y: 20))
  }
}
