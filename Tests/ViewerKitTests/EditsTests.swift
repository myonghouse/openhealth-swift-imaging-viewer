import Foundation
import XCTest

@testable import ViewerKit

final class GeometryTests: XCTestCase {
  func testPhysicalMeasurements() {
    let a = EditPoint(x: 0, y: 0)
    let b = EditPoint(x: 3, y: 4)
    XCTAssertEqual(Geometry.distance(a, b), 5)
    XCTAssertEqual(Geometry.distance(a, b, spacing: [2, 1, 3]), sqrt(52), accuracy: 0.000001)
    XCTAssertEqual(Geometry.boxArea(a, b, spacing: [2, 3, 1]), 72)
    XCTAssertEqual(Geometry.pathLength([a, b, a]), 10)
    XCTAssertEqual(
      Geometry.angle(EditPoint(x: 1, y: 0), a, EditPoint(x: 0, y: 1))!, 90, accuracy: 0.000001)
    XCTAssertNil(Geometry.angle(a, a, b))
  }
}

@MainActor final class EditsTests: XCTestCase {
  private func store() throws -> EditStore {
    try EditStore(seriesUID: "synthetic.1", dimensions: [16, 16, 3], spacing: [0.5, 1, 2])
  }
  private func annotation(_ kind: AnnotationKind = .line) -> Annotation {
    let count: Int
    switch kind {
    case .label: count = 1
    case .angle: count = 3
    default: count = 2
    }
    return Annotation(
      kind: kind, slice: 1, points: (0..<count).map { EditPoint(x: Double($0 + 1), y: 2) })
  }
  func testAllAnnotationsAndHistory() async throws {
    let s = try store()
    for kind in AnnotationKind.allCases { try s.add(annotation(kind)) }
    let original = s.document
    XCTAssertEqual(original.annotations.count, 5)
    s.remove(original.annotations[2].id)
    XCTAssertEqual(s.document.annotations.count, 4)
    s.undo()
    XCTAssertEqual(s.document, original)
    s.undo()
    XCTAssertEqual(s.document.annotations.count, 4)
    s.redo()
    XCTAssertEqual(s.document, original)
    s.undo()
    try s.add(annotation())
    XCTAssertFalse(s.canRedo)
  }
  func testContinuousBrushAndEraseHistory() async throws {
    let s = try store()
    try s.paint(
      BrushStroke(slice: 1, points: [EditPoint(x: 2, y: 5), EditPoint(x: 12, y: 5)], radius: 1))
    let painted = s.maskData()
    XCTAssertEqual(painted.count, 16 * 16 * 3)
    for x in 2...12 { XCTAssertEqual(painted[256 + 5 * 16 + x], 1) }
    XCTAssertEqual(painted[5 * 16 + 5], 0)
    try s.paint(BrushStroke(slice: 1, points: [EditPoint(x: 6, y: 5)], radius: 1, erase: true))
    XCTAssertEqual(s.maskData()[256 + 5 * 16 + 6], 0)
    s.undo()
    XCTAssertEqual(s.maskData(), painted)
    s.undo()
    XCTAssertEqual(s.maskData(), Data(count: 768))
    s.redo()
    XCTAssertEqual(s.maskData(), painted)
    s.redo()
    XCTAssertEqual(s.maskData()[256 + 5 * 16 + 6], 0)
  }
  func testOverlappingStrokeUndoPreservesEarlierPixels() async throws {
    let s = try store()
    try s.paint(BrushStroke(slice: 0, points: [EditPoint(x: 4, y: 4)], radius: 2))
    let first = s.maskData()
    try s.paint(BrushStroke(slice: 0, points: [EditPoint(x: 5, y: 4)], radius: 2))
    s.undo()
    XCTAssertEqual(s.maskData(), first)
    s.redo()
    XCTAssertGreaterThan(s.maskData().filter { $0 == 1 }.count, first.filter { $0 == 1 }.count)
  }
  func testClipAndRoundTrip() async throws {
    let source = try store()
    try source.add(annotation(.label))
    try source.paint(
      BrushStroke(slice: 2, points: [EditPoint(x: -3, y: 0), EditPoint(x: 3, y: 0)], radius: 2))
    XCTAssertNotNil(source.maskSlice(2))
    XCTAssertNil(source.maskSlice(0))
    let data = try source.encoded()
    let destination = try store()
    try destination.load(data, expectedSeriesUID: "synthetic.1")
    XCTAssertEqual(destination.document, source.document)
    XCTAssertEqual(destination.maskData(), source.maskData())
    XCTAssertFalse(destination.canUndo)
    XCTAssertFalse(destination.canRedo)
  }
  func testInvalidLoadIsAtomic() async throws {
    let s = try store()
    try s.paint(BrushStroke(slice: 0, points: [EditPoint(x: 3, y: 3)], radius: 1))
    let before = try s.encoded()
    let mask = s.maskData()
    var invalid = s.document
    invalid.strokes[0].slice = 10
    let encoded = try JSONEncoder().encode(invalid)
    XCTAssertThrowsError(try s.load(encoded, expectedSeriesUID: "synthetic.1"))
    XCTAssertThrowsError(try s.load(before, expectedSeriesUID: "another"))
    XCTAssertThrowsError(try s.load(Data("{}".utf8), expectedSeriesUID: "synthetic.1"))
    XCTAssertEqual(try s.encoded(), before)
    XCTAssertEqual(s.maskData(), mask)
    XCTAssertTrue(s.canUndo)
  }
  func testGeometryAndAllocationLimits() async throws {
    XCTAssertThrowsError(try EditStore(seriesUID: "x", dimensions: [8192, 8192, 8192]))
    XCTAssertThrowsError(try EditStore(seriesUID: "x", dimensions: [16, 16]))
    XCTAssertThrowsError(
      try EditStore(seriesUID: "x", dimensions: [16, 16, 3], spacing: [1, 0, 1]))
    let s = try store()
    var invalid = annotation()
    invalid.points[0].x = .nan
    XCTAssertThrowsError(try s.add(invalid))
    XCTAssertThrowsError(
      try s.paint(BrushStroke(slice: -1, points: [EditPoint(x: 1, y: 1)], radius: 1)))
    XCTAssertThrowsError(try s.paint(BrushStroke(slice: 0, points: [], radius: 1)))
    XCTAssertThrowsError(
      try s.paint(BrushStroke(slice: 0, points: [EditPoint(x: 1, y: 1)], radius: 10000)))
    XCTAssertTrue(s.document.strokes.isEmpty)
  }
  func testRepeatedNoOpAndRemoveHistory() async throws {
    let s = try store()
    let stroke = BrushStroke(slice: 0, points: [EditPoint(x: 4, y: 4)], radius: 1)
    try s.paint(stroke)
    let first = s.maskData()
    try s.paint(stroke)
    s.undo()
    XCTAssertEqual(s.maskData(), first)
    s.undo()
    XCTAssertEqual(s.maskData(), Data(count: 768))
    let a = annotation()
    try s.add(a)
    s.remove(a.id)
    s.undo()
    XCTAssertEqual(s.document.annotations, [a])
    s.redo()
    XCTAssertTrue(s.document.annotations.isEmpty)
  }
}
