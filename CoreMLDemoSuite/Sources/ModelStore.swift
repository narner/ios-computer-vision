import CoreML
import CryptoKit
import Foundation

struct ModelDownloadFile: Sendable {
  let path: String
  let sha256: String
}

struct ModelDownload: Sendable {
  let version: String
  let baseURL: URL
  let filename: String
  let files: [ModelDownloadFile]

  func url(for file: ModelDownloadFile) -> URL {
    return baseURL.appendingPathComponent(file.path)
  }

  static func specification(for kind: DemoKind) -> Self {
    switch kind {
    case .segmentation:
      return package(version: "detr-fp16-v1", repository: "apple/coreml-detr-semantic-segmentation",
        revision: "7c771f8867a479d1441ac5fb0a8de31feea76bb6", name: "DETRResnet50SemanticSegmentationF16",
        hashes: ["0749549c6b11139e11a40aaab82add4843a9977010337e596cce3dbb35c98512",
          "61e05678150bcae26deac589b998dffe13c2977a9ba6f802938a9f3a60bfdcce",
          "2f4de3dfed1aeced35ad7096d7c8721fcfb59571110a9e9138d73a7e56480408"])
    case .matching:
      return package(version: "openai-clip-b32-image-v1", repository: "ddtfzco/decluttr-clip-vit-b32-coreml",
        revision: "72c1bab1d3b8b01cf00590efed71110649b1be50", name: "CLIPImage",
        hashes: ["fdabe93e235ef63508e922d45f3499fe7f8aef6751bddf93390c2c66e714c2d6",
          "73f1b6670acaa96243133da6951052115e1d399038e5cc2f3d09990f7c9ea7e7",
          "e8b36731015c664e29d069142aa840f8ae11e8c6d70310afa902a53f00954734"])
    case .detection:
      return Self(version: "yolov3-fp16-v1", baseURL: URL(string:
        "https://huggingface.co/apple/coreml-YOLOv3/resolve/d9f596181a1eb1de924d07e1b47429391f30d80d/")!,
        filename: "YOLOv3FP16.mlmodel", files: [
          ModelDownloadFile(path: "YOLOv3FP16.mlmodel",
            sha256: "276afae53da362e25ad21c827f8a929a8512254b1343433d970e725a0de57d8f")
        ])
    case .depth:
      return Self(version: "depth-small-fp16-v1", baseURL: URL(string:
        "https://huggingface.co/apple/coreml-depth-anything-v2-small/resolve/"
          + "cfef6f6f2a70783dedc0bfae40cecbc2052285d3/")!,
        filename: "DepthAnythingV2SmallF16.mlpackage", files: [
          ModelDownloadFile(path: "DepthAnythingV2SmallF16.mlpackage/Manifest.json",
            sha256: "2883ae290c48fe916dc5ececac03a7d847fa277165a49ef5652fa1d2b9cb55f7"),
          ModelDownloadFile(path: "DepthAnythingV2SmallF16.mlpackage/Data/com.apple.CoreML/model.mlmodel",
            sha256: "44ac97a3efcfd52113183fb2862ff59cd0368e9ec2e30a90a54980dd11407042"),
          ModelDownloadFile(path: "DepthAnythingV2SmallF16.mlpackage/Data/com.apple.CoreML/weights/weight.bin",
            sha256: "fa60d9b6a155734f59029ebb882fd54e549bfaee3539c1a9cbd2cbbab64a0fed")
        ])
    case .superResolution:
      return Self(version: "pipersr2x-256-v1", baseURL: URL(string:
        "https://huggingface.co/ModelPiper/PiperSR-2x/resolve/8daecfccbbe023de6580e7eecbff3d44a51d0b13/")!,
        filename: "PiperSR_2x_256.mlpackage", files: [
          ModelDownloadFile(path: "PiperSR_2x_256.mlpackage/Manifest.json",
            sha256: "ab3f86063404a8e51ef6f0e4e25c8f9d613547f2234943a4495dd252407c868f"),
          ModelDownloadFile(path: "PiperSR_2x_256.mlpackage/Data/com.apple.CoreML/model.mlmodel",
            sha256: "f83c7f57a6dfb7ddcf5e1df243b9dcdf7583cd3e777301817424188ad0e02e86"),
          ModelDownloadFile(path: "PiperSR_2x_256.mlpackage/Data/com.apple.CoreML/weights/weight.bin",
            sha256: "470924d59790b031487863da4f0df0a394c05cb959455300e78484754841e060")
        ])
    }
  }

  static var matchingText: Self {
    package(version: "openai-clip-b32-text-v1", repository: "ddtfzco/decluttr-clip-vit-b32-coreml",
      revision: "72c1bab1d3b8b01cf00590efed71110649b1be50", name: "CLIPText",
      hashes: ["8f7b388dfc8a06e5635664fa09666e6953e5e3d4183c1aafa1f2882e4d1e6157",
        "65511e2ea3581d6948b8dc71c6057e63c4d2d9d62fd044b0baa150677e1b39ee",
        "a95200a8fdfb3e4fb23b46c6ad089c3f0d46236ecd891057141c8ec564d8273d"])
  }

  private static func package(version: String, repository: String, revision: String,
                              name: String, hashes: [String]) -> Self {
    let filename = name + ".mlpackage"
    let paths = ["Manifest.json", "Data/com.apple.CoreML/model.mlmodel",
                 "Data/com.apple.CoreML/weights/weight.bin"]
    return Self(version: version,
      baseURL: URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)/")!,
      filename: filename, files: zip(paths, hashes).map {
        ModelDownloadFile(path: filename + "/" + $0.0, sha256: $0.1)
      })
  }
}

/// Downloads once per pinned model version, compiles on the device, and persists
/// outside Caches so normal cache eviction doesn't force another network download.
actor ModelStore {
  private let root: URL
  private let session: URLSession

  init(root: URL? = nil, session: URLSession = .shared) {
    self.root = root ?? URL.applicationSupportDirectory.appendingPathComponent("CoreMLModels")
    self.session = session
  }

  func prepare(_ kind: DemoKind, allowNetwork: Bool = true,
               status: @Sendable (String) async -> Void = { _ in }) async throws -> URL {
    let specification = ModelDownload.specification(for: kind)
    return try await prepare(specification: specification, allowNetwork: allowNetwork, status: status)
  }

  func prepare(specification: ModelDownload, allowNetwork: Bool = true,
               status: @Sendable (String) async -> Void = { _ in }) async throws -> URL {
    try Task.checkCancellation()
    let final = root.appendingPathComponent(specification.version, isDirectory: true)
    let compiled = final.appendingPathComponent("Model.mlmodelc", isDirectory: true)
    if FileManager.default.fileExists(atPath: compiled.path) {
      await status("Loading saved model…")
      return compiled
    }
    guard allowNetwork else { throw DemoError.missing("Offline model cache") }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    var values = URLResourceValues(); values.isExcludedFromBackup = true
    var storage = root; try storage.setResourceValues(values)
    let staging = root.appendingPathComponent(".download-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: staging) }
    for (index, file) in specification.files.enumerated() {
      try Task.checkCancellation()
      await status("Downloading model (\(index + 1)/\(specification.files.count))…")
      let url = specification.url(for: file)
      let (temporary, response) = try await session.download(from: url)
      defer { try? FileManager.default.removeItem(at: temporary) }
      guard let http = response as? HTTPURLResponse else {
        throw DemoError.download("Invalid response for \(file.path)")
      }
      guard http.statusCode == 200 else {
        throw DemoError.download("HTTP \(http.statusCode) for \(file.path) from \(url.host ?? "server")")
      }
      try Self.verify(temporary, expected: file.sha256)
      let destination = staging.appendingPathComponent(file.path)
      try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                             withIntermediateDirectories: true)
      try FileManager.default.moveItem(at: temporary, to: destination)
    }
    try Task.checkCancellation()
    await status("Preparing model for this iPhone…")
    let built = try await MLModel.compileModel(at: staging.appendingPathComponent(specification.filename))
    defer { try? FileManager.default.removeItem(at: built) }
    try Task.checkCancellation()
    // Publish only a complete compiled model. Interrupted attempts stay unready.
    let ready = staging.appendingPathComponent("ready")
    try FileManager.default.createDirectory(at: ready, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: built, to: ready.appendingPathComponent("Model.mlmodelc"))
    try Self.publishReadyModel(ready, to: final)
    return compiled
  }

  /// A previous interrupted or manually cleared cache may leave the version folder
  /// without its compiled model. Replace that incomplete folder, while preserving
  /// a complete model published by another preparation during an await.
  static func publishReadyModel(_ ready: URL, to final: URL) throws {
    let manager = FileManager.default
    let compiled = final.appendingPathComponent("Model.mlmodelc", isDirectory: true)
    guard !manager.fileExists(atPath: compiled.path) else { return }
    if manager.fileExists(atPath: final.path) { try manager.removeItem(at: final) }
    try manager.moveItem(at: ready, to: final)
  }

  static func verify(_ url: URL, expected: String) throws {
    let input = try FileHandle(forReadingFrom: url)
    defer { try? input.close() }
    var digest = SHA256()
    while let chunk = try input.read(upToCount: 1024 * 1024), !chunk.isEmpty { digest.update(data: chunk) }
    let actual = digest.finalize().map { String(format: "%02x", $0) }.joined()
    guard actual == expected else { throw DemoError.invalidOutput("Model checksum mismatch") }
  }
}
