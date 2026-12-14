import Foundation

enum DemoKind: String, Sendable {
  case ocr, codes, pose, segmentation

  static var current: Self {
    #if DEMO_OCR
      .ocr
    #elseif DEMO_CODES
      .codes
    #elseif DEMO_POSE
      .pose
    #else
      .segmentation
    #endif
  }

  var title: String {
    switch self {
    case .ocr: "Text recognition"
    case .codes: "QR & barcodes"
    case .pose: "Body pose"
    case .segmentation: "Person segmentation"
    }
  }
}
