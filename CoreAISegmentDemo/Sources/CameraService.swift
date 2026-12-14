import AVFoundation
import CoreImage
import Foundation

struct CameraFrame: Sendable {
  let image: CGImage
  let capturedAt: Date
}

protocol CameraProviding: Sendable {
  func start() async throws
  func stop() async
  func frame() async throws -> CameraFrame
}

/// Session configuration, sample buffers, and image rendering belong exclusively to `queue`.
/// The session is exposed only for attaching AVCaptureVideoPreviewLayer on the main actor.
final class CameraService: NSObject, CameraProviding, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
  let session = AVCaptureSession()
  private let queue = DispatchQueue(label: "com.nicholasarner.coreaisegment.camera", qos: .userInitiated)
  private let context = CIContext(options: [.cacheIntermediates: false])
  private var latestBuffer: CVPixelBuffer?
  private var capturedAt: Date?
  private var configured = false
  private var previewAspectRatio: CGFloat = 9.0 / 19.5

  func setPreviewAspectRatio(_ ratio: CGFloat) {
    guard ratio.isFinite, ratio > 0 else { return }
    queue.async { self.previewAspectRatio = ratio }
  }

  func start() async throws {
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .notDetermined:
      guard await AVCaptureDevice.requestAccess(for: .video) else { throw CameraError.permission }
    case .authorized: break
    default: throw CameraError.permission
    }
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      queue.async {
        do {
          if !self.configured { try self.configure() }
          if !self.session.isRunning { self.session.startRunning() }
          guard self.session.isRunning else { throw CameraError.unavailable }
          continuation.resume()
        } catch { continuation.resume(throwing: error) }
      }
    }
  }

  private func configure() throws {
    guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
    else { throw CameraError.unavailable }
    let input = try AVCaptureDeviceInput(device: camera)
    let output = AVCaptureVideoDataOutput()
    output.alwaysDiscardsLateVideoFrames = true
    output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    output.setSampleBufferDelegate(self, queue: queue)
    session.beginConfiguration()
    defer { session.commitConfiguration() }
    session.sessionPreset = .vga640x480
    guard session.canAddInput(input) else { throw CameraError.unavailable }
    session.addInput(input)
    guard session.canAddOutput(output) else {
      session.removeInput(input)
      throw CameraError.unavailable
    }
    session.addOutput(output)
    if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
      connection.videoRotationAngle = 90
    }
    configured = true
  }

  func stop() async {
    await withCheckedContinuation { continuation in
      queue.async {
        if self.session.isRunning { self.session.stopRunning() }
        self.latestBuffer = nil
        self.capturedAt = nil
        continuation.resume()
      }
    }
  }

  func frame() async throws -> CameraFrame {
    try await withCheckedThrowingContinuation { continuation in
      queue.async {
        guard self.session.isRunning, let buffer = self.latestBuffer,
          let date = self.capturedAt, Date().timeIntervalSince(date) < 1
        else {
          continuation.resume(throwing: CameraError.noFrame)
          return
        }
        let image = CIImage(cvPixelBuffer: buffer)
        // Match the centered aspect-fill crop shown by the full-screen preview.
        let extent = image.extent
        let width = min(extent.width, extent.height * self.previewAspectRatio)
        let height = min(extent.height, extent.width / self.previewAspectRatio)
        let crop = CGRect(x: extent.midX - width / 2, y: extent.midY - height / 2,
          width: width, height: height)
        guard let rendered = self.context.createCGImage(image, from: crop) else {
          continuation.resume(throwing: CameraError.noFrame)
          return
        }
        continuation.resume(returning: CameraFrame(image: rendered, capturedAt: date))
      }
    }
  }

  func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection) {
    latestBuffer = CMSampleBufferGetImageBuffer(sampleBuffer)
    capturedAt = Date()
  }
}

enum CameraError: LocalizedError {
  case permission, unavailable, noFrame
  var errorDescription: String? {
    switch self {
    case .permission: "Camera access is off. Enable it in Settings, then try again."
    case .unavailable: "The camera is unavailable. Run this demo on an iPhone and close other camera apps."
    case .noFrame: "Waiting for a fresh camera frame. Keep the app open and try again."
    }
  }
}
