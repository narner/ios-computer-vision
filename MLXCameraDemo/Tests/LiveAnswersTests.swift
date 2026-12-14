import CoreGraphics
import XCTest
@testable import AskTheCamera

@MainActor
final class LiveAnswersTests: XCTestCase {
  func testLiveQuestionChangeDrainsOldRequestAndDiscardsItsAnswer() async throws {
    let engine = ControlledEngine()
    let model = CameraDemoModel(engine: engine, frameSource: FakeCamera())
    model.question = "Describe this view."
    model.load()
    model.setActive(true)
    try await eventually { model.canAsk }
    model.toggleLive()
    try await eventually { await engine.count == 1 }
    model.question = "What color is the mug?"
    model.questionChanged()
    // The cancelled operation deliberately ignores cancellation until explicitly released.
    XCTAssertNil(model.answer)
    let countBeforeRelease = await engine.count
    XCTAssertEqual(countBeforeRelease, 1)
    await engine.finish("Old scene")
    try await eventually { await engine.count == 2 }
    XCTAssertNil(model.answer)
    let questions = await engine.questions
    XCTAssertEqual(questions.last, "What color is the mug?")
    await engine.finish("The mug is blue.")
    try await eventually { model.answer?.text == "The mug is blue." }
    model.stopAnswers()
    model.setActive(false)
    let maximum = await engine.maximumConcurrent
    XCTAssertEqual(maximum, 1)
  }

  func testStreamsBeforeCompletionAndRejectsUpdatesAfterQuestionChange() async throws {
    let engine = ControlledEngine()
    let model = CameraDemoModel(engine: engine, frameSource: FakeCamera())
    model.question = "What is visible?"
    model.load()
    model.setActive(true)
    try await eventually { model.canAsk }
    model.askOnce()
    try await eventually { await engine.count == 1 }
    await engine.emit("A mug")
    XCTAssertEqual(model.answer?.text, "A mug")
    XCTAssertTrue(model.isAnswering)
    XCTAssertNotNil(model.answeredFrame)
    XCTAssertEqual(model.answeredQuestion, "What is visible?")
    model.question = "What color is it?"
    model.questionChanged()
    await engine.emit("Stale partial")
    XCTAssertNil(model.answer)
    await engine.finish("Stale completion")
    try await eventually { !model.isAnswering }
    XCTAssertNil(model.answer)
    model.setActive(false)
  }

  func testBackgroundStopsLiveModeAndRejectsLateResult() async throws {
    let engine = ControlledEngine()
    let model = CameraDemoModel(engine: engine, frameSource: FakeCamera())
    model.question = "Describe this view."
    model.load()
    model.setActive(true)
    try await eventually { model.canAsk }
    model.toggleLive()
    try await eventually { await engine.count == 1 }
    model.setActive(false)
    await engine.finish("Must not appear")
    try await eventually { !model.isAnswering }
    XCTAssertNil(model.answer)
    XCTAssertFalse(model.isLive)
    XCTAssertFalse(model.canAsk)
    let count = await engine.count
    XCTAssertEqual(count, 1)
  }

  func testBlankQuestionCannotStartInference() async throws {
    let engine = ControlledEngine()
    let model = CameraDemoModel(engine: engine, frameSource: FakeCamera())
    model.load()
    model.setActive(true)
    try await eventually { model.isReady && model.cameraReady }
    XCTAssertEqual(model.question, "Describe the scene")
    model.question = ""
    model.questionChanged()
    model.askOnce()
    XCTAssertFalse(model.canAsk)
    model.question = " \n "
    model.questionChanged()
    model.toggleLive()
    model.askOnce()
    XCTAssertFalse(model.canAsk)
    XCTAssertFalse(model.isLive)
    let count = await engine.count
    XCTAssertEqual(count, 0)
    model.setActive(false)
  }

  func testSupersededCameraStartCannotPublishReadiness() async throws {
    let camera = ControlledCamera()
    let model = CameraDemoModel(engine: ControlledEngine(), frameSource: camera)
    model.question = "Describe this view."
    model.load()
    model.setActive(true)
    try await eventually { await camera.starts == 1 }
    model.setActive(false)
    model.setActive(true)
    await camera.finishStart()
    try await eventually { await camera.starts == 2 }
    XCTAssertNil(model.cameraError)
    XCTAssertFalse(model.cameraReady)
    await camera.finishStart()
    try await eventually { model.canAsk }
    model.setActive(false)
    try await eventually { await camera.stops == 1 }
    XCTAssertFalse(model.cameraReady)
  }

  func testCameraStartFailureAfterBackgroundDoesNotPublishStaleError() async throws {
    let camera = ControlledCamera()
    let model = CameraDemoModel(engine: ControlledEngine(), frameSource: camera)
    model.setActive(true)
    try await eventually { await camera.starts == 1 }
    model.setActive(false)
    await camera.finishStart(error: CameraError.unavailable)
    try await eventually { await camera.stops == 1 }
    XCTAssertNil(model.cameraError)
    XCTAssertFalse(model.cameraReady)
  }

  func testStopThenRestartWaitsForCancelledInferenceToDrain() async throws {
    let engine = ControlledEngine()
    let model = CameraDemoModel(engine: engine, frameSource: FakeCamera())
    model.question = "Describe this view."
    model.load()
    model.setActive(true)
    try await eventually { model.canAsk }
    model.toggleLive()
    try await eventually { await engine.count == 1 }
    model.stopAnswers()
    model.toggleLive()
    await engine.finish("Cancelled answer")
    try await eventually { await engine.count == 2 }
    XCTAssertNil(model.answer)
    model.stopAnswers()
    await engine.finish("Also cancelled")
    try await eventually { !model.isAnswering }
    XCTAssertNil(model.answer)
    let maximum = await engine.maximumConcurrent
    XCTAssertEqual(maximum, 1)
    model.setActive(false)
  }

  func testMissingCachedFilesRetryRemoteWithoutDeletingOtherFiles() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let marker = directory.appending(path: "ready")
    let weights = directory.appending(path: "weights")
    try Data().write(to: marker)
    try Data([42]).write(to: weights)
    let loader = CacheLoader(failCache: true)
    let value = try await ModelCache.load(marker: marker) { try await loader.load(cached: $0) }
    XCTAssertEqual(value, "loaded")
    let attempts = await loader.attempts
    XCTAssertEqual(attempts, [true, false])
    XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
    XCTAssertEqual(try Data(contentsOf: weights), Data([42]))
  }

  func testHealthyCacheDoesNotDownloadAgain() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let marker = directory.appending(path: "ready")
    try Data().write(to: marker)
    let loader = CacheLoader()
    _ = try await ModelCache.load(marker: marker) { try await loader.load(cached: $0) }
    let attempts = await loader.attempts
    XCTAssertEqual(attempts, [true])
  }

  func testCancelledCacheLoadPreservesMarkerAndDoesNotDownload() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let marker = directory.appending(path: "ready")
    try Data().write(to: marker)
    let loader = CacheLoader(cancel: true)
    do {
      _ = try await ModelCache.load(marker: marker) { try await loader.load(cached: $0) }
      XCTFail("Expected cancellation")
    } catch is CancellationError { }
    let attempts = await loader.attempts
    XCTAssertEqual(attempts, [true])
    XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
  }

  func testFailedDownloadDoesNotWriteCompletionMarker() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let marker = directory.appending(path: "ready")
    let loader = CacheLoader(failRemote: true)
    do {
      _ = try await ModelCache.load(marker: marker) { try await loader.load(cached: $0) }
      XCTFail("Expected download failure")
    } catch CameraError.unavailable { }
    XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
  }

  private func eventually(_ condition: () async -> Bool) async throws {
    let deadline = Date().addingTimeInterval(3)
    while !(await condition()) {
      if Date() > deadline {
        XCTFail("Timed out waiting for state transition")
        throw CameraError.unavailable
      }
      try await Task.sleep(for: .milliseconds(10))
    }
  }
}

private actor ControlledEngine: VLMProcessing {
  private var pending: CheckedContinuation<CameraAnswer, Never>?
  private var update: (@MainActor @Sendable (CameraAnswer) async -> Void)?
  private(set) var questions: [String] = []
  private(set) var maximumConcurrent = 0
  private var concurrent = 0
  var count: Int { questions.count }
  func load(progress: @escaping @Sendable (Double) -> Void) async throws { progress(1) }
  func answer(frame: CameraFrame, question: String,
    onUpdate: @escaping @MainActor @Sendable (CameraAnswer) async -> Void) async throws -> CameraAnswer {
    update = onUpdate
    concurrent += 1
    maximumConcurrent = max(maximumConcurrent, concurrent)
    questions.append(question)
    let answer = await withCheckedContinuation { pending = $0 }
    concurrent -= 1
    return answer
  }
  func emit(_ text: String) async {
    await update?(CameraAnswer(text: text, elapsed: 0.1, firstTokenTime: 0.05))
  }
  func finish(_ text: String) {
    pending?.resume(returning: CameraAnswer(text: text, elapsed: 0.2, firstTokenTime: 0.1))
    pending = nil
  }
}

private struct FakeCamera: CameraProviding {
  func start() async throws {}
  func stop() async {}
  func frame() async throws -> CameraFrame {
    let context = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    return CameraFrame(image: try XCTUnwrap(context.makeImage()), capturedAt: Date())
  }
}

private actor ControlledCamera: CameraProviding {
  private var pending: CheckedContinuation<Void, Error>?
  private(set) var starts = 0
  private(set) var stops = 0
  func start() async throws {
    starts += 1
    try await withCheckedThrowingContinuation { pending = $0 }
  }
  func stop() async { stops += 1 }
  func frame() async throws -> CameraFrame { try await FakeCamera().frame() }
  func finishStart(error: (any Error)? = nil) {
    if let error { pending?.resume(throwing: error) }
    else { pending?.resume() }
    pending = nil
  }
}

private actor CacheLoader {
  let failCache: Bool
  let failRemote: Bool
  let cancel: Bool
  private(set) var attempts: [Bool] = []
  init(failCache: Bool = false, failRemote: Bool = false, cancel: Bool = false) {
    self.failCache = failCache
    self.failRemote = failRemote
    self.cancel = cancel
  }
  func load(cached: Bool) throws -> String {
    attempts.append(cached)
    if cancel { throw CancellationError() }
    if cached ? failCache : failRemote { throw CameraError.unavailable }
    return "loaded"
  }
}
