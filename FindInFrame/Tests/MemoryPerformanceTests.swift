#if os(iOS)
import CoreGraphics
import Darwin
import Foundation
import Testing
@testable import FindInFrame

/// Device footprint diagnostic for image processing only, excluding capture and Core ML.
@Test func repeatedHighResolutionCutoutsReportFootprint() throws {
  func footprint() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    return result == KERN_SUCCESS ? info.phys_footprint : 0
  }
  let context = try #require(CGContext(data: nil, width: 4000, height: 3000,
    bitsPerComponent: 8, bytesPerRow: 16000, space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
  context.setFillColor(CGColor(red: 0.8, green: 0.3, blue: 0.1, alpha: 1))
  context.fill(CGRect(x: 0, y: 0, width: 4000, height: 3000))
  let source = try #require(context.makeImage())
  let baseline = footprint()
  var peak = baseline
  var checkpoints: [UInt64] = []
  for _ in 0..<12 {
    try autoreleasepool {
      var alpha = Data(count: 1000 * 750)
      for y in 250..<500 {
        for x in 375..<625 { alpha[y * 1000 + x] = 255 }
      }
      let mask = try #require(ObjectMask(alpha: alpha, maskWidth: 1000, maskHeight: 750,
        imageWidth: 4000, imageHeight: 3000))
      let overlay = try mask.overlay()
      let cutout = try mask.cutout(from: source)
      #expect(cutout.width == 1000 && cutout.height == 1000)
      #expect(overlay.width == 1000 && overlay.height == 750)
      withExtendedLifetime((mask, overlay, cutout)) { peak = max(peak, footprint()) }
    }
    checkpoints.append(footprint())
  }
  print("MASK_PIPELINE_FOOTPRINT baseline=\(baseline) sampledPeak=\(peak) afterEachCycle=\(checkpoints)")
  // Footprint is diagnostic: allocator/Core Graphics caches make a fixed byte threshold brittle.
  #expect(baseline > 0 && checkpoints.count == 12)
}
#endif
