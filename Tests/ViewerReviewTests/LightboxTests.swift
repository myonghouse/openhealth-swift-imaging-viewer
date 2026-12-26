import XCTest

@testable import ImagingViewer

final class LightboxTests: XCTestCase {
  func testCenteredAdjacentSlicesAtBothEdges() {
    XCTAssertEqual(LightboxRange.indices(total: 40, anchor: 20, columns: 3), 16..<25)
    XCTAssertEqual(LightboxRange.indices(total: 40, anchor: 0, columns: 3), 0..<9)
    XCTAssertEqual(LightboxRange.indices(total: 40, anchor: 39, columns: 3), 31..<40)
    XCTAssertEqual(LightboxRange.indices(total: 40, anchor: 20, columns: 2), 19..<23)
  }

  func testShortAndEmptySeriesContainNoInventedSlices() {
    XCTAssertEqual(LightboxRange.indices(total: 0, anchor: 0, columns: 3), 0..<0)
    XCTAssertEqual(LightboxRange.indices(total: -1, anchor: 10, columns: 2), 0..<0)
    XCTAssertEqual(LightboxRange.indices(total: 1, anchor: 100, columns: 3), 0..<1)
    XCTAssertEqual(LightboxRange.indices(total: 3, anchor: -10, columns: 2), 0..<3)
  }

  func testPagingClampsAndVisitsFinalSlice() {
    XCTAssertEqual(LightboxRange.shift(total: 40, anchor: 20, columns: 3, pages: 1), 29)
    XCTAssertEqual(LightboxRange.shift(total: 40, anchor: 38, columns: 3, pages: 1), 39)
    XCTAssertEqual(LightboxRange.shift(total: 40, anchor: 2, columns: 2, pages: -1), 0)
    XCTAssertEqual(LightboxRange.shift(total: 0, anchor: 2, columns: 3, pages: 1), 0)
  }

  func testEverySelectedSliceAppearsExactlyOnce() {
    for columns in [2, 3] {
      for count in 1...45 {
        for selected in 0..<count {
          let range = LightboxRange.indices(total: count, anchor: selected, columns: columns)
          XCTAssertTrue(range.contains(selected))
          XCTAssertEqual(range.count, min(count, columns * columns))
          XCTAssertGreaterThanOrEqual(range.lowerBound, 0)
          XCTAssertLessThanOrEqual(range.upperBound, count)
        }
      }
    }
  }
}
