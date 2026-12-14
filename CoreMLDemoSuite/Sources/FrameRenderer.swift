import UIKit

@MainActor
enum FrameRenderer {
  static let size = CGSize(width: 720, height: 1280)

  static func render(_ result: ModelResult, kind: DemoKind) -> UIImage {
    let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
    return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
      let context = renderer.cgContext
      let canvas = CGRect(origin: .zero, size: size)
      UIImage(cgImage: result.baseline ?? result.source).draw(in: canvas)
      if kind == .segmentation, let processed = result.processed {
        context.interpolationQuality = .none
        UIImage(cgImage: processed).draw(in: canvas, blendMode: .normal, alpha: 0.48)
        for region in result.regions {
          let point = CGPoint(x: min(max(region.anchor.x * size.width - 45, 35), size.width - 230),
                              y: min(max(region.anchor.y * size.height, 170), 1080))
          label(region.name, at: point)
        }
      } else if kind == .depth, let processed = result.processed {
        UIImage(cgImage: processed).draw(in: canvas, blendMode: .normal, alpha: 0.45)
      } else if let processed = result.processed {
        context.saveGState()
        context.clip(to: CGRect(x: size.width / 2, y: 0, width: size.width / 2, height: size.height))
        UIImage(cgImage: processed).draw(in: canvas)
        context.restoreGState()
        context.setStrokeColor(UIColor.white.cgColor); context.setLineWidth(3)
        context.move(to: CGPoint(x: size.width / 2, y: 0))
        context.addLine(to: CGPoint(x: size.width / 2, y: size.height)); context.strokePath()
        label("LOW RES", at: CGPoint(x: 64, y: 180))
        label("PiperSR 2×", at: CGPoint(x: 400, y: 180))
        label("PiperSR · ModelPiper.com", at: CGPoint(x: 180, y: 1090))
      }
      for detection in result.detections {
        let box = FrameGeometry.displayBox(detection.bounds, size: size).intersection(canvas)
        guard !box.isNull else { continue }
        context.setStrokeColor(UIColor.cyan.cgColor); context.setLineWidth(4)
        context.stroke(box)
        label("\(detection.label) \(Int(detection.confidence * 100))%",
              at: CGPoint(x: min(max(box.minX, 20), size.width - 220), y: max(140, box.minY - 32)))
      }
      if kind == .matching, !result.matches.isEmpty {
        let best = result.matches.indices.max { result.matches[$0].similarity < result.matches[$1].similarity }
        let panel = CGRect(x: 48, y: 888, width: 624, height: 244)
        UIColor.black.withAlphaComponent(0.75).setFill()
        UIBezierPath(roundedRect: panel, cornerRadius: 18).fill()
        label("CLOSEST DESCRIPTION", at: CGPoint(x: 72, y: 906))
        for (i, match) in result.matches.enumerated() {
          let selected = i == best
          let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 27, weight: selected ? .bold : .regular),
            .foregroundColor: selected ? UIColor.cyan : UIColor.white.withAlphaComponent(0.65)
          ]
          ((selected ? "● " : "  ") + match.text as NSString)
            .draw(at: CGPoint(x: 72, y: 957 + i * 51), withAttributes: attributes)
        }
      }
    }
  }

  private static func label(_ text: String, at point: CGPoint) {
    let attributes: [NSAttributedString.Key: Any] = [
      .font: UIFont.monospacedSystemFont(ofSize: 23, weight: .semibold),
      .foregroundColor: UIColor.white, .backgroundColor: UIColor.black.withAlphaComponent(0.7)
    ]
    (text as NSString).draw(at: point, withAttributes: attributes)
  }
}
