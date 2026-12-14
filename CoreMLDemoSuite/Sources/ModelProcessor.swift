import CoreML
import CoreImage
import Vision

struct Detection: Sendable {
  let bounds: CGRect
  let label: String
  let confidence: Float
}

struct ModelResult: Sendable {
  let source: CGImage
  let processed: CGImage?
  let baseline: CGImage?
  let detections: [Detection]
  var regions: [SemanticRegion] = []
  var matches: [TextMatch] = []
}

/// Owns all model state off the main actor; only one request is submitted at a time.
actor ModelProcessor {
  private var model: MLModel?
  private var rfDETR: RFDETR?
  private var detector: VNCoreMLModel?
  private var semanticLabels: [String] = []
  private var textEmbeddings: [[Float]] = []
  private let context = CIContext(options: [.cacheIntermediates: false])

  func load(kind: DemoKind, directory: URL? = nil, modelURL: URL? = nil,
            rfMetadata: URL? = nil) throws {
    let url = modelURL ?? directory?.appendingPathComponent(kind.modelName + ".mlmodelc")
      ?? Bundle.main.url(forResource: kind.modelName, withExtension: "mlmodelc")
    guard let url, FileManager.default.fileExists(atPath: url.path) else {
      throw DemoError.missing(kind.modelName)
    }
    let configuration = MLModelConfiguration()
    #if targetEnvironment(simulator)
      configuration.computeUnits = .cpuOnly
    #else
      configuration.computeUnits = .all
    #endif
    let loaded = try MLModel(contentsOf: url, configuration: configuration)
    model = loaded
    rfDETR = try rfMetadata.map { try RFDETR(model: loaded, metadataURL: $0) }
    detector = kind == .detection && rfDETR == nil ? try VNCoreMLModel(for: loaded) : nil
    if kind == .segmentation {
      let metadata = loaded.modelDescription.metadata[.creatorDefinedKey] as? [String: String]
      guard let json = metadata?["com.apple.coreml.model.preview.params"]?.data(using: .utf8),
            let labels = try JSONSerialization.jsonObject(with: json) as? [String: [String]],
            let names = labels["labels"], !names.isEmpty else {
        throw DemoError.invalidOutput("Missing DETR class names")
      }
      semanticLabels = names
    }
  }

  func loadTextEncoder(at url: URL) throws {
    let configuration = MLModelConfiguration(); configuration.computeUnits = .all
    let encoder = try MLModel(contentsOf: url, configuration: configuration)
    textEmbeddings = try MatchingPrompts.all.map { prompt in
      let tokens = try MLMultiArray(shape: [1, 77], dataType: .int32)
      for i in 0..<77 { tokens[i] = NSNumber(value: i < prompt.tokens.count ? prompt.tokens[i] : 0) }
      let prediction = try encoder.prediction(from: MLDictionaryFeatureProvider(dictionary: ["input_ids": tokens]))
      guard let output = prediction.featureValue(for: "embedding")?.multiArrayValue else {
        throw DemoError.invalidOutput("CLIP text embedding missing")
      }
      return try EmbeddingMath.normalized((0..<output.count).map { output[$0].floatValue })
    }
    // The text encoder can be released after preparing the three fixed descriptions.
  }

  func process(_ source: CGImage, kind: DemoKind) throws -> ModelResult {
    guard let model else { throw DemoError.missing(kind.modelName) }
    // Crop to the exact presentation aspect BEFORE inference so results cannot drift.
    let portrait = try portraitFrame(source)
    if let rfDETR {
      return ModelResult(source: portrait, processed: nil, baseline: nil, detections: try rfDETR.predict(portrait))
    }
    if let detector {
      let request = VNCoreMLRequest(model: detector)
      request.imageCropAndScaleOption = .scaleFit
      try VNImageRequestHandler(cgImage: portrait, orientation: .up).perform([request])
      guard let observations = request.results as? [VNRecognizedObjectObservation] else {
        throw DemoError.invalidOutput("Expected object observations")
      }
      let detections = observations.compactMap { observation -> Detection? in
        guard let label = observation.labels.first, label.confidence >= 0.4 else { return nil }
        return Detection(bounds: observation.boundingBox, label: label.identifier,
                         confidence: label.confidence)
      }
      return ModelResult(source: portrait, processed: nil, baseline: nil, detections: detections)
    }
    if kind == .superResolution { return try superResolve(portrait, model: model) }
    if kind == .segmentation { return try segment(portrait, model: model) }
    if kind == .matching { return try match(portrait, model: model) }
    guard let constraint = model.modelDescription.inputDescriptionsByName["image"]?.imageConstraint else {
      throw DemoError.invalidOutput("Expected image input")
    }
    let input = try resized(portrait, width: constraint.pixelsWide, height: constraint.pixelsHigh)
    let feature = try MLFeatureValue(cgImage: input, constraint: constraint)
    let prediction = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": feature]))
    let outputName = kind == .depth ? "depth" : "enhanced"
    guard let buffer = prediction.featureValue(for: outputName)?.imageBufferValue else {
      throw DemoError.invalidOutput("Expected \(outputName) image")
    }
    let processed: CGImage
    if kind == .depth {
      processed = try depthImage(buffer)
    } else {
      let output = CIImage(cvPixelBuffer: buffer)
      guard let image = context.createCGImage(output, from: output.extent) else {
        throw DemoError.invalidOutput("Could not render enhanced image")
      }
      processed = image
    }
    return ModelResult(source: portrait, processed: processed,
                       baseline: kind == .superResolution ? input : nil, detections: [])
  }

  private func portraitFrame(_ source: CGImage) throws -> CGImage {
    let image = CIImage(cgImage: source)
    let crop = FrameGeometry.centerCrop(image.extent, aspect: 9.0 / 16)
    guard let result = context.createCGImage(image, from: crop) else {
      throw DemoError.invalidOutput("Portrait crop")
    }
    return result
  }

  private func segment(_ portrait: CGImage, model: MLModel) throws -> ModelResult {
    guard let constraint = model.modelDescription.inputDescriptionsByName["image"]?.imageConstraint,
          constraint.pixelsWide == 448, constraint.pixelsHigh == 448 else {
      throw DemoError.invalidOutput("Expected 448-square DETR image")
    }
    let small = try resized(portrait, width: 252, height: 448)
    let canvas = CGRect(x: 0, y: 0, width: 448, height: 448)
    let padded = CIImage(cgImage: small).transformed(by: CGAffineTransform(translationX: 98, y: 0))
      .composited(over: CIImage(color: .black).cropped(to: canvas))
    guard let input = context.createCGImage(padded, from: canvas) else {
      throw DemoError.invalidOutput("DETR letterbox")
    }
    let feature = try MLFeatureValue(cgImage: input, constraint: constraint)
    let prediction = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": feature]))
    guard let output = prediction.featureValue(for: "semanticPredictions")?.multiArrayValue,
          output.shape.map(\.intValue) == [448, 448], output.dataType == .int32 else {
      throw DemoError.invalidOutput("Expected 448×448 integer semantic labels")
    }
    let pointer = output.dataPointer.assumingMemoryBound(to: Int32.self)
    let rowStride = output.strides[0].intValue, columnStride = output.strides[1].intValue
    var classes = [Int](); classes.reserveCapacity(252 * 448)
    for y in 0..<448 {
      for x in 98..<350 { classes.append(Int(pointer[y * rowStride + x * columnStride])) }
    }
    let mask = try SemanticMask.make(classes: classes, width: 252, height: 448, labels: semanticLabels)
    return ModelResult(source: portrait, processed: mask.image, baseline: nil, detections: [],
                       regions: mask.regions)
  }

  private func match(_ portrait: CGImage, model: MLModel) throws -> ModelResult {
    guard textEmbeddings.count == MatchingPrompts.all.count,
          let constraint = model.modelDescription.inputDescriptionsByName["image"]?.imageConstraint else {
      throw DemoError.invalidOutput("CLIP encoders not ready")
    }
    // CLIP uses a center-square crop. This conversion embeds pixel normalization.
    let square = FrameGeometry.centerCrop(CGRect(x: 0, y: 0, width: portrait.width, height: portrait.height), aspect: 1)
    guard let crop = portrait.cropping(to: square) else { throw DemoError.invalidOutput("CLIP crop") }
    let input = try resized(crop, width: constraint.pixelsWide, height: constraint.pixelsHigh)
    let feature = try MLFeatureValue(cgImage: input, constraint: constraint)
    let prediction = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["image": feature]))
    guard let output = prediction.featureValue(for: "embedding")?.multiArrayValue else {
      throw DemoError.invalidOutput("CLIP image embedding missing")
    }
    let vector = try EmbeddingMath.normalized((0..<output.count).map { output[$0].floatValue })
    let matches = try zip(MatchingPrompts.all, textEmbeddings).map { prompt, embedding in
      TextMatch(text: prompt.text, similarity: try EmbeddingMath.dot(vector, embedding))
    }
    return ModelResult(source: portrait, processed: nil, baseline: nil, detections: [], matches: matches)
  }

  private func superResolve(_ portrait: CGImage, model: MLModel) throws -> ModelResult {
    guard let constraint = model.modelDescription.inputDescriptionsByName["input_image"]?.imageConstraint else {
      throw DemoError.invalidOutput("Expected PiperSR input_image")
    }
    // Preserve portrait geometry in the square model using side padding, not stretching.
    let baseline = try resized(portrait, width: 144, height: 256)
    let square = CGRect(x: 0, y: 0, width: 256, height: 256)
    let foreground = CIImage(cgImage: baseline).transformed(by: CGAffineTransform(translationX: 56, y: 0))
    let padded = foreground.composited(over: CIImage(color: .black).cropped(to: square))
    guard let image = context.createCGImage(padded, from: square) else {
      throw DemoError.invalidOutput("Super-resolution padding")
    }
    let feature = try MLFeatureValue(cgImage: image, constraint: constraint)
    let output = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["input_image": feature]))
    guard let buffer = output.featureValue(for: "output_image")?.imageBufferValue,
          CVPixelBufferGetWidth(buffer) == 512, CVPixelBufferGetHeight(buffer) == 512 else {
      throw DemoError.invalidOutput("Expected 512×512 PiperSR output_image")
    }
    guard let result = context.createCGImage(CIImage(cvPixelBuffer: buffer),
                                             from: CGRect(x: 112, y: 0, width: 288, height: 512)) else {
      throw DemoError.invalidOutput("Super-resolution output crop")
    }
    return ModelResult(source: portrait, processed: result, baseline: baseline, detections: [])
  }

  private func resized(_ source: CGImage, width: Int, height: Int) throws -> CGImage {
    let scaleX = CGFloat(width) / CGFloat(source.width)
    let scaleY = CGFloat(height) / CGFloat(source.height)
    let transform = CGAffineTransform(scaleX: scaleX, y: scaleY)
    let image = CIImage(cgImage: source).transformed(by: transform)
    guard let result = context.createCGImage(image, from: CGRect(x: 0, y: 0, width: width, height: height)) else {
      throw DemoError.invalidOutput("Input resize")
    }
    return result
  }

  private func depthImage(_ buffer: CVPixelBuffer) throws -> CGImage {
    guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent16Half else {
      throw DemoError.invalidOutput("Expected float16 depth")
    }
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let address = CVPixelBufferGetBaseAddress(buffer) else {
      throw DemoError.invalidOutput("Empty depth buffer")
    }
    let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
    let stride = CVPixelBufferGetBytesPerRow(buffer) / MemoryLayout<Float16>.stride
    let input = address.assumingMemoryBound(to: Float16.self)
    var values = [Float](); values.reserveCapacity(width * height)
    for row in 0..<height {
      for column in 0..<width { values.append(Float(input[row * stride + column])) }
    }
    let bytes = try DepthPalette.rgba(values)
    guard let provider = CGDataProvider(data: Data(bytes) as CFData),
          let image = CGImage(width: width, height: height, bitsPerComponent: 8,
                              bitsPerPixel: 32, bytesPerRow: width * 4,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                              provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
      throw DemoError.invalidOutput("Depth color map")
    }
    return image
  }
}

enum FrameGeometry {
  static func centerCrop(_ rect: CGRect, aspect: CGFloat) -> CGRect {
    let width = min(rect.width, rect.height * aspect)
    let height = width / aspect
    return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
  }

  static func displayBox(_ normalized: CGRect, size: CGSize) -> CGRect {
    CGRect(x: normalized.minX * size.width, y: (1 - normalized.maxY) * size.height,
           width: normalized.width * size.width, height: normalized.height * size.height)
  }
}

enum DepthPalette {
  /// Relative depth only: each frame is normalized independently, never meters.
  static func rgba(_ values: [Float]) throws -> [UInt8] {
    guard !values.isEmpty, values.allSatisfy(\.isFinite),
          let low = values.min(), let high = values.max(), high - low > 0.00001 else {
      throw DemoError.invalidOutput("Depth is flat or non-finite")
    }
    return values.flatMap { value -> [UInt8] in
      let amount = max(0, min(1, (value - low) / (high - low)))
      // Far: deep blue. Near: warm yellow. No claim of metric distance.
      return [UInt8(255 * amount), UInt8(220 * amount), UInt8(200 * (1 - amount)), 255]
    }
  }
}
