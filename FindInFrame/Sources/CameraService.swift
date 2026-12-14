import AVFoundation
import CoreImage
import Foundation
import Synchronization

struct CameraFrame: Sendable {
  let image: CGImage
  let capturedAt: Date
}

enum CameraEvent: Sendable { case interrupted, resumed, failed }

protocol CameraProviding: Sendable {
  func setEventHandler(_ handler: @escaping @Sendable (CameraEvent) -> Void)
  func start() async throws
  func stop() async
  func frame() async throws -> CameraFrame
}

/// Session configuration, photo requests, and image rendering belong exclusively to `queue`.
/// The session is exposed only for attaching AVCaptureVideoPreviewLayer on the main actor.
final class CameraService: NSObject, CameraProviding,
  @unchecked Sendable
{
  let session = AVCaptureSession()
  private let queue = DispatchQueue(
    label: "com.nicholasarner.findinframe.camera", qos: .userInitiated)
  private let context = CIContext(options: [.cacheIntermediates: false])
  private let photoOutput = AVCapturePhotoOutput()
  private var photoDelegate: PhotoDelegate?
  private var pendingPhoto: CheckedContinuation<CameraFrame, Error>?
  private var pendingID: UUID?
  private var observers: [NSObjectProtocol] = []
  private var eventHandler: (@Sendable (CameraEvent) -> Void)?
  private var wantsRunning = false
  private var configured = false
  private var previewAspectRatio: CGFloat = 9.0 / 19.5

  override init() {
    super.init()
    for name in [AVCaptureSession.wasInterruptedNotification,
                 AVCaptureSession.interruptionEndedNotification,
                 AVCaptureSession.runtimeErrorNotification] {
      observers.append(NotificationCenter.default.addObserver(
        forName: name, object: session, queue: nil
      ) { [weak self] notification in
        let name = notification.name
        self?.queue.async { [weak self] in self?.handleNotification(name) }
      })
    }
  }

  deinit {
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
  }

  func setEventHandler(_ handler: @escaping @Sendable (CameraEvent) -> Void) {
    queue.async { self.eventHandler = handler }
  }

  private func handleNotification(_ name: Notification.Name) {
    if name == AVCaptureSession.interruptionEndedNotification {
      guard wantsRunning else { return }
      if !session.isRunning { session.startRunning() }
      eventHandler?(session.isRunning ? .resumed : .failed)
    } else {
      finishPhoto(.failure(CameraError.unavailable))
      eventHandler?(name == AVCaptureSession.wasInterruptedNotification ? .interrupted : .failed)
    }
  }

  private func finishPhoto(_ result: Result<CameraFrame, Error>) {
    let continuation = pendingPhoto
    pendingPhoto = nil
    pendingID = nil
    photoDelegate = nil
    continuation?.resume(with: result)
  }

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
    try Task.checkCancellation()
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        queue.async {
          do {
            self.wantsRunning = true
            if !self.configured { try self.configure() }
            if !self.session.isRunning { self.session.startRunning() }
            guard self.session.isRunning else { throw CameraError.unavailable }
            continuation.resume()
          } catch { continuation.resume(throwing: error) }
        }
      }
    }

    private func configure() throws {
      guard
        let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
      else { throw CameraError.unavailable }
      let input = try AVCaptureDeviceInput(device: camera)
      session.beginConfiguration()
      defer { session.commitConfiguration() }
      session.sessionPreset = .photo
      guard session.canAddInput(input) else { throw CameraError.unavailable }
      session.addInput(input)
      guard session.canAddOutput(photoOutput) else {
        session.removeInput(input)
        throw CameraError.unavailable
      }
      session.addOutput(photoOutput)
      if let connection = photoOutput.connection(with: .video),
        connection.isVideoRotationAngleSupported(90)
      {
        connection.videoRotationAngle = 90
      }
      // Prefer a 12 MP still over a 48 MP capture to bound memory and shutter latency.
      let dimensions = camera.activeFormat.supportedMaxPhotoDimensions.sorted {
        Int64($0.width) * Int64($0.height) < Int64($1.width) * Int64($1.height)
      }
      if let chosen = dimensions.last(where: { Int64($0.width) * Int64($0.height) <= 13_000_000 })
        ?? dimensions.first
      {
        photoOutput.maxPhotoDimensions = chosen
      }
      photoOutput.maxPhotoQualityPrioritization = .quality
      configured = true
    }

    func stop() async {
      await withCheckedContinuation { continuation in
        queue.async {
          self.wantsRunning = false
          self.finishPhoto(.failure(CancellationError()))
          if self.session.isRunning { self.session.stopRunning() }
          continuation.resume()
        }
      }
    }

    func frame() async throws -> CameraFrame {
      let id = UUID()
      let cancelled = Mutex(false)
      return try await withTaskCancellationHandler {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
        // Keep the service alive while scheduling capture; callbacks and timeout stay weak.
        queue.async { [self] in
          guard !cancelled.withLock({ $0 }) else {
            continuation.resume(throwing: CancellationError())
            return
          }
          guard self.session.isRunning, self.photoDelegate == nil else {
            continuation.resume(throwing: CameraError.noFrame)
            return
          }
          self.pendingPhoto = continuation
          self.pendingID = id
          let ratio = self.previewAspectRatio
          let settings = AVCapturePhotoSettings()
          settings.maxPhotoDimensions = self.photoOutput.maxPhotoDimensions
          settings.photoQualityPrioritization = .quality
          settings.flashMode = .off
          let delegate = PhotoDelegate { [weak self] result in
            guard let self else { return }
            self.queue.async {
              guard self.pendingID == id else { return }
              do {
                let data = try result.get()
                guard let image = CIImage(data: data, options: [.applyOrientationProperty: true])
                else {
                  throw CameraError.noFrame
                }
                // Orient first, then match the portrait preview's centered aspect-fill crop.
                let extent = image.extent
                let width = min(extent.width, extent.height * ratio)
                let height = min(extent.height, extent.width / ratio)
                let crop = CGRect(
                  x: extent.midX - width / 2, y: extent.midY - height / 2,
                  width: width, height: height
                ).integral.intersection(extent)
                guard let rendered = self.context.createCGImage(image, from: crop) else {
                  throw CameraError.noFrame
                }
                self.finishPhoto(.success(CameraFrame(image: rendered, capturedAt: Date())))
              } catch { self.finishPhoto(.failure(error)) }
            }
          }
          self.photoDelegate = delegate
          self.photoOutput.capturePhoto(with: settings, delegate: delegate)
          self.queue.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, self.pendingID == id else { return }
            self.finishPhoto(.failure(CameraError.noFrame))
          }
        }
      }
    } onCancel: {
      cancelled.withLock { $0 = true }
      self.queue.async {
        guard self.pendingID == id else { return }
        self.finishPhoto(.failure(CancellationError()))
      }
    }
  }
}

/// AVFoundation serializes callbacks for each photo request; finish resumes exactly once.
private final class PhotoDelegate: NSObject, AVCapturePhotoCaptureDelegate {
  private let completion: @Sendable (Result<Data, Error>) -> Void
  private var result: Result<Data, Error> = .failure(CameraError.noFrame)

  init(completion: @escaping @Sendable (Result<Data, Error>) -> Void) {
    self.completion = completion
  }

  func photoOutput(
    _ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto,
    error: Error?
  ) {
    if let error {
      result = .failure(error)
    } else if let data = photo.fileDataRepresentation() {
      result = .success(data)
    }
  }

  func photoOutput(
    _ output: AVCapturePhotoOutput,
    didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
    error: Error?
  ) {
    completion(error.map { .failure($0) } ?? result)
  }
}

enum CameraError: LocalizedError {
  case permission, unavailable, noFrame
  var errorDescription: String? {
    switch self {
    case .permission: "Camera access is off. Enable it in Settings, then try again."
    case .unavailable:
      "The camera is unavailable. Run this demo on an iPhone and close other camera apps."
    case .noFrame: "Waiting for a fresh camera frame. Keep the app open and try again."
    }
  }
}
