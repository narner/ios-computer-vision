import XCTest
@testable import ObjectDetection

final class GeometryTests: XCTestCase {
  func testLandscapeCropIsCenteredPortrait() {
    let rect = FrameGeometry.centerCrop(CGRect(x: 0, y: 0, width: 1920, height: 1080), aspect: 9.0 / 16)
    XCTAssertEqual(rect.width, 607.5); XCTAssertEqual(rect.height, 1080)
    XCTAssertEqual(rect.midX, 960); XCTAssertEqual(rect.midY, 540)
  }

  func testPortraitCropPreservesFrame() {
    let input = CGRect(x: 0, y: 0, width: 720, height: 1280)
    XCTAssertEqual(FrameGeometry.centerCrop(input, aspect: 9.0 / 16), input)
  }

  func testVisionOriginConvertsToTopLeft() {
    let box = FrameGeometry.displayBox(CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4),
                                      size: CGSize(width: 100, height: 200))
    XCTAssertEqual(box.minX, 10, accuracy: 0.001)
    XCTAssertEqual(box.minY, 80, accuracy: 0.001)
    XCTAssertEqual(box.height, 80, accuracy: 0.001)
  }

  func testDepthRejectsInvalidAndFlatResults() {
    XCTAssertThrowsError(try DepthPalette.rgba([1, .nan]))
    XCTAssertThrowsError(try DepthPalette.rgba([1, 1]))
    XCTAssertThrowsError(try DepthPalette.rgba([]))
  }

  func testDepthPaletteSeparatesNearAndFar() throws {
    XCTAssertEqual(try DepthPalette.rgba([2, 10]), [0, 0, 200, 255, 255, 220, 0, 255])
  }

  func testModelURLsArePinnedAndHTTPS() {
    for kind in DemoKind.allCases {
      let specification = ModelDownload.specification(for: kind)
      for file in specification.files {
        XCTAssertEqual(specification.url(for: file).scheme, "https")
        XCTAssertFalse(specification.url(for: file).path.contains("/main/"))
        XCTAssertEqual(file.sha256.count, 64)
      }
    }
  }

  func testMissingCacheFailsWithoutNetwork() async {
    let store = ModelStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    do {
      _ = try await store.prepare(.detection, allowNetwork: false)
      XCTFail("Empty cache must not succeed offline")
    } catch { XCTAssertTrue(error is DemoError) }
  }

  func testSuperResolutionDoesNotDependOnPrivateGitHub() {
    let specification = ModelDownload.specification(for: .superResolution)
    XCTAssertEqual(specification.url(for: specification.files[0]).host, "huggingface.co")
    XCTAssertEqual(specification.url(for: specification.files[1]).host, "huggingface.co")
  }

  func testCLIPCosineAndInvalidEmbeddings() throws {
    var first = [Float](repeating: 0, count: 512); first[0] = 2
    var second = [Float](repeating: 0, count: 512); second[1] = 3
    let a = try EmbeddingMath.normalized(first), b = try EmbeddingMath.normalized(second)
    XCTAssertEqual(try EmbeddingMath.dot(a, a), 1, accuracy: 0.00001)
    XCTAssertEqual(try EmbeddingMath.dot(a, b), 0, accuracy: 0.00001)
    XCTAssertThrowsError(try EmbeddingMath.normalized([Float](repeating: 0, count: 512)))
    XCTAssertThrowsError(try EmbeddingMath.normalized([.nan]))
    XCTAssertThrowsError(try EmbeddingMath.dot(a, [1]))
  }

  func testFixedPromptsContainStartEndAndFitTextEncoder() {
    XCTAssertEqual(MatchingPrompts.all.count, 3)
    for prompt in MatchingPrompts.all {
      XCTAssertEqual(prompt.tokens.first, 49406)
      XCTAssertEqual(prompt.tokens.last, 49407)
      XCTAssertLessThanOrEqual(prompt.tokens.count, 77)
      XCTAssertTrue(prompt.tokens.allSatisfy { (0..<49408).contains($0) })
    }
  }

  func testSemanticMaskPreservesTopLeftGeometryAndIgnoresVoid() throws {
    let mask = try SemanticMask.make(classes: [1, 0, 1, 2], width: 2, height: 2,
                                     labels: ["--", "person", "floor"])
    XCTAssertEqual(mask.regions.map(\.name), ["person", "floor"])
    XCTAssertEqual(mask.regions[0].anchor.x, 0)
    XCTAssertEqual(mask.regions[0].anchor.y, 0.25)
    XCTAssertEqual(mask.regions[0].fraction, 0.5)
    let bytes = Array(mask.image.dataProvider!.data! as Data)
    XCTAssertEqual(bytes[7], 0, "Void pixel stays transparent")
    XCTAssertEqual(bytes[3], 255)
    XCTAssertThrowsError(try SemanticMask.make(classes: [1], width: 2, height: 2, labels: ["--", "person"]))
  }

  func testTextEncoderIsPinnedAndFailsOfflineWhenMissing() async {
    let specification = ModelDownload.matchingText
    XCTAssertEqual(specification.files.count, 3)
    for file in specification.files {
      XCTAssertEqual(file.sha256.count, 64)
      XCTAssertEqual(specification.url(for: file).scheme, "https")
      XCTAssertFalse(specification.url(for: file).path.contains("/main/"))
    }
    let store = ModelStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    do {
      _ = try await store.prepare(specification: specification, allowNetwork: false)
      XCTFail("Missing text encoder cannot work offline")
    } catch { XCTAssertTrue(error is DemoError) }
  }

  func testPublishingModelRepairsIncompleteVersionFolderAndPreservesWinner() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let final = root.appendingPathComponent("version")
    let ready = root.appendingPathComponent("ready")
    try FileManager.default.createDirectory(at: final, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: ready.appendingPathComponent("Model.mlmodelc"),
                                           withIntermediateDirectories: true)
    try ModelStore.publishReadyModel(ready, to: final)
    XCTAssertTrue(FileManager.default.fileExists(atPath: final.appendingPathComponent("Model.mlmodelc").path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: ready.path))
    // Once a complete model is present, another preparation must not replace it.
    try ModelStore.publishReadyModel(root.appendingPathComponent("nonexistent"), to: final)
    XCTAssertTrue(FileManager.default.fileExists(atPath: final.appendingPathComponent("Model.mlmodelc").path))
  }

  func testModelChecksumAcceptsKnownDigestAndRejectsMismatch() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    try Data("abc".utf8).write(to: file)
    XCTAssertNoThrow(try ModelStore.verify(file,
      expected: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"))
    XCTAssertThrowsError(try ModelStore.verify(file, expected: String(repeating: "0", count: 64)))
  }

}
