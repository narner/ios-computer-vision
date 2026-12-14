import AVFoundation
import CoreImage
import OSLog
import Observation
import QuartzCore
import UIKit
import VideoToolbox

@MainActor @Observable
final class PlaybackModel: NSObject {
  let kind = DemoKind.current
  private(set) var frame: CGImage?
  private(set) var presentation: UIImage?
  private(set) var recordingURL: URL?
  private(set) var isRecording = false
  private(set) var analysis = Analysis()
  private(set) var error: String?
  private(set) var latency: Double = 0
  private(set) var isPlaying = false
  @ObservationIgnored private let player = AVPlayer()
  @ObservationIgnored private let processor = VisionProcessor()
  @ObservationIgnored private let context = CIContext()
  @ObservationIgnored private var output: AVPlayerItemVideoOutput?
  @ObservationIgnored private var displayLink: CADisplayLink?
  @ObservationIgnored private var inFlight = false
  @ObservationIgnored private var generation = 0
  @ObservationIgnored private var loadingGeneration: Int?
  @ObservationIgnored private var sceneIsActive = true
  @ObservationIgnored private var transform = CGAffineTransform.identity
  @ObservationIgnored private var lastResultTime = 0.0
  @ObservationIgnored private var recorder: LiveRecorder?
  @ObservationIgnored private var startedRecording = 0.0
  @ObservationIgnored private var recordAfterWarmup = false
  @ObservationIgnored private var recordingEvidence = RecordingEvidence()
  @ObservationIgnored private var timings = FrameTimings()
  @ObservationIgnored private let logger = Logger(
    subsystem: "VisionDemoSuite", category: "Analysis")

  func load() async {
    guard displayLink == nil, loadingGeneration != generation else { return }
    let epoch = generation
    loadingGeneration = epoch
    defer {
      if loadingGeneration == epoch { loadingGeneration = nil }
    }
    guard let url = Bundle.main.url(forResource: kind.rawValue, withExtension: "mp4") else {
      error = "Missing bundled video: \(kind.rawValue).mp4"
      return
    }
    do {
      let asset = AVURLAsset(url: url)
      guard let track = try await asset.loadTracks(withMediaType: .video).first else {
        error = "The bundled file has no video track."
        return
      }
      let preferredTransform = try await track.load(.preferredTransform)
      await processor.reset()
      guard !Task.isCancelled, epoch == generation else { return }
      transform = preferredTransform
      let item = AVPlayerItem(asset: asset)
      let videoOutput = AVPlayerItemVideoOutput(pixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
      ])
      item.add(videoOutput)
      output = videoOutput
      player.replaceCurrentItem(with: item)
      player.isMuted = true
      let link = CADisplayLink(target: self, selector: #selector(tick))
      link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
      link.isPaused = true
      link.add(to: .main, forMode: .common)
      displayLink = link
      play()
      recordAfterWarmup = ProcessInfo.processInfo.arguments.contains("--record")
    } catch {
      guard !Task.isCancelled, epoch == generation else { return }
      self.error = error.localizedDescription
    }
  }

  func play() {
    guard sceneIsActive, displayLink != nil else { return }
    displayLink?.isPaused = false
    player.play()
    isPlaying = true
  }
  func pause() {
    displayLink?.isPaused = true
    player.pause()
    isPlaying = false
  }

  func setSceneActive(_ active: Bool) {
    sceneIsActive = active
    if active {
      play()
    } else {
      // Reject in-flight results even if the scene becomes active before they finish.
      if displayLink != nil { generation += 1 }
      finishRecording()
      pause()
      analysis = Analysis()
    }
  }

  func stop() {
    pause()
    generation += 1
    displayLink?.invalidate()
    displayLink = nil
    output = nil
    player.replaceCurrentItem(with: nil)
    frame = nil
    presentation = nil
    analysis = Analysis()
    latency = 0
    lastResultTime = 0
    recorder?.cancel()
    recorder = nil
    isRecording = false
    recordAfterWarmup = false
  }

  func replay() async {
    guard !isRecording else { return }
    generation += 1
    pause()
    let epoch = generation
    analysis = Analysis()
    await player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
    await processor.reset()
    guard epoch == generation, displayLink != nil else { return }
    if recordAfterWarmup, sceneIsActive {
      recordAfterWarmup = false
      startRecording()
    }
    play()
  }

  func startRecording() {
    guard recorder == nil else { return }
    do {
      recorder = try LiveRecorder(kind: kind)
      startedRecording = 0
      recordingEvidence = RecordingEvidence()
      isRecording = true
      recordingURL = nil
    } catch { self.error = error.localizedDescription }
  }

  func finishRecording() {
    guard let recording = recorder else { return }
    recorder = nil
    isRecording = false
    guard recordingEvidence.canExport else {
      recording.cancel()
      error = "Recording discarded: live Vision results were missing or failed."
      logger.error("Recording discarded: live Vision results were missing or failed.")
      return
    }
    Task {
      do { recordingURL = try await recording.finish() } catch {
        recording.cancel()
        self.error = error.localizedDescription
      }
    }
  }

  @objc private func tick() {
    guard isPlaying, let output else { return }
    if let item = player.currentItem, item.currentTime() >= item.duration,
      item.duration.isNumeric {
      if isRecording { finishRecording() }
      pause()
      Task { await replay() }
      return
    }
    if kind == .codes, inFlight { return }
    let time = output.itemTime(forHostTime: CACurrentMediaTime())
    guard output.hasNewPixelBuffer(forItemTime: time),
      let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil)
    else { return }
    let conversionStarted = CACurrentMediaTime()
    guard let image = makeFrame(buffer) else { return }
    if kind == .codes {
      // Never composite delayed barcode geometry over a newer video frame.
      analyzeIfAvailable(image)
      return
    }
    frame = image
    if CACurrentMediaTime() - lastResultTime > 0.5 { analysis = Analysis() }
    present(image, result: analysis, conversionStarted: conversionStarted)
    analyzeIfAvailable(image)
  }

  private func present(_ image: CGImage, result: Analysis, conversionStarted: CFTimeInterval) {
    frame = image
    let drawingStarted = CACurrentMediaTime()
    let rendered = FrameRenderer.render(frame: image, analysis: result, kind: kind)
    let recordingStarted = CACurrentMediaTime()
    presentation = rendered
    if let recorder {
      let now = CACurrentMediaTime()
      if startedRecording == 0 { startedRecording = now }
      do { try recorder.append(rendered, at: now) } catch {
        self.error = error.localizedDescription
        recorder.cancel()
        self.recorder = nil
        isRecording = false
      }
      if now - startedRecording >= 10 { finishRecording() }
    }
    timings.observe(
      conversion: drawingStarted - conversionStarted,
      drawing: recordingStarted - drawingStarted,
      recording: CACurrentMediaTime() - recordingStarted)
  }

  private func makeFrame(_ buffer: CVPixelBuffer) -> CGImage? {
    if transform.isIdentity {
      var image: CGImage?
      guard VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image) == noErr else {
        return nil
      }
      return image
    }
    let input = CIImage(cvPixelBuffer: buffer).transformed(by: transform)
    return context.createCGImage(input, from: input.extent)
  }

  private func analyzeIfAvailable(_ image: CGImage) {
    // Never queue frames: playback continues while the analysis actor is busy.
    guard !inFlight else { return }
    inFlight = true
    let epoch = generation
    let started = CACurrentMediaTime()
    Task {
      defer { inFlight = false }
      do {
        let result = try await processor.analyze(image, kind: kind)
        guard epoch == generation, sceneIsActive else { return }
        latency = (CACurrentMediaTime() - started) * 1_000
        analysis = result
        lastResultTime = started
        error = nil
        if isRecording {
          recordingEvidence.observe(result.hasVisibleResults && latency < 500)
        }
        if kind == .codes {
          present(image, result: result, conversionStarted: CACurrentMediaTime())
        }
        logger.info("boxes=\(result.detections.count) joints=\(result.segments.count)")
        logger.info("mask=\(result.personOverlay != nil)")
      } catch {
        guard epoch == generation, sceneIsActive else { return }
        analysis = Analysis()
        self.error = error.localizedDescription
        if isRecording { recordingEvidence.failed = true }
        if kind == .codes {
          present(image, result: Analysis(), conversionStarted: CACurrentMediaTime())
        }
        logger.error("Vision failed: \(error.localizedDescription)")
      }
    }
  }
}

private struct FrameTimings {
  private var frames = 0
  private var conversionTotal = 0.0
  private var drawingTotal = 0.0
  private var recordingTotal = 0.0

  mutating func observe(conversion: Double, drawing: Double, recording: Double) {
    frames += 1
    conversionTotal += conversion
    drawingTotal += drawing
    recordingTotal += recording
    if frames == 60 {
      let scale = 1_000.0 / Double(frames)
      let logger = Logger(subsystem: "VisionDemoSuite", category: "FrameTimings")
      let conversionMean = conversionTotal * scale
      let drawingMean = drawingTotal * scale
      let recordingMean = recordingTotal * scale
      logger.info(
        "mean ms: conversion=\(conversionMean), drawing=\(drawingMean), recording=\(recordingMean)")
      self = FrameTimings()
    }
  }
}

/// A guard against exporting raw playback as a successful Vision demonstration.
/// Visual review is still required to assess accuracy and alignment.
struct RecordingEvidence {
  private(set) var positiveResults = 0
  var failed = false

  mutating func observe(_ visible: Bool) {
    if visible { positiveResults += 1 }
  }

  var canExport: Bool { positiveResults >= 3 && !failed }
}
