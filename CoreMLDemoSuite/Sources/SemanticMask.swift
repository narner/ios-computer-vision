import CoreGraphics
import Foundation

struct SemanticRegion: Sendable {
  let classID: Int
  let name: String
  let anchor: CGPoint // top-left normalized coordinates
  let fraction: Float
}

enum SemanticMask {
  static func color(_ classID: Int) -> [UInt8] {
    // Spread IDs around the hue wheel instead of cycling a tiny palette, which
    // gave the person and floor exactly the same color in the prototype.
    let hue = Double((classID * 137) % 360) / 60
    let x = 1 - abs(hue.truncatingRemainder(dividingBy: 2) - 1)
    let rgb: [Double]
    switch Int(hue) {
    case 0: rgb = [1, x, 0]
    case 1: rgb = [x, 1, 0]
    case 2: rgb = [0, 1, x]
    case 3: rgb = [0, x, 1]
    case 4: rgb = [x, 0, 1]
    default: rgb = [1, 0, x]
    }
    return rgb.map { UInt8(($0 * 0.8 + 0.2) * 255) }
  }

  static func make(classes: [Int], width: Int, height: Int, labels: [String]) throws
    -> (image: CGImage, regions: [SemanticRegion]) {
    guard width > 0, height > 0, classes.count == width * height else {
      throw DemoError.invalidOutput("Semantic mask dimensions")
    }
    let palette = labels.indices.map { color($0) }
    var bytes = [UInt8](repeating: 0, count: classes.count * 4)
    var counts: [Int: Int] = [:], sumX: [Int: Int] = [:], sumY: [Int: Int] = [:]
    for (i, id) in classes.enumerated() {
      guard labels.indices.contains(id), labels[id] != "--" else { continue }
      let rgb = palette[id]
      bytes[i * 4] = rgb[0]; bytes[i * 4 + 1] = rgb[1]; bytes[i * 4 + 2] = rgb[2]
      bytes[i * 4 + 3] = 255
      counts[id, default: 0] += 1; sumX[id, default: 0] += i % width; sumY[id, default: 0] += i / width
    }
    guard let provider = CGDataProvider(data: Data(bytes) as CFData),
          let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent) else {
      throw DemoError.invalidOutput("Semantic overlay image")
    }
    let regions = counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
      .filter { Float($0.value) / Float(classes.count) >= 0.025 }.prefix(6).map { id, count in
        SemanticRegion(classID: id, name: labels[id],
          anchor: CGPoint(x: Double(sumX[id]!) / Double(count * width),
                          y: Double(sumY[id]!) / Double(count * height)),
          fraction: Float(count) / Float(classes.count))
      }
    return (image, regions)
  }
}
