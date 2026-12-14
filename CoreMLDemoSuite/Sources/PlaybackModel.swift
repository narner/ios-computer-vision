import AVFoundation
import CoreImage
import Observation
import OSLog
import UIKit
import VideoToolbox

@MainActor @Observable
final class PlaybackModel: NSObject {
  private(set) var presentation: UIImage?
  private(set) var error: String?
  private(set) var isLoading = true
  private(set) var loadingMessage = "Preparing demo…"
  private(set) var processedFrames = 0
  @ObservationIgnored private let kind: DemoKind
  @ObservationIgnored private let processor = ModelProcessor()
  @ObservationIgnored private let modelStore = ModelStore()
  @ObservationIgnored private let player = AVPlayer()
  @ObservationIgnored private let context = CIContext()
  @ObservationIgnored private var output: AVPlayerItemVideoOutput?
  @ObservationIgnored private var link: CADisplayLink?
  @ObservationIgnored private var transform = CGAffineTransform.identity
  @ObservationIgnored private var active = true
  @ObservationIgnored private var inFlight = false
  @ObservationIgnored private var seeking = false
  @ObservationIgnored private var generation = 0
  @ObservationIgnored private var lifetime = 0
  @ObservationIgnored private var loadingEpoch: Int?
  @ObservationIgnored private var lastItemTime = CMTime.invalid
  @ObservationIgnored private let logger = Logger(subsystem: "CoreMLDemoSuite", category: "Inference")

  init(kind: DemoKind = .current) { self.kind = kind }

  func load() async {
    guard loadingEpoch == nil else { return }
    if error != nil { stop() }
    guard link == nil else { return }
    let epoch = lifetime
    loadingEpoch = epoch
    defer { if loadingEpoch == epoch { loadingEpoch = nil } }
    isLoading = true
    error = nil
    do {
      guard let url = Bundle.main.url(forResource: kind.rawValue, withExtension: "mp4") else {
        throw DemoError.missing("\(kind.rawValue).mp4")
      }
      let allowNetwork = !ProcessInfo.processInfo.arguments.contains("--offline-models")
      #if DEMO_RFDETR
      guard let modelURL = Bundle.main.url(forResource: "RFDETRNano", withExtension: "mlmodelc"),
            let metadata = Bundle.main.url(forResource: "RFDETRNano.mlpackage.rfdetr", withExtension: "json") else {
        throw DemoError.missing("RF-DETR Nano model or labels")
      }
      try await processor.load(kind: kind, modelURL: modelURL, rfMetadata: metadata)
      #else
      let modelURL = try await modelStore.prepare(kind, allowNetwork: allowNetwork) { [weak self] message in
        await self?.setLoadingMessage(message, epoch: epoch)
      }
      try Task.checkCancellation()
      guard epoch == lifetime else { return }
      try await processor.load(kind: kind, modelURL: modelURL)
      #endif
      try Task.checkCancellation()
      guard epoch == lifetime else { return }
      if kind == .matching {
        let textURL = try await modelStore.prepare(specification: .matchingText, allowNetwork: allowNetwork) {
          [weak self] message in await self?.setLoadingMessage("Text encoder: " + message, epoch: epoch)
        }
        try Task.checkCancellation()
        guard epoch == lifetime else { return }
        try await processor.loadTextEncoder(at: textURL)
      }
      let asset = AVURLAsset(url: url)
      guard let track = try await asset.loadTracks(withMediaType: .video).first else {
        throw DemoError.invalidOutput("No video track")
      }
      let preferredTransform = try await track.load(.preferredTransform)
      guard !Task.isCancelled, epoch == lifetime else { return }
      transform = preferredTransform
      let item = AVPlayerItem(asset: asset)
      let video = AVPlayerItemVideoOutput(pixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
      ])
      item.add(video); output = video
      player.replaceCurrentItem(with: item); player.isMuted = true
      let ticker = CADisplayLink(target: self, selector: #selector(tick))
      ticker.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
      ticker.isPaused = !active
      ticker.add(to: .main, forMode: .common); link = ticker
      isLoading = false
      if active { player.play() }
    } catch {
      guard epoch == lifetime, !Task.isCancelled else { return }
      self.error = error.localizedDescription; isLoading = false
      logger.error("Setup failed: \(error.localizedDescription)")
    }
  }

  func setActive(_ value: Bool) {
    active = value
    generation += 1
    link?.isPaused = !value || error != nil
    if value, link != nil, error == nil { player.play() } else { player.pause() }
  }

  private func setLoadingMessage(_ message: String, epoch: Int) {
    guard epoch == lifetime else { return }
    loadingMessage = message
  }

  func stop() {
    generation += 1; lifetime += 1
    loadingEpoch = nil
    player.pause()
    player.currentItem?.cancelPendingSeeks()
    player.replaceCurrentItem(with: nil)
    output = nil
    link?.invalidate(); link = nil
    seeking = false; lastItemTime = .invalid
  }

  @objc private func tick() {
    guard active, error == nil, !inFlight, !seeking, let output else { return }
    if let item = player.currentItem, item.duration.isNumeric, item.currentTime() >= item.duration {
      seeking = true
      generation += 1
      let epoch = lifetime
      Task {
        await player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        guard epoch == lifetime else { return }
        seeking = false; lastItemTime = .invalid
        if active, link != nil, error == nil { player.play() }
      }
      return
    }
    let time = output.itemTime(forHostTime: CACurrentMediaTime())
    guard time != lastItemTime, output.hasNewPixelBuffer(forItemTime: time),
          let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) else { return }
    let input = CIImage(cvPixelBuffer: buffer).transformed(by: transform)
    guard let image = context.createCGImage(input, from: input.extent) else { return }
    lastItemTime = time; inFlight = true
    let epoch = generation, started = CACurrentMediaTime()
    Task {
      defer { inFlight = false }
      do {
        let result = try await processor.process(image, kind: kind)
        guard epoch == generation, active else { return }
        presentation = FrameRenderer.render(result, kind: kind)
        processedFrames += 1
        if processedFrames == 30, ProcessInfo.processInfo.arguments.contains("--capture-preview") {
          try presentation?.pngData()?.write(to: URL.documentsDirectory.appendingPathComponent("preview.png"),
                                             options: .atomic)
        }
        if processedFrames == 1 || processedFrames.isMultiple(of: 30) {
          let milliseconds = (CACurrentMediaTime() - started) * 1000
          logger.info("\(self.kind.rawValue): frame \(self.processedFrames), boxes \(result.detections.count)")
          logger.info("Processing and presentation ms: \(milliseconds)")
          writeRuntimeStatus(result: result, milliseconds: milliseconds)
        }
      } catch {
        guard epoch == generation else { return }
        self.error = error.localizedDescription; presentation = nil; player.pause()
        link?.isPaused = true
        logger.error("Inference failed: \(error.localizedDescription)")
      }
    }
  }

  private func writeRuntimeStatus(result: ModelResult, milliseconds: Double) {
    let report = """
      demo=\(kind.rawValue)
      modelNetworkAllowed=\(!ProcessInfo.processInfo.arguments.contains("--offline-models"))
      processedFrames=\(processedFrames)
      objects=\(result.detections.count)
      hasProcessedImage=\(result.processed != nil)
      semanticClasses=\(result.regions.map(\.name).joined(separator: ", "))
      bestTextMatch=\(result.matches.max(by: { $0.similarity < $1.similarity })?.text ?? "")
      textScores=\(result.matches.map { "\($0.text): \($0.similarity)" }.joined(separator: "; "))
      processingAndPresentationMS=\(milliseconds)
      timestamp=\(Date().ISO8601Format())
      """
    do {
      try report.write(to: URL.documentsDirectory.appendingPathComponent("runtime-status.txt"),
                       atomically: true, encoding: .utf8)
    } catch { logger.error("Could not save runtime status: \(error.localizedDescription)") }
  }
}
