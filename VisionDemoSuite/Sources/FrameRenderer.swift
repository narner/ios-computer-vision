import UIKit

/// One renderer is used for both the presentation preview and recorded frames.
@MainActor
enum FrameRenderer {
  static let size = CGSize(width: 1080, height: 1920)

  static func outputSize(for kind: DemoKind) -> CGSize {
    kind == .codes ? CGSize(width: 720, height: 1280) : size
  }

  static func fit(_ source: CGSize, inside bounds: CGRect) -> CGRect {
    let scale = min(bounds.width / source.width, bounds.height / source.height)
    let fitted = CGSize(width: source.width * scale, height: source.height * scale)
    return CGRect(
      x: bounds.midX - fitted.width / 2, y: bounds.midY - fitted.height / 2,
      width: fitted.width, height: fitted.height)
  }

  static func point(_ point: CGPoint, in rect: CGRect) -> CGPoint {
    CGPoint(x: rect.minX + point.x * rect.width, y: rect.minY + (1 - point.y) * rect.height)
  }

  static func fill(_ source: CGSize, inside bounds: CGRect) -> CGRect {
    let scale = max(bounds.width / source.width, bounds.height / source.height)
    let fitted = CGSize(width: source.width * scale, height: source.height * scale)
    return CGRect(
      x: bounds.midX - fitted.width / 2, y: bounds.midY - fitted.height / 2,
      width: fitted.width, height: fitted.height)
  }

  static func render(frame: CGImage, analysis: Analysis, kind: DemoKind) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let output = outputSize(for: kind)
    return UIGraphicsImageRenderer(size: output, format: format).image { renderer in
      let context = renderer.cgContext
      context.scaleBy(x: output.width / size.width, y: output.height / size.height)
      UIColor.black.setFill()
      context.fill(CGRect(origin: .zero, size: size))
      let area = CGRect(origin: .zero, size: size)
      let sourceSize = CGSize(width: frame.width, height: frame.height)
      let rect = fill(sourceSize, inside: area)
      context.saveGState()
      context.clip(to: area)
      UIImage(cgImage: frame).draw(in: rect)
      if kind == .segmentation, let overlay = analysis.personOverlay {
        UIImage(cgImage: overlay).draw(in: rect)
      }
      context.restoreGState()
      context.setStrokeColor(UIColor.cyan.cgColor)
      context.setLineWidth(4)
      let detections = kind == .codes
        ? analysis.detections.sorted { $0.label < $1.label } : analysis.detections
      for (index, detection) in detections.enumerated() {
        let box = detection.bounds
        let origin = point(CGPoint(x: box.minX, y: box.maxY), in: rect)
        drawOutline(detection, in: rect, context: context)
        if area.contains(origin) {
          drawLabel(kind == .codes ? "\(index + 1)" : detection.label, kind: kind, origin: origin)
        }
      }
      if kind == .codes { drawCodePayloads(detections) }
      drawSkeleton(analysis.segments, in: rect, context: context)
    }
  }

  /// High-contrast strokes stay legible when the demo is a narrow slide column.
  private static func drawSkeleton(_ segments: [Segment], in rect: CGRect, context: CGContext) {
    guard !segments.isEmpty else { return }
    context.saveGState()
    defer { context.restoreGState() }
    let path = CGMutablePath()
    for segment in segments {
      path.move(to: point(segment.start, in: rect))
      path.addLine(to: point(segment.end, in: rect))
    }
    context.setLineCap(.round)
    context.setLineJoin(.round)
    for (width, color) in [(CGFloat(16), UIColor.black.withAlphaComponent(0.75)), (10, .cyan)] {
      context.setLineWidth(width)
      context.setStrokeColor(color.cgColor)
      context.addPath(path)
      context.strokePath()
    }
    for segment in segments {
      for joint in [segment.start, segment.end] {
        let location = point(joint, in: rect)
        for (diameter, color) in [(CGFloat(32), UIColor.black), (24, .yellow)] {
          context.setFillColor(color.cgColor)
          context.fillEllipse(in: CGRect(
            x: location.x - diameter / 2, y: location.y - diameter / 2,
            width: diameter, height: diameter))
        }
      }
    }
  }

  private static func drawLabel(_ text: String, kind: DemoKind, origin: CGPoint) {
    let labelRect = CGRect(
      x: max(16, min(origin.x, 700)),
      y: max(64, origin.y - (kind == .codes ? 44 : 100)),
      width: 360, height: kind == .codes ? 40 : 100)
    (text as NSString).draw(
      in: labelRect,
      withAttributes: [
        .font: UIFont.monospacedSystemFont(ofSize: kind == .codes ? 24 : 28, weight: .bold),
        .foregroundColor: UIColor.cyan, .strokeColor: UIColor.black, .strokeWidth: -2
      ])
  }

  private static func drawOutline(_ detection: Detection, in rect: CGRect, context: CGContext) {
    if let first = detection.corners.first {
      context.move(to: point(first, in: rect))
      for corner in detection.corners.dropFirst() {
        context.addLine(to: point(corner, in: rect))
      }
      context.closePath()
      context.strokePath()
    } else {
      let box = detection.bounds
      context.stroke(CGRect(
        origin: point(CGPoint(x: box.minX, y: box.maxY), in: rect),
        size: CGSize(width: box.width * rect.width, height: box.height * rect.height)))
    }
  }

  /// Full decoded payloads remain visible; the numbers match the live boxes.
  private static func drawCodePayloads(_ detections: [Detection]) {
    guard !detections.isEmpty else { return }
    let text = detections.enumerated().map { "\($0.offset + 1). \($0.element.label)" }
      .joined(separator: "\n\n") as NSString
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byCharWrapping
    let attributes: [NSAttributedString.Key: Any] = [
      .font: UIFont.monospacedSystemFont(ofSize: 26, weight: .medium),
      .foregroundColor: UIColor.cyan, .paragraphStyle: paragraph
    ]
    // Keep text inside both the 9:16 export and taller phones' aspect-fill crop.
    let width: CGFloat = 776
    let height = ceil(text.boundingRect(
      with: CGSize(width: width, height: .greatestFiniteMagnitude),
      options: [.usesLineFragmentOrigin, .usesFontLeading],
      attributes: attributes, context: nil).height)
    let panel = CGRect(x: 128, y: size.height - height - 96, width: 824, height: height + 48)
    UIColor.black.withAlphaComponent(0.8).setFill()
    UIBezierPath(roundedRect: panel, cornerRadius: 20).fill()
    text.draw(
      with: CGRect(x: 152, y: panel.minY + 24, width: width, height: height),
      options: [.usesLineFragmentOrigin, .usesFontLeading],
      attributes: attributes, context: nil)
  }
}
