import CoreGraphics
import Foundation
import SAMKit

/// SamSession is mutable and non-Sendable. All of its synchronous work stays on this actor.
actor SegmentationService {
  private var session: SamSession?
  private var encodedFrameID: UUID?
  private var inferenceSize = CGSize.zero

  func prepare() throws {
    guard session == nil else { return }
    session = try SamSession(model: .bundled(.mobileSam), config: .bestAvailable)
  }

  func find(in image: CGImage, frameID: UUID, at point: CGPoint) throws -> ObjectMask? {
    try find(in: image, frameID: frameID, prompt: .point(point))
  }

  func find(in image: CGImage, frameID: UUID, prompt: SelectionPrompt) throws -> ObjectMask? {
    guard let session else { throw DemoError.missingModel }
    try Task.checkCancellation()
    if encodedFrameID != frameID {
      let scale = min(1, 1024.0 / Double(max(image.width, image.height)))
      let width = max(1, Int(Double(image.width) * scale))
      let height = max(1, Int(Double(image.height) * scale))
      guard
        let context = CGContext(
          data: nil, width: width, height: height, bitsPerComponent: 8,
          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { throw DemoError.imageCreation }
      context.interpolationQuality = .high
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      guard let smallImage = context.makeImage() else { throw DemoError.imageCreation }
      try session.setImage(smallImage)
      inferenceSize = CGSize(width: width, height: height)
      encodedFrameID = frameID
    }
    try Task.checkCancellation()
    let points: [SamPoint]
    let box: SamBox?
    switch prompt {
    case .point(let point):
      points = [
        SamPoint(
          x: point.x * inferenceSize.width, y: point.y * inferenceSize.height, label: .positive)
      ]
      box = nil
    case .outline(let outline):
      // MobileSAM accepts point/box prompts. The drawing supplies a tight enclosing box;
      // the predicted mask supplies the actual object edges, not a polygon crop.
      points = []
      box = SamBox(
        x0: Float(outline.bounds.minX * inferenceSize.width),
        y0: Float(outline.bounds.minY * inferenceSize.height),
        x1: Float(outline.bounds.maxX * inferenceSize.width),
        y1: Float(outline.bounds.maxY * inferenceSize.height))
    }
    let response = try session.predict(points: points, box: box)
    try Task.checkCancellation()
    // SAM's three masks are alternative interpretations of the same tap, not separate objects.
    for candidate in response.masks.sorted(by: { $0.score > $1.score })
    where candidate.score.isFinite && candidate.score >= 0.5 {
      if let mask = ObjectMask(
        alpha: candidate.alpha, maskWidth: candidate.width,
        maskHeight: candidate.height, imageWidth: image.width, imageHeight: image.height),
        matches(mask, prompt: prompt)
      {
        return mask
      }
    }
    return nil
  }
  private func matches(_ mask: ObjectMask, prompt: SelectionPrompt) -> Bool {
    switch prompt {
    case .point(let point): return mask.contains(normalized: point)
    case .outline(let outline):
      let box = CGRect(
        x: outline.bounds.minX * CGFloat(mask.width),
        y: outline.bounds.minY * CGFloat(mask.height),
        width: outline.bounds.width * CGFloat(mask.width),
        height: outline.bounds.height * CGFloat(mask.height))
      let overlap = box.intersection(mask.bounds)
      return !overlap.isNull
        && overlap.width * overlap.height >= mask.bounds.width * mask.bounds.height * 0.5
    }
  }

}
