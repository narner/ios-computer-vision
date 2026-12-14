import Foundation
import Observation

/// Invalidates results immediately when the question or app lifecycle changes.
struct AnswerRevision {
  private(set) var value = 0
  mutating func invalidate() { value += 1 }
  func accepts(_ revision: Int) -> Bool { revision == value }
}

@MainActor @Observable
final class CameraDemoModel {
  let camera = CameraService()
  var question = "Describe the scene"
  private(set) var isLive = false
  private(set) var isReady = false
  private(set) var cameraReady = false
  private(set) var isLoading = false
  private(set) var isAnswering = false
  private(set) var progress = 0.0
  private(set) var answer: CameraAnswer?
  private(set) var answeredFrame: CameraFrame?
  private(set) var answeredQuestion = ""
  private(set) var modelError: String?
  private(set) var cameraError: String?
  private(set) var answerError: String?

  @ObservationIgnored private let engine: any VLMProcessing
  @ObservationIgnored private let frameSource: any CameraProviding
  @ObservationIgnored private var revision = AnswerRevision()
  @ObservationIgnored private var active = false
  @ObservationIgnored private var cameraRevision = AnswerRevision()
  @ObservationIgnored private var answerTask: Task<Void, Never>?
  @ObservationIgnored private var loadTask: Task<Void, Never>?
  @ObservationIgnored private var cameraTask: Task<Void, Never>?

  init(engine: any VLMProcessing = VLMEngine(), frameSource: (any CameraProviding)? = nil) {
    self.engine = engine
    self.frameSource = frameSource ?? camera
  }

  var canAsk: Bool {
    active && isReady && cameraReady && !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  func load() {
    guard !isReady, loadTask == nil else { return }
    isLoading = true
    modelError = nil
    progress = 0
    loadTask = Task {
      defer { isLoading = false; loadTask = nil }
      do {
        try await engine.load { [weak self] fraction in
          Task { @MainActor in
            guard let self, self.isLoading, fraction.isFinite else { return }
            self.progress = min(max(fraction, 0), 1)
          }
        }
        isReady = true
      } catch {
        modelError = error.localizedDescription
      }
    }
  }

  func setActive(_ value: Bool) {
    active = value
    cameraRevision.invalidate()
    let currentRevision = cameraRevision.value
    cameraReady = false
    stopAnswers()
    let previous = cameraTask
    cameraTask = Task {
      // Serialize permission/start/stop across fast foreground/background transitions.
      await previous?.value
      guard cameraRevision.accepts(currentRevision) else { return }
      defer { if cameraRevision.accepts(currentRevision) { cameraTask = nil } }
      if value {
        do {
          cameraError = nil
          try await frameSource.start()
          guard cameraRevision.accepts(currentRevision) else { return }
          cameraReady = active
        } catch {
          guard cameraRevision.accepts(currentRevision) else { return }
          cameraError = error.localizedDescription
        }
      } else {
        await frameSource.stop()
      }
    }
  }

  func questionChanged() {
    revision.invalidate()
    answerTask?.cancel()
    answer = nil
    answeredFrame = nil
    answerError = nil
    // The previous task restarts live mode only after it has drained inference.
    if isLive && answerTask == nil { startAnswers() }
  }

  func toggleLive() {
    if isLive {
      stopAnswers()
    } else if canAsk {
      isLive = true
      startAnswers()
    }
  }

  func askOnce() {
    guard canAsk, answerTask == nil else { return }
    startAnswers()
  }

  func stopAnswers() {
    isLive = false
    revision.invalidate()
    answerTask?.cancel()
  }

  private func startAnswers() {
    guard canAsk, answerTask == nil else { return }
    answerTask = Task {
      defer {
        isAnswering = false
        answerTask = nil
        if isLive && canAsk { startAnswers() }
      }
      repeat {
        let currentRevision = revision.value
        let currentQuestion = question.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
          isAnswering = true
          answerError = nil
          let frame = try await frameSource.frame()
          try Task.checkCancellation()
          let result = try await engine.answer(frame: frame, question: currentQuestion) { [weak self] partial in
            guard let self, self.revision.accepts(currentRevision), self.active,
              !Task.isCancelled else { return }
            self.answer = partial
            self.answeredFrame = frame
            self.answeredQuestion = currentQuestion
          }
          try Task.checkCancellation()
          guard revision.accepts(currentRevision), active else { return }
          answer = result
          answeredFrame = frame
          answeredQuestion = currentQuestion
          isAnswering = false

        } catch is CancellationError {
          return
        } catch {
          guard revision.accepts(currentRevision), active else { return }
          answerError = error.localizedDescription
          isLive = false
          return
        }
      } while isLive && canAsk && !Task.isCancelled
    }
  }
}
