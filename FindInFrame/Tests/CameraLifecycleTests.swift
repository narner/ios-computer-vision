#if canImport(UIKit)
import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
@testable import FindInFrame

private actor CameraStub: CameraProviding {
  nonisolated let handler = Mutex<(@Sendable (CameraEvent) -> Void)?>(nil)
  var failStart = false
  var stops = 0
  let image: CGImage
  init(image: CGImage) { self.image = image }
  nonisolated func setEventHandler(_ handler: @escaping @Sendable (CameraEvent) -> Void) {
    self.handler.withLock { $0 = handler }
  }
  nonisolated func emit(_ event: CameraEvent) { handler.withLock { $0 }?(event) }
  func setFailStart(_ fail: Bool) { failStart = fail }
  func start() async throws { if failStart { throw CameraError.unavailable } }
  func stop() async { stops += 1 }
  func frame() async throws -> CameraFrame { CameraFrame(image: image, capturedAt: Date()) }
}

private actor WorkGate {
  var entered = false
  var continuation: CheckedContinuation<Void, Never>?
  func wait() async {
    entered = true
    await withCheckedContinuation { continuation = $0 }
  }
  func release() { continuation?.resume(); continuation = nil }
}

@MainActor
struct CameraLifecycleTests {
  private func image() throws -> CGImage {
    let context = try #require(CGContext(data: nil, width: 4, height: 4,
      bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    return try #require(context.makeImage())
  }

  private func waitUntil(_ condition: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while !(await condition()) {
      try #require(ContinuousClock.now < deadline, "Asynchronous operation timed out")
      try await Task.sleep(for: .milliseconds(5))
    }
  }

  @Test func cameraRestartFailureCanRecover() async throws {
    let camera = CameraStub(image: try image())
    let model = CameraModel(cameraProvider: camera, prepareModel: {}, findObject: { _, _, _ in nil })
    await model.activate()
    #expect(model.ready)
    await model.deactivate()
    #expect(!model.ready)
    await camera.setFailStart(true)
    await model.activate()
    #expect(!model.ready)
    #expect(!model.preparing)
    await camera.setFailStart(false)
    await model.activate()
    #expect(model.ready)
  }

  @Test func interruptedInferenceCannotPublishAndResumeRecovers() async throws {
    let camera = CameraStub(image: try image())
    let gate = WorkGate()
    let mask = try #require(ObjectMask(pixels: Array(repeating: true, count: 16), width: 4, height: 4))
    let model = CameraModel(cameraProvider: camera, prepareModel: {}, findObject: { _, _, _ in
      await gate.wait()
      return mask
    })
    await model.activate()
    model.select(at: CGPoint(x: 0.5, y: 0.5))
    try await waitUntil { await gate.entered }
    camera.emit(.interrupted)
    try await waitUntil { !model.cameraReady }
    await gate.release()
    camera.emit(.resumed)
    try await waitUntil { model.ready }
    #expect(model.mask == nil)
    #expect(model.overlay == nil)
    #expect(!model.running)
  }

  @Test func backgroundStopsCameraBeforeInferenceFinishes() async throws {
    let camera = CameraStub(image: try image())
    let gate = WorkGate()
    let model = CameraModel(cameraProvider: camera, prepareModel: {}, findObject: { _, _, _ in
      await gate.wait()
      return nil
    })
    await model.activate()
    model.select(at: CGPoint(x: 0.5, y: 0.5))
    try await waitUntil { await gate.entered }
    let stop = Task { await model.deactivate() }
    try await waitUntil { await camera.stops == 1 }
    #expect(!model.ready)
    await gate.release()
    await stop.value
    #expect(model.mask == nil)
  }

  @Test func staleModelPreparationCannotReactivateBackgroundCamera() async throws {
    let camera = CameraStub(image: try image())
    let gate = WorkGate()
    let model = CameraModel(cameraProvider: camera, prepareModel: { await gate.wait() },
      findObject: { _, _, _ in nil })
    let start = Task { await model.activate() }
    try await waitUntil { await gate.entered }
    await model.deactivate()
    await gate.release()
    await start.value
    #expect(!model.ready)
    #expect(!model.preparing)
  }

  @Test func defaultEncoderProducesDecodablePNG() async throws {
    let camera = CameraStub(image: try image())
    let mask = try #require(ObjectMask(pixels: Array(repeating: true, count: 16), width: 4, height: 4))
    let model = CameraModel(cameraProvider: camera, prepareModel: {}, findObject: { _, _, _ in mask })
    await model.activate()
    model.select(at: CGPoint(x: 0.5, y: 0.5))
    try await waitUntil { !model.running }
    await model.makeCutout()
    let data = try #require(await model.cutoutPNG())
    #expect(Array(data.prefix(8)) == [137, 80, 78, 71, 13, 10, 26, 10])
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    #expect(decoded.width == 4)
    #expect(decoded.height == 4)
    #expect(!model.running)
  }

  @Test(arguments: [false, true]) func stalePNGIsDiscarded(background: Bool) async throws {
    let camera = CameraStub(image: try image())
    let gate = WorkGate()
    let mask = try #require(ObjectMask(pixels: Array(repeating: true, count: 16), width: 4, height: 4))
    let model = CameraModel(cameraProvider: camera, prepareModel: {},
      findObject: { _, _, _ in mask }, encodePNG: { _ in
        await gate.wait()
        return Data([1, 2, 3])
      })
    await model.activate()
    model.select(at: CGPoint(x: 0.5, y: 0.5))
    try await waitUntil { !model.running }
    await model.makeCutout()
    #expect(model.cutout != nil)
    let copy = Task { await model.cutoutPNG() }
    try await waitUntil { await gate.entered }
    if background { await model.deactivate() } else { model.clear() }
    await gate.release()
    #expect(await copy.value == nil)
    #expect(!model.running)
  }
}

#endif
