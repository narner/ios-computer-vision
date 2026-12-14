import Foundation

enum DemoKind: String, CaseIterable, Sendable {
  case detection, depth, superResolution, segmentation, matching

  static var current: Self {
    #if DEMO_DETECTION
      .detection
    #elseif DEMO_DEPTH
      .depth
    #elseif DEMO_SEGMENTATION
      .segmentation
    #elseif DEMO_MATCHING
      .matching
    #else
      .superResolution
    #endif
  }

  var modelName: String {
    switch self {
    case .detection: "YOLOv3FP16"
    case .depth: "DepthAnythingV2SmallF16"
    case .superResolution: "PiperSR_2x_256"
    case .segmentation: "DETRResnet50SemanticSegmentationF16"
    case .matching: "CLIPImage"
    }
  }
}

enum DemoError: LocalizedError {
  case missing(String), invalidOutput(String), download(String)

  var errorDescription: String? {
    switch self {
    case .missing(let name): "Missing resource: \(name). See the setup README."
    case .invalidOutput(let detail): "Model output failed validation: \(detail)"
    case .download(let detail): "Model download failed: \(detail)"
    }
  }
}
