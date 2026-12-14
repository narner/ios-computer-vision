import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Observation

struct SelectionFrame: Sendable {
  let id = UUID()
  let image: CGImage
}

@MainActor @Observable
final class CameraModel {
  let camera = CameraService()
  private(set) var drawMode = false
  private(set) var cameraReady = false
  private var modelReady = false
  var ready: Bool { cameraReady && modelReady }
  private(set) var preparing = false
  private(set) var running = false
  private(set) var frame: SelectionFrame?
  private(set) var mask: ObjectMask?
  private(set) var overlay: CGImage?
  private(set) var cutout: CGImage?
  private(set) var message = "Preparing MobileSAM…"
  private let cameraProvider: any CameraProviding
  private let prepareModel: @Sendable () async throws -> Void
  private let findObject: @Sendable (CGImage, UUID, SelectionPrompt) async throws -> ObjectMask?
  private let encodePNG: @Sendable (CGImage) async -> Data?
  private var active = false
  private var request: Task<Void, Never>?
  private var generation = UUID()
  private var activationID = UUID()

  init(
    cameraProvider: (any CameraProviding)? = nil,
    prepareModel: (@Sendable () async throws -> Void)? = nil,
    findObject: (@Sendable (CGImage, UUID, SelectionPrompt) async throws -> ObjectMask?)? = nil,
    encodePNG: @escaping @Sendable (CGImage) async -> Data? = CameraModel.renderPNG
  ) {
    let service = SegmentationService()
    self.cameraProvider = cameraProvider ?? camera
    self.prepareModel = prepareModel ?? { try await service.prepare() }
    self.findObject = findObject ?? { image, id, prompt in
      try await service.find(in: image, frameID: id, prompt: prompt)
    }
    self.encodePNG = encodePNG
    self.cameraProvider.setEventHandler { [weak self] event in
      Task { @MainActor [weak self] in self?.cameraEvent(event) }
    }
  }

  private func cameraEvent(_ event: CameraEvent) {
    guard active else { return }
    switch event {
    case .interrupted, .failed:
      activationID = UUID()
      preparing = false
      cameraReady = false
      cancel()
      message = "Camera interrupted. Try again when it is available."
    case .resumed:
      // Retry also reloads the model if the interruption happened during preparation.
      let activation = activationID
      Task { [weak self] in
        guard let self, self.active, self.activationID == activation else { return }
        await self.activate()
      }
    }
  }

  func activate() async {
    active = true
    let activation = UUID()
    activationID = activation
    cameraReady = false
    preparing = true
    defer { if activationID == activation { preparing = false } }
    do {
      try await cameraProvider.start()
      try Task.checkCancellation()
      guard activationID == activation else { return }
      cameraReady = true
      if !modelReady {
        message = "Preparing MobileSAM…"
        try await prepareModel()
        try Task.checkCancellation()
        guard activationID == activation, active else { return }
        modelReady = true
      }
      if frame == nil { message = "Tap an object to cut it out" }
    } catch is CancellationError {} catch {
      guard activationID == activation else { return }
      cameraReady = false
      message = error.localizedDescription
    }
  }

  func deactivate() async {
    active = false
    let activation = UUID()
    activationID = activation
    preparing = false
    cameraReady = false
    cancel()
    let previous = request
    // Stop promptly even when Core ML is still draining a cancelled prediction.
    await cameraProvider.stop()
    await previous?.value
    guard activationID == activation else { return }
    if frame != nil, mask == nil {
      message = drawMode ? "Draw around an object" : "Tap an object in this frame"
    }
  }

  private func cancel() {
    generation = UUID()
    running = false
    request?.cancel()
  }

  func clear() {
    cancel()
    drawMode = false
    frame = nil
    mask = nil
    overlay = nil
    cutout = nil
    if ready { message = "Tap an object to cut it out" }
  }

  func select(at point: CGPoint) {
    guard ready, !running, cutout == nil,
      point.x.isFinite, point.y.isFinite,
      point.x >= 0, point.y >= 0, point.x < 1, point.y < 1
    else { return }
    select(prompt: .point(point))
  }

  func setDrawMode(_ enabled: Bool) {
    guard ready, !running, cutout == nil else { return }
    drawMode = enabled
    if enabled {
      if frame == nil { select(prompt: nil) } else { message = "Draw around an object" }
    } else {
      message = "Tap an object to select it"
    }
  }

  func select(outline points: [CGPoint]) {
    guard ready, drawMode, frame != nil, !running else { return }
    guard let outline = DrawnOutline(points: points) else {
      message = "Draw a larger outline around the object"
      return
    }
    select(prompt: .outline(outline))
  }

  private func select(prompt: SelectionPrompt?) {
    cancel()
    let previous = request
    let token = generation
    let existingFrame = frame
    mask = nil
    overlay = nil
    running = true
    message = existingFrame == nil ? "Capturing photo…" : "Selecting…"
    request = Task {
      // A Core ML prediction may finish after cancellation; never overlap requests.
      await previous?.value
      guard !Task.isCancelled, generation == token else { return }
      defer { if generation == token { running = false } }
      do {
        let selectedFrame: SelectionFrame
        if let existingFrame {
          selectedFrame = existingFrame
        } else {
          selectedFrame = SelectionFrame(image: try await cameraProvider.frame().image)
        }
        guard !Task.isCancelled, generation == token else { return }
        frame = selectedFrame
        guard let prompt else {
          message = "Draw around an object"
          return
        }
        message = drawMode ? "Refining edges…" : "Selecting…"
        let selection = try await findObject(selectedFrame.image, selectedFrame.id, prompt)
        let rendered = try await Task.detached(priority: .userInitiated) {
          try selection?.overlay()
        }.value
        guard !Task.isCancelled, generation == token else { return }
        mask = selection
        overlay = rendered
        message =
          selection == nil
          ? (drawMode
            ? "Try drawing more closely around the object"
            : "No clear object here — try another tap")
          : (drawMode
            ? "Edges refined — ready to cut out" : "Cut out, or tap to change the selection")
      } catch is CancellationError {} catch {
        guard generation == token else { return }
        message = error.localizedDescription
      }
    }
  }


  func cutoutPNG() async -> Data? {
    guard !running, let cutout else { return nil }
    let token = generation
    running = true
    defer { if generation == token { running = false } }
    let data = await encodePNG(cutout)
    guard !Task.isCancelled, generation == token else { return nil }
    if data == nil { message = "Could not copy the cutout. Please try again." }
    return data
  }

  nonisolated private static func renderPNG(_ image: CGImage) async -> Data? {
    await Task.detached(priority: .userInitiated) { () -> Data? in
      let buffer = NSMutableData()
      guard let destination = CGImageDestinationCreateWithData(
        buffer, UTType.png.identifier as CFString, 1, nil)
      else { return nil }
      CGImageDestinationAddImage(destination, image, nil)
      guard CGImageDestinationFinalize(destination) else { return nil }
      return buffer as Data
    }.value
  }

  func makeCutout() async {
    guard !running, let frame, let mask else { return }
    let token = generation
    running = true
    defer { if generation == token { running = false } }
    do {
      let image = try await Task.detached(priority: .userInitiated) {
        try mask.cutout(from: frame.image)
      }.value
      guard !Task.isCancelled, token == generation else { return }
      cutout = image
    } catch { if token == generation { message = error.localizedDescription } }
  }
}
