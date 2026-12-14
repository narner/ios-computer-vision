import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Runs the SAME processor as the iOS apps on real frames on macOS.
@main
struct SmokeCheck {
  static func main() async throws {
    guard CommandLine.arguments.count == 3 ||
      (CommandLine.arguments.count == 4 && CommandLine.arguments[3] == "--download") else {
      FileHandle.standardError.write(Data("Usage: coreml-smoke PROJECT_ROOT OUTPUT_DIRECTORY [--download]\n".utf8))
      exit(2)
    }
    let root = URL(fileURLWithPath: CommandLine.arguments[1])
    let destination = URL(fileURLWithPath: CommandLine.arguments[2])
    let download = CommandLine.arguments.contains("--download")
    let store = ModelStore(root: destination.appendingPathComponent("model-cache"))
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
    for kind in DemoKind.allCases {
      let processor = ModelProcessor()
      if download {
        let url = try await store.prepare(kind) { print("\(kind.rawValue): \($0)") }
        let offline = try await store.prepare(kind, allowNetwork: false)
        precondition(url.path == offline.path, "Offline cache did not return the downloaded model")
        try await processor.load(kind: kind, modelURL: offline)
        if kind == .matching {
          let textURL = try await store.prepare(specification: .matchingText)
          let cachedText = try await store.prepare(specification: .matchingText, allowNetwork: false)
          precondition(textURL == cachedText)
          try await processor.loadTextEncoder(at: cachedText)
        }
      } else {
        try await processor.load(kind: kind, directory: root.appendingPathComponent("Models/Compiled"))
        if kind == .matching {
          try await processor.loadTextEncoder(at: root.appendingPathComponent("Models/Compiled/CLIPText.mlmodelc"))
        }
      }
      let asset = AVURLAsset(url: root.appendingPathComponent("Media/\(kind.rawValue).mp4"))
      let generator = AVAssetImageGenerator(asset: asset)
      generator.appliesPreferredTrackTransform = true
      var foundObjects = false
      for second in (kind == .matching ? [1, 5, 9] : [1, 3, 5]) {
        let frame = try await generator.image(at: CMTime(seconds: Double(second), preferredTimescale: 600)).image
        let start = Date()
        let result = try await processor.process(frame, kind: kind)
        print("\(kind.rawValue) t=\(second)s: \(result.detections.count) boxes, processed=\(result.processed != nil), \(Date().timeIntervalSince(start))s")
        foundObjects = foundObjects || !result.detections.isEmpty
        if kind != .detection && kind != .matching { precondition(result.processed != nil) }
        if kind == .segmentation {
          precondition(result.regions.count >= 2, "Expected multiple semantic classes")
          print("Classes: " + result.regions.map(\.name).joined(separator: ", "))
        }
        if kind == .matching {
          precondition(result.matches.count == 3 && result.matches.allSatisfy { $0.similarity.isFinite })
          let best = result.matches.indices.max { result.matches[$0].similarity < result.matches[$1].similarity }!
          let expected = second / 4
          print("Matches: \(result.matches), best=\(best), expected=\(expected)")
          precondition(best == expected, "Wrong description for prototype scene")
        }
        if kind == .superResolution {
          precondition(result.processed?.width == 288 && result.processed?.height == 512)
          precondition(result.baseline?.width == 144 && result.baseline?.height == 256)
        }
        if second == 3 || (kind == .matching && second == 1) {
          try save(result.processed ?? result.source, to: destination.appendingPathComponent("\(kind.rawValue).png"))
          try save(result.source, to: destination.appendingPathComponent("\(kind.rawValue)-source.png"))
          if let baseline = result.baseline {
            try save(baseline, to: destination.appendingPathComponent("\(kind.rawValue)-baseline.png"))
          }
          print(result.detections.map { "\($0.label): \($0.bounds)" }.joined(separator: "\n"))
        }
      }
      if kind == .detection { precondition(foundObjects, "No objects found in any sampled frame") }
    }
  }

  static func save(_ image: CGImage, to url: URL) throws {
    guard let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
      throw DemoError.invalidOutput("PNG destination")
    }
    CGImageDestinationAddImage(output, image, nil)
    guard CGImageDestinationFinalize(output) else { throw DemoError.invalidOutput("PNG write") }
  }
}
