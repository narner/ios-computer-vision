// swift-tools-version: 6.0
import PackageDescription

// Portable geometry checks, independent of the model download.
let package = Package(
  name: "FindInFrameGeometry",
  platforms: [.macOS(.v14)],
  targets: [
    .target(name: "FindInFrameGeometry", path: "Sources",
      exclude: ["CameraService.swift", "CameraModel.swift", "DemoApp.swift", "SegmentationService.swift"],
      sources: ["ObjectMask.swift", "DemoError.swift", "SelectionPrompt.swift"]),
    .testTarget(name: "FindInFrameGeometryTests", dependencies: ["FindInFrameGeometry"], path: "Tests", exclude: ["Fixtures"])
  ]
)
