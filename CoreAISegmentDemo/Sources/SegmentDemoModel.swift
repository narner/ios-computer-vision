import Foundation
import Observation

/// Invalidates results immediately when the prompt or app lifecycle changes.
struct ResultRevision {
  private(set) var value = 0
  mutating func invalidate() { value += 1 }
  func accepts(_ revision: Int) -> Bool { revision == value }
}

@MainActor @Observable
final class SegmentDemoModel {
  let camera = CameraService()
  var prompt = "lamp, chair, table"
  private(set) var isLive = false
  private(set) var isReady = false
  private(set) var cameraReady = false
  private(set) var isLoading = false
  private(set) var isSearching = false
  private(set) var result: SegmentationResult?
  private(set) var modelError: String?
  private(set) var cameraError: String?
  private(set) var searchError: String?

  @ObservationIgnored private let engine: any SegmentProcessing
  @ObservationIgnored private let frameSource: any CameraProviding
  @ObservationIgnored private var revision = ResultRevision()
  @ObservationIgnored private var active = false
  @ObservationIgnored private var cameraRevision = ResultRevision()
  @ObservationIgnored private var searchTask: Task<Void, Never>?
  @ObservationIgnored private var loadTask: Task<Void, Never>?
  @ObservationIgnored private var cameraTask: Task<Void, Never>?

  init(engine: any SegmentProcessing = SegmentEngine(), frameSource: (any CameraProviding)? = nil) {
    self.engine = engine
    self.frameSource = frameSource ?? camera
  }

  static let maximumPrompts = 4

  /// Comma-separated object names, trimmed, de-duplicated and capped.
  static func parsePrompts(_ text: String) -> [String] {
    var seen = Set<String>()
    return text.split(separator: ",")
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
      .prefix(maximumPrompts).map { $0 }
  }

  var prompts: [String] { Self.parsePrompts(prompt) }

  var canSearch: Bool { active && isReady && cameraReady && !prompts.isEmpty }

  func load() {
    guard !isReady, loadTask == nil else { return }
    isLoading = true
    modelError = nil
    loadTask = Task {
      defer { isLoading = false; loadTask = nil }
      do {
        try await engine.load()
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
    stopLive()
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

  func promptChanged() {
    revision.invalidate()
    searchTask?.cancel()
    result = nil
    searchError = nil
    // The previous task restarts live mode only after it has drained inference.
    if isLive && searchTask == nil { startSearching() }
  }

  func toggleLive() {
    if isLive {
      stopLive()
    } else if canSearch {
      isLive = true
      startSearching()
    }
  }

  /// Clears masks so the live preview shows through again.
  func clear() {
    stopLive()
    result = nil
    searchError = nil
  }

  func stopLive() {
    isLive = false
    revision.invalidate()
    searchTask?.cancel()
  }

  /// How long live mode waits for the camera's first frame before reporting an error.
  /// The session reports running a beat before frames arrive, for example right after
  /// launch or returning from the background.
  static let frameWaitLimit: Duration = .seconds(2)
  static let frameRetryInterval: Duration = .milliseconds(50)

  private func startSearching() {
    guard canSearch, searchTask == nil else { return }
    searchTask = Task {
      defer {
        isSearching = false
        searchTask = nil
        if isLive && canSearch { startSearching() }
      }
      repeat {
        let currentRevision = revision.value
        let currentPrompts = prompts
        do {
          isSearching = true
          searchError = nil
          let frame = try await nextFrame()
          try Task.checkCancellation()
          let found = try await engine.segment(frame: frame, prompts: currentPrompts)
          try Task.checkCancellation()
          guard revision.accepts(currentRevision), active else { return }
          result = found
          isSearching = false
        } catch is CancellationError {
          return
        } catch {
          guard revision.accepts(currentRevision), active else { return }
          searchError = error.localizedDescription
          isLive = false
          return
        }
      } while isLive && canSearch && !Task.isCancelled
    }
  }

  /// The newest camera frame, waiting up to `frameWaitLimit` for one to arrive.
  private func nextFrame() async throws -> CameraFrame {
    let deadline = ContinuousClock.now + Self.frameWaitLimit
    while true {
      do {
        return try await frameSource.frame()
      } catch CameraError.noFrame where ContinuousClock.now < deadline {
        try await Task.sleep(for: Self.frameRetryInterval)
      }
    }
  }
}
