import CoreGraphics
import Foundation

/// Row-major, top-left-origin mask, in the exact captured image's pixel coordinates.
struct ObjectMask: Sendable, Identifiable {
  let id = UUID()
  private let alpha: Data
  private let maskWidth: Int
  private let maskHeight: Int
  var storageByteCount: Int { alpha.count }
  let width: Int
  let height: Int
  let bounds: CGRect

  init?(pixels: [Bool], width: Int, height: Int) {
    guard width > 0, height > 0, width <= Int.max / height,
      pixels.count == width * height
    else { return nil }
    self.init(alpha: Data(pixels.map { $0 ? 255 : 0 }), maskWidth: width,
      maskHeight: height, imageWidth: width, imageHeight: height)
  }

  /// Keep the model-resolution mask; map source pixels on demand instead of expanding it.
  init?(alpha: Data, maskWidth: Int, maskHeight: Int, imageWidth: Int, imageHeight: Int) {
    guard maskWidth > 0, maskHeight > 0, maskWidth <= Int.max / maskHeight,
      alpha.count == maskWidth * maskHeight, imageWidth > 0, imageHeight > 0,
      imageWidth <= Int.max / imageHeight / 4
    else { return nil }
    self.alpha = alpha
    self.maskWidth = maskWidth
    self.maskHeight = maskHeight
    width = imageWidth
    height = imageHeight
    var minX = imageWidth
    var minY = imageHeight
    var maxX = -1
    var maxY = -1
    // Each native mask pixel maps to a source-pixel interval under nearest-neighbor sampling.
    // Empty intervals are possible when the source image is smaller than the mask.
    for y in 0..<maskHeight {
      let y0 = max(0, Int(ceil(Double(y) * Double(imageHeight) / Double(maskHeight) - 0.5)))
      let y1 = min(imageHeight, Int(ceil(Double(y + 1) * Double(imageHeight) / Double(maskHeight) - 0.5)))
      guard y1 > y0 else { continue }
      for x in 0..<maskWidth where alpha[y * maskWidth + x] >= 128 {
        let x0 = max(0, Int(ceil(Double(x) * Double(imageWidth) / Double(maskWidth) - 0.5)))
        let x1 = min(imageWidth, Int(ceil(Double(x + 1) * Double(imageWidth) / Double(maskWidth) - 0.5)))
        guard x1 > x0 else { continue }
        minX = min(minX, x0); maxX = max(maxX, x1 - 1)
        minY = min(minY, y0); maxY = max(maxY, y1 - 1)
      }
    }
    guard maxX >= minX else { return nil }
    bounds = CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
  }

  private func selected(x: Int, y: Int) -> Bool {
    let sourceX = min(maskWidth - 1, Int((Double(x) + 0.5) * Double(maskWidth) / Double(width)))
    let sourceY = min(maskHeight - 1, Int((Double(y) + 0.5) * Double(maskHeight) / Double(height)))
    return alpha[sourceY * maskWidth + sourceX] >= 128
  }

  func contains(normalized point: CGPoint) -> Bool {
    guard point.x.isFinite, point.y.isFinite, point.x >= 0, point.y >= 0, point.x < 1, point.y < 1
    else { return false }
    return selected(x: Int(point.x * CGFloat(width)), y: Int(point.y * CGFloat(height)))
  }

  func overlay() throws -> CGImage {
    // The overlay is display-only. Its resolution never needs to exceed the model mask.
    let overlayWidth = min(width, maskWidth)
    let overlayHeight = min(height, maskHeight)
    var rgba = Data(count: overlayWidth * overlayHeight * 4)
    rgba.withUnsafeMutableBytes { storage in
      let bytes = storage.bindMemory(to: UInt8.self)
      for y in 0..<overlayHeight {
        for x in 0..<overlayWidth {
          let imageX = min(width - 1, Int((Double(x) + 0.5) * Double(width) / Double(overlayWidth)))
          let imageY = min(height - 1, Int((Double(y) + 0.5) * Double(height) / Double(overlayHeight)))
          if selected(x: imageX, y: imageY) {
            let i = (y * overlayWidth + x) * 4
            bytes[i] = 25; bytes[i + 1] = 105; bytes[i + 2] = 90; bytes[i + 3] = 120
          }
        }
      }
    }
    return try Self.image(bytes: rgba, width: overlayWidth, height: overlayHeight)
  }

  func cutout(from source: CGImage) throws -> CGImage {
    guard source.width == width, source.height == height,
      let cropped = source.cropping(to: bounds)
    else { throw DemoError.imageCreation }
    let cropWidth = Int(bounds.width)
    let cropHeight = Int(bounds.height)
    // Allocate only the cutout, never an additional full-photo RGBA buffer.
    var rgba = Data(count: cropWidth * cropHeight * 4)
    let rendered = rgba.withUnsafeMutableBytes { storage -> Bool in
      guard let context = CGContext(
        data: storage.baseAddress, width: cropWidth, height: cropHeight,
        bitsPerComponent: 8, bytesPerRow: cropWidth * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: Self.bitmapInfo)
      else { return false }
      context.draw(cropped, in: CGRect(x: 0, y: 0, width: cropWidth, height: cropHeight))
      let bytes = storage.bindMemory(to: UInt8.self)
      for y in 0..<cropHeight {
        for x in 0..<cropWidth where !selected(x: x + Int(bounds.minX), y: y + Int(bounds.minY)) {
          let i = (y * cropWidth + x) * 4
          bytes[i] = 0; bytes[i + 1] = 0; bytes[i + 2] = 0; bytes[i + 3] = 0
        }
      }
      return true
    }
    guard rendered else { throw DemoError.imageCreation }
    return try Self.image(bytes: rgba, width: cropWidth, height: cropHeight)
  }

  private static let bitmapInfo =
    CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue

  private static func image(bytes: Data, width: Int, height: Int) throws -> CGImage {
    guard let provider = CGDataProvider(data: bytes as CFData),
      let image = CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
        bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo), provider: provider,
        decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    else { throw DemoError.imageCreation }
    return image
  }
}
