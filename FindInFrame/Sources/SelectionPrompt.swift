import CoreGraphics

/// Drawn coordinates are normalized to the frozen image, so preview size never changes the prompt.
struct DrawnOutline: Sendable {
  let bounds: CGRect

  init?(points: [CGPoint]) {
    guard points.count >= 3,
      points.allSatisfy({ $0.x.isFinite && $0.y.isFinite })
    else { return nil }
    let clamped = points.map { CGPoint(x: min(1, max(0, $0.x)), y: min(1, max(0, $0.y))) }
    let doubledArea = clamped.indices.reduce(CGFloat.zero) { sum, index in
      let next = clamped[(index + 1) % clamped.count]
      return sum + clamped[index].x * next.y - next.x * clamped[index].y
    }
    guard abs(doubledArea) >= 0.0004 else { return nil }
    let xs = clamped.map(\.x)
    let ys = clamped.map(\.y)
    guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max(),
      maxX - minX >= 0.02, maxY - minY >= 0.02
    else { return nil }
    bounds = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
  }
}

enum SelectionPrompt: Sendable {
  case point(CGPoint)
  case outline(DrawnOutline)
}

/// Persistent drawing feedback; GestureState reset discards only uncommitted strokes.
struct OutlineStroke {
  private(set) var points: [CGPoint] = []
  private(set) var isClosed = false

  mutating func update(start: CGPoint, location: CGPoint) {
    if isClosed { reset() }
    if points.isEmpty { points.append(start) }
    if let last = points.last, hypot(location.x - last.x, location.y - last.y) >= 0.002 {
      points.append(location)
      compactIfNeeded()
    }
  }

  private mutating func compactIfNeeded() {
    guard points.count >= 512 else { return }
    // Keep the bounding-box extremes because they determine MobileSAM's prompt.
    // Halving intermediate samples bounds drawing/rendering work during long strokes.
    let indices = points.indices
    var retained = Set(indices.filter { $0.isMultiple(of: 2) })
    retained.insert(points.count - 1)
    if let index = indices.min(by: { points[$0].x < points[$1].x }) { retained.insert(index) }
    if let index = indices.max(by: { points[$0].x < points[$1].x }) { retained.insert(index) }
    if let index = indices.min(by: { points[$0].y < points[$1].y }) { retained.insert(index) }
    if let index = indices.max(by: { points[$0].y < points[$1].y }) { retained.insert(index) }
    points = retained.sorted().map { points[$0] }
  }

  mutating func finish(at point: CGPoint) -> [CGPoint] {
    // An invalidated gesture must not submit an endpoint as a new selection.
    guard !points.isEmpty, !isClosed else { return [] }
    points.append(point)
    isClosed = true
    return points
  }

  mutating func gestureDidReset() {
    if !isClosed { reset() }
  }

  mutating func reset() {
    points.removeAll(keepingCapacity: false)
    isClosed = false
  }
}
