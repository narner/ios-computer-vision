#if canImport(FindInFrame)
  import CoreGraphics
  import Foundation
  import ImageIO
  import Testing
  @testable import FindInFrame

  private final class TestResources: NSObject {}

  @Test func mobileSAMSelectsTheMugFromADeskImage() async throws {
    let url = try #require(
      Bundle(for: TestResources.self).url(forResource: "desk", withExtension: "png"))
    let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let service = SegmentationService()
    try await service.prepare()
    let frameID = UUID()
    let mask = try #require(
      try await service.find(in: image, frameID: frameID, at: CGPoint(x: 0.60, y: 0.73)))
    #expect(mask.width == image.width)
    #expect(mask.height == image.height)
    #expect(mask.contains(normalized: CGPoint(x: 0.60, y: 0.73)))
    // The mug lives in the lower-middle of the frame; reject a full-frame/background mask.
    #expect(mask.bounds.minX > CGFloat(image.width) * 0.45)
    #expect(mask.bounds.maxX < CGFloat(image.width) * 0.80)
    #expect(mask.bounds.minY > CGFloat(image.height) * 0.60)
    #expect(mask.bounds.maxY < CGFloat(image.height) * 0.85)
    let cutout = try mask.cutout(from: image)
    #expect(cutout.width < image.width / 2)
    #expect(cutout.height < image.height / 2)
    // A second tap on the same frame exercises the cached encoder path.
    let retapped = try await service.find(
      in: image, frameID: frameID, at: CGPoint(x: 0.61, y: 0.73))
    #expect(retapped != nil)
    // A rough outline enclosing the mug becomes a box prompt; MobileSAM refines the edges.
    let outline = try #require(
      DrawnOutline(points: [
        CGPoint(x: 0.55, y: 0.69), CGPoint(x: 0.69, y: 0.69),
        CGPoint(x: 0.69, y: 0.78), CGPoint(x: 0.55, y: 0.78),
      ]))
    let outlined = try #require(
      try await service.find(in: image, frameID: frameID, prompt: .outline(outline)))
    #expect(outlined.contains(normalized: CGPoint(x: 0.60, y: 0.73)))
    #expect(outlined.bounds.width < CGFloat(image.width) * 0.3)
    #expect(outlined.bounds.height < CGFloat(image.height) * 0.3)

  }
#endif
