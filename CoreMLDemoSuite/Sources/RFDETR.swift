import Accelerate
import CoreGraphics
import CoreML

/// Roboflow's native FP16 export uses float32 tensors at the app boundary.
struct RFDETR {
  private let model: MLModel
  private let labels: [Int: String]
  private let input: MLMultiArray
  private let rgb: CGContext
  static let side = 384

  init(model: MLModel, metadataURL: URL) throws {
    struct Export: Decodable {
      struct Metadata: Decodable { let class_id_to_name: [Int: String] }
      let metadata: Metadata
    }
    let export = try JSONDecoder().decode(Export.self, from: Data(contentsOf: metadataURL))
    labels = export.metadata.class_id_to_name
    self.model = model
    guard model.modelDescription.inputDescriptionsByName["tensors"]?.multiArrayConstraint?.shape
            == [1, 3, 384, 384], labels.count == 80,
          let bitmap = CGContext(data: nil, width: Self.side, height: Self.side,
            bitsPerComponent: 8, bytesPerRow: Self.side * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
    else { throw DemoError.invalidOutput("Expected RF-DETR Nano and COCO labels") }
    bitmap.interpolationQuality = .low
    rgb = bitmap
    input = try MLMultiArray(shape: [1, 3, 384, 384], dataType: .float32)
  }

  // Reuse the bitmap and contiguous NCHW input on the serial ModelProcessor actor.
  func predict(_ frame: CGImage) throws -> [Detection] {
    rgb.draw(frame, in: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
    guard let pixels = rgb.data?.assumingMemoryBound(to: UInt8.self) else {
      throw DemoError.invalidOutput("RF-DETR RGB pixels")
    }
    let plane = Self.side * Self.side
    let means: [Float] = [0.485, 0.456, 0.406], deviations: [Float] = [0.229, 0.224, 0.225]
    input.withUnsafeMutableBytes { raw, _ in
      let tensor = raw.bindMemory(to: Float.self).baseAddress!
      for channel in 0..<3 {
        let output = tensor + channel * plane
        var scale = 1 / (255 * deviations[channel]), bias = -means[channel] / deviations[channel]
        vDSP_vfltu8(pixels + channel, 4, output, 1, vDSP_Length(plane))
        vDSP_vsmsa(output, 1, &scale, &bias, output, 1, vDSP_Length(plane))
      }
    }
    let features = try MLDictionaryFeatureProvider(dictionary: ["tensors": input])
    let prediction = try model.prediction(from: features)
    // The exporter derives names from graph operations. Identify outputs by shape.
    let arrays = prediction.featureNames.compactMap { prediction.featureValue(for: $0)?.multiArrayValue }
    guard let boxes = arrays.first(where: { $0.shape == [1, 300, 4] }),
          let logits = arrays.first(where: { $0.shape == [1, 300, 91] }) else {
      throw DemoError.invalidOutput("RF-DETR boxes or logits missing")
    }
    return try Self.decode(boxes: boxes, logits: logits, labels: labels)
  }

  static func decode(boxes: MLMultiArray, logits: MLMultiArray, labels: [Int: String],
                     threshold: Float = 0.60) throws -> [Detection] {
    guard boxes.dataType == .float32, logits.dataType == .float32,
          boxes.shape == [1, 300, 4], logits.shape == [1, 300, 91] else {
      throw DemoError.invalidOutput("Unexpected RF-DETR output shape or type")
    }
    var detections: [Detection] = []
    let cutoff = log(threshold / (1 - threshold))
    let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
    boxes.withUnsafeBytes { boxBytes in
      let b = boxBytes.bindMemory(to: Float.self)
      let bs = boxes.strides.map(\.intValue)
      logits.withUnsafeBytes { logitBytes in
        let scores = logitBytes.bindMemory(to: Float.self)
        let ls = logits.strides.map(\.intValue)
        for q in 0..<300 {
          for id in 1...90 {
            let logit = scores[q * ls[1] + id * ls[2]]
            guard logit.isFinite, logit > cutoff, let label = labels[id] else { continue }
            let i = q * bs[1]
            let cx = CGFloat(b[i]), cy = CGFloat(b[i + bs[2]])
            let w = CGFloat(b[i + 2 * bs[2]]), h = CGFloat(b[i + 3 * bs[2]])
            guard cx.isFinite, cy.isFinite, w.isFinite, h.isFinite, w > 0, h > 0 else { continue }
            // Flip the top-left origin to match FrameGeometry's Vision convention.
            let rect = CGRect(x: cx - w / 2, y: 1 - cy - h / 2, width: w, height: h).intersection(unit)
            guard !rect.isEmpty else { continue }
            detections.append(Detection(bounds: rect, label: label, confidence: 1 / (1 + exp(-logit))))
          }
        }
      }
    }
    return Array(detections.sorted { $0.confidence > $1.confidence }.prefix(300))
  }
}
