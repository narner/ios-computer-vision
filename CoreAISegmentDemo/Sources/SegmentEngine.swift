import CoreAI
import CoreAIImageSegmenter
import CoreAIShared
import CoreGraphics
import Foundation

/// One object SAM 3 found for a prompt.
struct FoundObject: Sendable, Identifiable {
  let id: Int
  /// The prompt this object matched.
  let label: String
  /// Bounding box normalized to the analyzed frame (0...1, top-left origin).
  let box: CGRect
  let score: Float
  let color: RGBColor
}

struct RGBColor: Sendable, Equatable {
  let r: UInt8, g: UInt8, b: UInt8
  static let palette: [RGBColor] = [
    .init(r: 94, g: 234, b: 212), .init(r: 250, g: 204, b: 21), .init(r: 244, g: 114, b: 182),
    .init(r: 96, g: 165, b: 250), .init(r: 251, g: 146, b: 60),
  ]
}

/// How many objects matched one prompt, in that prompt's color.
struct PromptCount: Sendable, Identifiable {
  var id: String { prompt }
  let prompt: String
  let count: Int
  let color: RGBColor
}

/// Where the time went for one update, in seconds.
struct StageTimes: Sendable {
  /// Preprocessing plus `image_encode`.
  var image: TimeInterval = 0
  /// `text_encode` (only for new prompts) plus one `detect` per prompt.
  var detect: TimeInterval = 0
  /// Scoring and drawing the masks.
  var draw: TimeInterval = 0
}

struct SegmentationResult: Sendable {
  let prompts: [String]
  let counts: [PromptCount]
  let frame: CameraFrame
  /// Translucent colored masks covering the whole analyzed frame; nil when nothing was found.
  let overlay: CGImage?
  let objects: [FoundObject]
  let elapsed: TimeInterval
  var stages = StageTimes()
}

protocol SegmentProcessing: Sendable {
  func load() async throws
  func segment(frame: CameraFrame, prompts: [String]) async throws -> SegmentationResult
}

/// Runs SAM 3 through Apple's Core AI framework, using Apple's iOS "lite" export
/// (336 px, palettized encoders) from apple/coreai-models, bundled at build time by
/// `Scripts/prepare-model.sh`.
///
/// The export is three Core AI functions: `image_encode`, `text_encode` and `detect`.
/// This engine calls them directly so each update does the minimum work:
///
/// - `image_encode` runs once per frame, however many prompts there are.
/// - `text_encode` runs once per prompt and is cached, because prompts don't change per frame.
/// - `detect` runs once per prompt.
///
/// Decoding is done here instead of with Apple's `SegmentationPostprocessor`, which
/// upsamples every mask and the unused semantic map to full frame size on the CPU. This
/// engine scores the queries first, reads masks only for the matches it keeps, and draws
/// them into one small overlay that the GPU stretches over the preview.
actor SegmentEngine: SegmentProcessing {
  static let bundleDirectoryName = "SAM3CoreAI"
  /// SAM 3 score = sigmoid(query logit) × sigmoid(presence logit). The 336 px iOS model
  /// scores lower than full-size SAM 3, so the usual 0.4 cutoff hides real matches.
  static let minimumScore: Float = 0.25
  static let maxObjectsPerPrompt = 5
  /// Width of the mask overlay. The model's mask grid is much coarser; masks are
  /// bilinearly upsampled to this size so edges stay smooth when stretched to the screen.
  static let overlayWidth = 180
  /// Mask logit where a drawn mask is half covered, and where boxes are measured.
  /// The 336 px model is underconfident: its masks only pass the usual 0.5 probability
  /// (logit 0) at an object's core, while about 0.3 (logit -0.75) traces whole objects.
  /// Masks and boxes share this edge so a box always wraps its mask.
  static let maskEdgeLogit: Float = -0.75
  /// Two matches for the same prompt count as one object when this much of the smaller
  /// mask lies inside the larger one. The lite model often returns several near-identical
  /// queries for one object (one plant came back as five), including small masks nested
  /// inside a bigger one, which plain IoU would miss. Separate objects rarely overlap this much.
  static let duplicateOverlap: Float = 0.6

  private var model: Model?
  private var textFeatures: [String: NDArray] = [:]
  private let defaults = SegmentationParameters.default

  /// The three Core AI functions and their resolved input/output names.
  private struct Model {
    let imageEncode: InferenceFunction
    let textEncode: InferenceFunction
    let detect: InferenceFunction
    let imageDescriptor: NDArrayDescriptor
    let textDescriptor: NDArrayDescriptor
    let tokenizer: CLIPTokenizer
    let imageInput: String
    let backboneOutput: String
    let textInput: String
    let textFeaturesOutput: String
    let backboneInput: String
    let textFeaturesInput: String
    let masksOutput: String
    let boxesOutput: String
    let logitsOutput: String
    let presenceOutput: String
  }

  /// One prompt's kept matches, still in model space.
  private struct Matches {
    var indices: [Int] = []
    var scores: [Float] = []
    var boxes: [CGRect] = []
    var masks: [[Float]] = []
    var maskWidth = 0
    var maskHeight = 0
  }

  // MARK: - Loading

  func load() async throws {
    guard model == nil else { return }
    guard let url = Bundle.main.url(forResource: Self.bundleDirectoryName, withExtension: nil) else {
      throw EngineError.missingModel
    }
    let bundle = try ImageSegmentationBundle(from: url.path)
    // First launch specializes the model for this iPhone; later launches hit the cache.
    let aiModel = try await PreparedModel.prepare(at: bundle.modelURL).model
    guard let imageEncodeDescriptor = aiModel.functionDescriptor(for: GraphNames.imageEncode),
      let textEncodeDescriptor = aiModel.functionDescriptor(for: GraphNames.textEncode),
      let detectDescriptor = aiModel.functionDescriptor(for: GraphNames.detect),
      let imageEncode = try aiModel.loadFunction(named: GraphNames.imageEncode),
      let textEncode = try aiModel.loadFunction(named: GraphNames.textEncode),
      let detect = try aiModel.loadFunction(named: GraphNames.detect)
    else { throw EngineError.unexpectedModel("missing image_encode, text_encode or detect") }

    func name(_ names: [String], _ what: String, _ match: (String) -> Bool) throws -> String {
      guard let found = names.first(where: { match($0.lowercased()) }) else {
        throw EngineError.unexpectedModel("no \(what) in \(names)")
      }
      return found
    }
    let isBackbone: (String) -> Bool = { $0.contains("backbone") }
    let isTextFeatures: (String) -> Bool = { $0.contains("text_feat") || $0 == "text_features" }

    guard let imageInput = ModelIONameResolver.findImageInputName(in: imageEncodeDescriptor.inputNames),
      let boxesOutput = ModelIONameResolver.findBoxesOutputName(in: detectDescriptor.outputNames),
      let logitsOutput = ModelIONameResolver.findLogitsOutputName(in: detectDescriptor.outputNames)
    else { throw EngineError.unexpectedModel("unrecognized input or output names") }
    let textInput = try name(textEncodeDescriptor.inputNames, "text input") {
      ($0.contains("input_id") || $0.contains("token") || $0.contains("text")) && !$0.contains("feat")
    }
    guard case .ndArray(let imageDescriptor) = imageEncodeDescriptor.inputDescriptor(of: imageInput),
      case .ndArray(let textDescriptor) = textEncodeDescriptor.inputDescriptor(of: textInput)
    else { throw EngineError.unexpectedModel("encoder inputs aren't arrays") }

    model = Model(
      imageEncode: imageEncode, textEncode: textEncode, detect: detect,
      imageDescriptor: imageDescriptor, textDescriptor: textDescriptor,
      tokenizer: try CLIPTokenizer(folder: bundle.tokenizerFolder),
      imageInput: imageInput,
      backboneOutput: try name(imageEncodeDescriptor.outputNames, "backbone output", isBackbone),
      textInput: textInput,
      textFeaturesOutput: try name(textEncodeDescriptor.outputNames, "text features output", isTextFeatures),
      backboneInput: try name(detectDescriptor.inputNames, "backbone input", isBackbone),
      textFeaturesInput: try name(detectDescriptor.inputNames, "text features input", isTextFeatures),
      masksOutput: try name(detectDescriptor.outputNames, "masks output") { $0.contains("mask") },
      boxesOutput: boxesOutput, logitsOutput: logitsOutput,
      presenceOutput: try name(detectDescriptor.outputNames, "presence output") { $0.contains("presence") })

    // Run every function once so the first on-stage update isn't the slow one. If the
    // warm-up fails, forget the model so a retry loads it again instead of reporting ready.
    do {
      _ = try await segment(frame: CameraFrame(image: Self.blankImage(), capturedAt: Date()), prompts: ["object"])
      textFeatures.removeAll()
    } catch {
      model = nil
      textFeatures.removeAll()
      throw error
    }
  }

  // MARK: - Segmenting

  func segment(frame: CameraFrame, prompts: [String]) async throws -> SegmentationResult {
    guard let model else { throw EngineError.notLoaded }
    let start = Date()
    var stages = StageTimes()

    // 1. Encode the frame once.
    let backbone = try await encodeImage(frame.image, model: model)
    stages.image = Date().timeIntervalSince(start)

    // 2. Match each prompt against it.
    let detectStart = Date()
    var perPrompt: [Matches] = []
    for prompt in prompts {
      try Task.checkCancellation()
      let text = try await textFeatures(for: prompt, model: model)
      var outputs = try await model.detect.run(inputs: [
        model.backboneInput: backbone, model.textFeaturesInput: text,
      ])
      guard let masks = outputs.remove(model.masksOutput)?.ndArray,
        let boxes = outputs.remove(model.boxesOutput)?.ndArray,
        let logits = outputs.remove(model.logitsOutput)?.ndArray,
        let presence = outputs.remove(model.presenceOutput)?.ndArray
      else { throw EngineError.unexpectedModel("detect is missing outputs") }
      perPrompt.append(Self.matches(masks: masks, boxes: boxes, logits: logits, presence: presence))
    }
    stages.detect = Date().timeIntervalSince(detectStart)
    try Task.checkCancellation()

    // 3. Build the result and draw every mask into one overlay.
    let drawStart = Date()
    var objects: [FoundObject] = []
    var counts: [PromptCount] = []
    var painted: [(mask: [Float], width: Int, height: Int, color: RGBColor)] = []
    for (index, (prompt, found)) in zip(prompts, perPrompt).enumerated() {
      let color = RGBColor.palette[index % RGBColor.palette.count]
      for slot in found.scores.indices {
        objects.append(FoundObject(id: objects.count, label: prompt, box: found.boxes[slot],
          score: found.scores[slot], color: color))
        painted.append((found.masks[slot], found.maskWidth, found.maskHeight, color))
      }
      counts.append(PromptCount(prompt: prompt, count: found.scores.count, color: color))
    }
    let aspect = Double(frame.image.height) / Double(max(frame.image.width, 1))
    let overlay = Self.overlay(masks: painted, width: Self.overlayWidth,
      height: max(1, Int((Double(Self.overlayWidth) * aspect).rounded())))
    stages.draw = Date().timeIntervalSince(drawStart)

    return SegmentationResult(prompts: prompts, counts: counts, frame: frame, overlay: overlay,
      objects: objects, elapsed: Date().timeIntervalSince(start), stages: stages)
  }

  private func encodeImage(_ image: CGImage, model: Model) async throws -> NDArray {
    // The model input is a fixed square; the frame is stretched to it, which is what SAM 3 expects.
    let pixels = try ImagePreprocessor(
      targetSize: CGSize(width: model.imageDescriptor.shape[3], height: model.imageDescriptor.shape[2]),
      mean: defaults.normalizationMeans, std: defaults.normalizationStds, rescaleFactor: 1.0
    ).preprocessCHW(cgImage: image)
    var input = NDArray(descriptor: model.imageDescriptor)
    if model.imageDescriptor.scalarType == .float16 {
      fillNDArray(&input, as: Float16.self, with: pixels.map(Float16.init))
    } else {
      fillNDArray(&input, as: Float.self, with: pixels)
    }
    var outputs = try await model.imageEncode.run(inputs: [model.imageInput: input])
    guard let backbone = outputs.remove(model.backboneOutput)?.ndArray else {
      throw EngineError.unexpectedModel("image_encode returned no backbone features")
    }
    return backbone
  }

  /// Text features for `prompt`, encoded on first use and reused for every frame after.
  private func textFeatures(for prompt: String, model: Model) async throws -> NDArray {
    let key = prompt.lowercased()
    if let cached = textFeatures[key] { return cached }
    let tokens = model.tokenizer.encode(prompt, contextLength: defaults.tokenizerContextLength)
    let batch = model.textDescriptor.shape[0], length = model.textDescriptor.shape[1]
    var input = NDArray(descriptor: model.textDescriptor)
    fillNDArray(&input, as: Int32.self, count: batch * length) { index in
      let row = index / length, column = index % length
      return row == 0 && column < tokens.count ? tokens[column] : CLIPTokenizer.eotTokenId
    }
    var outputs = try await model.textEncode.run(inputs: [model.textInput: input])
    guard let features = outputs.remove(model.textFeaturesOutput)?.ndArray else {
      throw EngineError.unexpectedModel("text_encode returned no text features")
    }
    if textFeatures.count >= 32 { textFeatures.removeAll() }
    textFeatures[key] = features
    return features
  }

  // MARK: - Decoding

  /// Scores every query, then walks the ones above `minimumScore` from best to worst,
  /// dropping any whose mask duplicates one already kept, until `maxObjectsPerPrompt`
  /// objects remain. Masks stay at the model's grid size (as logits).
  private static func matches(masks: NDArray, boxes: NDArray, logits: NDArray, presence: NDArray) -> Matches {
    var result = Matches()
    let queryLogits = flattenAsFloat(logits)
    let presenceLogits = flattenAsFloat(presence)
    let presenceScore = presenceLogits.first.map(sigmoid) ?? 1
    let ranked = queryLogits.indices
      .map { (index: $0, score: sigmoid(queryLogits[$0]) * presenceScore) }
      .filter { $0.score >= minimumScore }
      .sorted { $0.score > $1.score }
    guard !ranked.isEmpty else { return result }

    let shape = masks.shape
    guard shape.count >= 4 else { return result }
    let maskHeight = shape[shape.count - 2], maskWidth = shape[shape.count - 1]
    let maskValues = flattenAsFloat(masks)
    let boxValues = flattenAsFloat(boxes)
    let pixels = maskHeight * maskWidth
    result.maskWidth = maskWidth
    result.maskHeight = maskHeight
    var keptRegions: [[Bool]] = []
    for entry in ranked {
      if result.scores.count == maxObjectsPerPrompt { break }
      let maskStart = entry.index * pixels
      let boxStart = entry.index * 4
      guard maskStart + pixels <= maskValues.count else { continue }
      let mask = Array(maskValues[maskStart..<(maskStart + pixels)])
      // Skip a lower-scoring match that is mostly the same pixels as one already kept.
      let region = mask.map { $0 > maskEdgeLogit }
      if keptRegions.contains(where: { isDuplicate(region, $0) }) { continue }
      // The lite model's predicted boxes are loose on small objects, so the box is taken
      // from the mask itself. The model's box (normalized XYXY, top-left origin) is the
      // fallback when the mask is empty.
      let box: CGRect
      if let fromMask = maskBounds(mask, width: maskWidth, height: maskHeight) {
        box = fromMask
      } else if boxStart + 4 <= boxValues.count {
        let x0 = CGFloat(boxValues[boxStart]), y0 = CGFloat(boxValues[boxStart + 1])
        let x1 = CGFloat(boxValues[boxStart + 2]), y1 = CGFloat(boxValues[boxStart + 3])
        box = CGRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
      } else {
        continue
      }
      keptRegions.append(region)
      result.indices.append(entry.index)
      result.scores.append(entry.score)
      result.boxes.append(box)
      result.masks.append(mask)
    }
    return result
  }

  /// Whether two masks (same grid) cover the same object: their overlap is at least
  /// `duplicateOverlap` of the smaller mask's area. Empty masks never match.
  static func isDuplicate(_ a: [Bool], _ b: [Bool]) -> Bool {
    guard a.count == b.count else { return false }
    var areaA = 0, areaB = 0, shared = 0
    for i in a.indices {
      if a[i] { areaA += 1 }
      if b[i] { areaB += 1 }
      if a[i] && b[i] { shared += 1 }
    }
    let smaller = min(areaA, areaB)
    guard smaller > 0 else { return false }
    return Float(shared) / Float(smaller) >= duplicateOverlap
  }

  /// Normalized bounds of the mask's visible foreground (logit above `maskEdgeLogit`),
  /// or nil when it has none.
  static func maskBounds(_ mask: [Float], width: Int, height: Int) -> CGRect? {
    guard width > 0, height > 0, mask.count == width * height else { return nil }
    var minX = width, minY = height, maxX = -1, maxY = -1
    for y in 0..<height {
      for x in 0..<width where mask[y * width + x] > maskEdgeLogit {
        minX = min(minX, x); maxX = max(maxX, x)
        minY = min(minY, y); maxY = max(maxY, y)
      }
    }
    guard maxX >= minX, maxY >= minY else { return nil }
    return CGRect(
      x: CGFloat(minX) / CGFloat(width), y: CGFloat(minY) / CGFloat(height),
      width: CGFloat(maxX - minX + 1) / CGFloat(width), height: CGFloat(maxY - minY + 1) / CGFloat(height))
  }

  /// Paints each mask in its color into one premultiplied RGBA image of `width × height`.
  /// Mask logits are bilinearly upsampled and given a soft edge, so the overlay stays
  /// smooth when the GPU stretches it over the preview.
  static func overlay(masks: [(mask: [Float], width: Int, height: Int, color: RGBColor)],
    width: Int, height: Int) -> CGImage? {
    guard !masks.isEmpty, width > 0, height > 0 else { return nil }
    var pixels = [Float](repeating: 0, count: width * height * 4)
    let maxAlpha: Float = 0.5
    for entry in masks where entry.width > 0 && entry.height > 0 && entry.mask.count == entry.width * entry.height {
      let scaleX = Float(entry.width) / Float(width), scaleY = Float(entry.height) / Float(height)
      let red = Float(entry.color.r) / 255, green = Float(entry.color.g) / 255, blue = Float(entry.color.b) / 255
      for y in 0..<height {
        let sourceY = min(max((Float(y) + 0.5) * scaleY - 0.5, 0), Float(entry.height - 1))
        let y0 = Int(sourceY), y1 = min(y0 + 1, entry.height - 1), fy = sourceY - Float(y0)
        for x in 0..<width {
          let sourceX = min(max((Float(x) + 0.5) * scaleX - 0.5, 0), Float(entry.width - 1))
          let x0 = Int(sourceX), x1 = min(x0 + 1, entry.width - 1), fx = sourceX - Float(x0)
          let top = entry.mask[y0 * entry.width + x0] * (1 - fx) + entry.mask[y0 * entry.width + x1] * fx
          let bottom = entry.mask[y1 * entry.width + x0] * (1 - fx) + entry.mask[y1 * entry.width + x1] * fx
          let logit = top * (1 - fy) + bottom * fy
          // Soft edge centered on `maskEdgeLogit`: half covered there, full 0.75 above it.
          let coverage = min(max((logit - maskEdgeLogit) / 1.5 + 0.5, 0), 1)
          guard coverage > 0 else { continue }
          let alpha = coverage * maxAlpha
          let o = (y * width + x) * 4
          // Source-over compositing in premultiplied space.
          pixels[o] = red * alpha + pixels[o] * (1 - alpha)
          pixels[o + 1] = green * alpha + pixels[o + 1] * (1 - alpha)
          pixels[o + 2] = blue * alpha + pixels[o + 2] * (1 - alpha)
          pixels[o + 3] = alpha + pixels[o + 3] * (1 - alpha)
        }
      }
    }
    let bytes = pixels.map { UInt8(min(max($0, 0), 1) * 255) }
    guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
      provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
  }

  private static func sigmoid(_ value: Float) -> Float { 1 / (1 + exp(-value)) }

  private static func blankImage() -> CGImage {
    let context = CGContext(data: nil, width: 336, height: 336, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    return context.makeImage()!
  }

  enum EngineError: LocalizedError {
    case missingModel, notLoaded, unexpectedModel(String)
    var errorDescription: String? {
      switch self {
      case .missingModel: "The SAM 3 model isn't in this build. Run Scripts/prepare-model.sh, then rebuild."
      case .notLoaded: "Load the model before searching."
      case .unexpectedModel(let detail): "This SAM 3 bundle isn't the expected iOS export (\(detail))."
      }
    }
  }
}
