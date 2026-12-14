import CoreImage
import CoreML
import Vision

struct Detection: Sendable {
  var bounds: CGRect
  var label: String
  var corners: [CGPoint] = []
}

struct Segment: Sendable {
  var start: CGPoint
  var end: CGPoint
}

struct Analysis: Sendable {
  var detections: [Detection] = []
  var segments: [Segment] = []
  var personOverlay: CGImage?

  var hasVisibleResults: Bool {
    !detections.isEmpty || !segments.isEmpty || personOverlay != nil
  }
}

/// Owns all Vision state. Only immutable CGImages cross the actor boundary.
actor VisionProcessor {
  private let context = CIContext()
  private var personRequest = VNGeneratePersonSegmentationRequest()

  func reset() {
    personRequest = VNGeneratePersonSegmentationRequest()
    personRequest.qualityLevel = .balanced
  }

  func analyze(_ image: CGImage, kind: DemoKind) throws -> Analysis {
    let handler = VNImageRequestHandler(cgImage: image, orientation: .up)
    switch kind {
    case .ocr:
      let request = VNRecognizeTextRequest()
      request.recognitionLevel = .fast
      request.recognitionLanguages = ["en-US"]
      try configure(request)
      try handler.perform([request])
      return Analysis(
        detections: (request.results ?? []).compactMap { observation in
          guard let text = observation.topCandidates(1).first, text.confidence >= 0.4 else {
            return nil
          }
          return Detection(bounds: observation.boundingBox, label: text.string)
        })
    case .codes:
      let request = VNDetectBarcodesRequest()
      request.symbologies = [.qr]
      #if targetEnvironment(simulator)
        // The tested Simulator cannot create the inference context for revisions 2–4.
        // Revision 1 uses Vision's legacy decoder and supports this QR demonstration.
        request.revision = 1
      #endif
      try handler.perform([request])
      return Analysis(
        detections: (request.results ?? []).map {
          Detection(
            bounds: $0.boundingBox, label: $0.payloadStringValue ?? "Undecoded code",
            corners: [$0.topLeft, $0.topRight, $0.bottomRight, $0.bottomLeft])
        })
    case .pose:
      return try detectPose(handler: handler)
    case .segmentation:
      return try segmentPerson(image, handler: handler)
    }
  }

  private func detectPose(handler: VNImageRequestHandler) throws -> Analysis {
    let request = VNDetectHumanBodyPoseRequest()
    try configure(request)
    try handler.perform([request])
    let links: [(VNHumanBodyPoseObservation.JointName, VNHumanBodyPoseObservation.JointName)] = [
      (.nose, .neck), (.neck, .leftShoulder), (.neck, .rightShoulder),
      (.leftShoulder, .leftElbow), (.leftElbow, .leftWrist),
      (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist),
      (.neck, .root), (.root, .leftHip), (.root, .rightHip),
      (.leftHip, .leftKnee), (.leftKnee, .leftAnkle),
      (.rightHip, .rightKnee), (.rightKnee, .rightAnkle)
    ]
    var lines: [Segment] = []
    for body in request.results ?? [] {
      let points = try body.recognizedPoints(.all)
      for (from, destination) in links {
        guard let start = points[from], let end = points[destination],
          start.confidence > 0.3, end.confidence > 0.3
        else { continue }
        lines.append(Segment(start: start.location, end: end.location))
      }
    }
    return Analysis(segments: lines)
  }

  private func segmentPerson(_ image: CGImage, handler: VNImageRequestHandler) throws -> Analysis {
    personRequest.outputPixelFormat = kCVPixelFormatType_OneComponent8
    personRequest.qualityLevel = .balanced
    try configure(personRequest)
    try handler.perform([personRequest])
    guard let mask = personRequest.results?.first?.pixelBuffer else { return Analysis() }
    guard Self.containsForeground(mask) else { return Analysis() }
    let extent = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    let overlay = PersonOverlay.image(mask: CIImage(cvPixelBuffer: mask), extent: extent)
    return Analysis(personOverlay: context.createCGImage(overlay, from: extent))
  }

  private static func containsForeground(_ mask: CVPixelBuffer) -> Bool {
    guard CVPixelBufferLockBaseAddress(mask, .readOnly) == kCVReturnSuccess else { return false }
    defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
    guard let address = CVPixelBufferGetBaseAddress(mask) else { return false }
    let bytes = address.assumingMemoryBound(to: UInt8.self)
    let stride = CVPixelBufferGetBytesPerRow(mask)
    for row in 0..<CVPixelBufferGetHeight(mask) {
      for column in 0..<CVPixelBufferGetWidth(mask) where bytes[row * stride + column] > 127 {
        return true
      }
    }
    return false
  }

  private func configure(_ request: VNRequest) throws {
    #if targetEnvironment(simulator)
      if let cpu = MLComputeDevice.allComputeDevices.first(where: {
        if case .cpu = $0 { true } else { false }
      }) {
        request.setComputeDevice(cpu, for: .main)
      }
    #endif
  }
}

enum PersonOverlay {
  /// White mask pixels receive the tint; black pixels remain fully transparent.
  static func image(mask matte: CIImage, extent: CGRect) -> CIImage {
    let scaled = matte.transformed(
      by: CGAffineTransform(
        scaleX: extent.width / matte.extent.width,
        y: extent.height / matte.extent.height))
    let tint = CIImage(color: CIColor(red: 0.65, green: 0.2, blue: 1, alpha: 0.45))
      .cropped(to: extent)
    let transparent = CIImage(color: .clear).cropped(to: extent)
    return tint.applyingFilter(
      "CIBlendWithMask",
      parameters: [
        kCIInputBackgroundImageKey: transparent, kCIInputMaskImageKey: scaled
      ])
  }
}
