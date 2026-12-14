import CoreGraphics
import Testing

#if canImport(FindInFrameGeometry)
  @testable import FindInFrameGeometry
#else
  @testable import FindInFrame
#endif

@Test func outlineKeepsNormalizedBounds() throws {
  let outline = try #require(
    DrawnOutline(points: [
      CGPoint(x: 0.2, y: 0.3), CGPoint(x: 0.8, y: 0.3),
      CGPoint(x: 0.8, y: 0.7), CGPoint(x: 0.2, y: 0.7),
    ]))
  #expect(abs(outline.bounds.minX - 0.2) < 0.0001)
  #expect(abs(outline.bounds.minY - 0.3) < 0.0001)
  #expect(abs(outline.bounds.width - 0.6) < 0.0001)
  #expect(abs(outline.bounds.height - 0.4) < 0.0001)
}

@Test func outlineRejectsLinesAndInvalidPoints() {
  #expect(DrawnOutline(points: []) == nil)
  #expect(DrawnOutline(points: [.zero, CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 1)]) == nil)
  #expect(
    DrawnOutline(points: [.zero, CGPoint(x: CGFloat.nan, y: 0.5), CGPoint(x: 1, y: 1)]) == nil)
  #expect(
    DrawnOutline(points: [.zero, CGPoint(x: 0.001, y: 0), CGPoint(x: 0.001, y: 0.001)]) == nil)
}

@Test func cancelledStrokeDoesNotContaminateNextSelection() throws {
  var stroke = OutlineStroke()
  stroke.update(start: .zero, location: CGPoint(x: 0.1, y: 0.1))
  stroke.gestureDidReset() // System interruption does not call onEnded.
  #expect(stroke.points.isEmpty)
  #expect(!stroke.isClosed)

  let start = CGPoint(x: 0.6, y: 0.6)
  stroke.update(start: start, location: CGPoint(x: 0.9, y: 0.6))
  stroke.update(start: start, location: CGPoint(x: 0.9, y: 0.9))
  let outline = try #require(DrawnOutline(points: stroke.finish(at: CGPoint(x: 0.6, y: 0.9))))
  #expect(outline.bounds.minX == 0.6)
  #expect(outline.bounds.minY == 0.6)
}

@Test func completedStrokeSurvivesGestureResetUntilReplaced() {
  var stroke = OutlineStroke()
  stroke.update(start: .zero, location: CGPoint(x: 0.5, y: 0))
  let completed = stroke.finish(at: CGPoint(x: 0.5, y: 0.5))
  stroke.gestureDidReset()
  #expect(stroke.isClosed)
  #expect(stroke.points == completed)
  let nextStart = CGPoint(x: 0.8, y: 0.8)
  stroke.update(start: nextStart, location: CGPoint(x: 0.9, y: 0.9))
  #expect(!stroke.isClosed)
  #expect(stroke.points.first == nextStart)
  #expect(stroke.points.count == 2)
}

@Test func invalidatedStrokeCannotSubmitLateEnd() {
  var stroke = OutlineStroke()
  stroke.update(start: .zero, location: CGPoint(x: 0.5, y: 0))
  stroke.reset() // Frame, scene, or mode changed while the finger was down.
  #expect(stroke.finish(at: CGPoint(x: 0.5, y: 0.5)).isEmpty)
  #expect(!stroke.isClosed)
}


@Test func longStrokeIsBoundedWithoutLosingPromptExtremes() throws {
  var stroke = OutlineStroke()
  let start = CGPoint(x: 0.5, y: 0.5)
  stroke.update(start: start, location: CGPoint(x: 0.01, y: 0.4))
  stroke.update(start: start, location: CGPoint(x: 0.99, y: 0.6))
  stroke.update(start: start, location: CGPoint(x: 0.4, y: 0.02))
  stroke.update(start: start, location: CGPoint(x: 0.6, y: 0.98))
  for index in 0..<10_000 {
    let angle = CGFloat(index) * 0.1
    stroke.update(start: start, location: CGPoint(x: 0.5 + cos(angle) * 0.2, y: 0.5 + sin(angle) * 0.2))
    #expect(stroke.points.count < 512)
  }
  #expect(stroke.points.first == start)
  #expect(stroke.points.map(\.x).min() == 0.01)
  #expect(stroke.points.map(\.x).max() == 0.99)
  #expect(stroke.points.map(\.y).min() == 0.02)
  #expect(stroke.points.map(\.y).max() == 0.98)
}
