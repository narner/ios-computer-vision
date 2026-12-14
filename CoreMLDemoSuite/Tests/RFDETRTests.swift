import CoreML
import XCTest
@testable import ObjectDetection

final class RFDETRTests: XCTestCase {
  func testSparseCOCOIDsAndPortraitCoordinates() throws {
    let boxes = try MLMultiArray(shape: [1, 300, 4], dataType: .float32)
    let logits = try MLMultiArray(shape: [1, 300, 91], dataType: .float32)
    logits.withUnsafeMutableBytes { bytes, _ in
      bytes.bindMemory(to: Float.self).update(repeating: -10)
    }
    // Query 2 has a center at 25% from the top and extends beyond the left edge.
    boxes[8] = 0.125; boxes[9] = 0.25; boxes[10] = 0.5; boxes[11] = 0.25
    logits[182 + 28] = NSNumber(value: log(Float(3)))
    logits[182 + 12] = 8 // unused COCO category
    logits[182 + 1] = 0 // sigmoid(0) is below the display threshold
    logits[182 + 3] = NSNumber(value: Float.nan)
    let results = try RFDETR.decode(boxes: boxes, logits: logits,
                                    labels: [1: "person", 3: "car", 28: "umbrella"])
    XCTAssertEqual(results.map(\.label), ["umbrella"])
    let detection = try XCTUnwrap(results.first)
    XCTAssertEqual(detection.confidence, 0.75, accuracy: 0.0001)
    XCTAssertEqual(FrameGeometry.displayBox(detection.bounds, size: CGSize(width: 720, height: 1280)),
                   CGRect(x: 0, y: 160, width: 270, height: 320))
  }

  func testRejectsIncompatibleExport() throws {
    let boxes = try MLMultiArray(shape: [1, 300, 4], dataType: .float32)
    let logits = try MLMultiArray(shape: [1, 300, 80], dataType: .float32)
    XCTAssertThrowsError(try RFDETR.decode(boxes: boxes, logits: logits, labels: [:]))
  }
}
