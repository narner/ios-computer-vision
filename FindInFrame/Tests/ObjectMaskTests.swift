import CoreGraphics
import Foundation
import Testing

#if canImport(FindInFrameGeometry)
  @testable import FindInFrameGeometry
#else
  @testable import FindInFrame
#endif

@Test func rejectsInvalidAndEmptyMasks() {
  #expect(ObjectMask(pixels: [], width: 0, height: 0) == nil)
  #expect(ObjectMask(pixels: [true], width: 2, height: 2) == nil)
  #expect(ObjectMask(pixels: [false, false], width: 2, height: 1) == nil)
}

@Test func selectionUsesMaskNotBoundingBox() throws {
  let mask = try #require(ObjectMask(pixels: [true, false, false, true], width: 2, height: 2))
  #expect(mask.contains(normalized: CGPoint(x: 0.1, y: 0.1)))
  #expect(!mask.contains(normalized: CGPoint(x: 0.9, y: 0.1)))
  #expect(!mask.contains(normalized: CGPoint(x: 1, y: 1)))
  #expect(!mask.contains(normalized: CGPoint(x: -0.1, y: 0)))
}

@Test func cutoutPreservesTopLeftPixelAndCropsToMask() throws {
  let source = try fixture()
  let mask = try #require(ObjectMask(pixels: [true, false, false, false], width: 2, height: 2))
  let image = try mask.cutout(from: source)
  #expect(image.width == 1)
  #expect(image.height == 1)
  let bytes = try #require(image.dataProvider?.data) as Data
  #expect(Array(bytes.prefix(4)) == [255, 0, 0, 255])
}

@Test func cutoutHasTransparentHolesAndKeepsBottomRightPixel() throws {
  let source = try fixture()
  let mask = try #require(ObjectMask(pixels: [true, false, false, true], width: 2, height: 2))
  let image = try mask.cutout(from: source)
  let bytes = try #require(image.dataProvider?.data) as Data
  let secondRow = image.bytesPerRow
  #expect(Array(bytes[4..<8]) == [0, 0, 0, 0])
  #expect(Array(bytes[secondRow..<(secondRow + 4)]) == [0, 0, 0, 0])
  #expect(Array(bytes[(secondRow + 4)..<(secondRow + 8)]) == [255, 255, 0, 255])
}

@Test func overlayAndHitTestingAgree() throws {
  let mask = try #require(ObjectMask(pixels: [false, true, false, false], width: 2, height: 2))
  let overlay = try mask.overlay()
  let bytes = try #require(overlay.dataProvider?.data) as Data
  #expect(bytes[3] == 0)
  #expect(bytes[7] == 120)
  #expect(mask.bounds == CGRect(x: 1, y: 0, width: 1, height: 1))
}

private func fixture() throws -> CGImage {
  // Distinct colors make vertical inversion observable: red/green, blue/yellow.
  let bytes: [UInt8] = [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 0, 255]
  let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
  return try #require(
    CGImage(
      width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 32,
      bytesPerRow: 8, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGBitmapInfo(
        rawValue: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
      ),
      provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
}

@Test func resamplingPreservesMaskCoordinates() throws {
  let mask = try #require(
    ObjectMask(
      alpha: Data([0, 255, 0, 0]), maskWidth: 2,
      maskHeight: 2, imageWidth: 4, imageHeight: 6))
  #expect(mask.bounds == CGRect(x: 2, y: 0, width: 2, height: 3))
  #expect(mask.contains(normalized: CGPoint(x: 0.75, y: 0.25)))
  #expect(!mask.contains(normalized: CGPoint(x: 0.25, y: 0.75)))
  #expect(!mask.contains(normalized: CGPoint(x: CGFloat.nan, y: 0)))
  #expect(!mask.contains(normalized: CGPoint(x: 0, y: CGFloat.infinity)))
}

@Test func rejectsMalformedAlphaBuffers() {
  #expect(
    ObjectMask(
      alpha: Data([255]), maskWidth: 2, maskHeight: 2,
      imageWidth: 4, imageHeight: 4) == nil)
  #expect(
    ObjectMask(
      alpha: Data([255]), maskWidth: 1, maskHeight: 1,
      imageWidth: 0, imageHeight: 4) == nil)
}

@Test func compactMaskMatchesNearestNeighborForOddSizes() throws {
  let alpha = Data([0, 255, 0, 255, 0, 255])
  for width in 1...9 {
    for height in 1...9 {
      let expected = (0..<(width * height)).map { i in
        let x = min(2, Int((Double(i % width) + 0.5) * 3 / Double(width)))
        let y = min(1, Int((Double(i / width) + 0.5) * 2 / Double(height)))
        return alpha[y * 3 + x] >= 128
      }
      let compact = ObjectMask(alpha: alpha, maskWidth: 3, maskHeight: 2,
        imageWidth: width, imageHeight: height)
      let reference = ObjectMask(pixels: expected, width: width, height: height)
      #expect(compact?.bounds == reference?.bounds)
      for i in expected.indices {
        let point = CGPoint(x: (Double(i % width) + 0.5) / Double(width),
          y: (Double(i / width) + 0.5) / Double(height))
        #expect(compact?.contains(normalized: point) ?? false == expected[i])
      }
    }
  }
}

@Test func highResolutionMaskKeepsCompactStorageAndTightOutput() throws {
  let mask = try #require(ObjectMask(alpha: Data([0, 0, 0, 255]), maskWidth: 2,
    maskHeight: 2, imageWidth: 4000, imageHeight: 3000))
  #expect(mask.storageByteCount == 4)
  let overlay = try mask.overlay()
  #expect(overlay.width == 2 && overlay.height == 2)
  let context = try #require(CGContext(data: nil, width: 4000, height: 3000,
    bitsPerComponent: 8, bytesPerRow: 16000, space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
  context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
  context.fill(CGRect(x: 0, y: 0, width: 4000, height: 3000))
  let cutout = try mask.cutout(from: #require(context.makeImage()))
  #expect(cutout.width == 2000 && cutout.height == 1500)
  #expect(cutout.dataProvider?.data.map { CFDataGetLength($0) } == 12_000_000)
}
