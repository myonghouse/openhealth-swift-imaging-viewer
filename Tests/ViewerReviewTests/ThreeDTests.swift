import ViewerKit
import XCTest

@testable import ImagingViewer

@MainActor final class ThreeDTests: XCTestCase {
  func testFocusAndSeriesSwitch() async throws {
    let m = Studio()
    m.sample = true
    m.study = try await Study.samples()
    m.select(0)
    m.finder.search(in: m)
    for _ in 0..<1000 where m.finder.busy { try await Task.sleep(for: .milliseconds(20)) }
    let item = try XCTUnwrap(m.finder.report?.items.first { $0.shape == .rounded })
    m.inspect(item)
    XCTAssertEqual(m.layout, .surface)
    XCTAssertEqual(m.xyz, [67, 105, 80])
    m.center(item.anchor, jump: true)
    XCTAssertEqual(m.layout, .grid)
    XCTAssertTrue(m.crosshair)
    XCTAssertEqual(m.xyz, item.anchor.coordinates)
    m.select(1)
    XCTAssertNil(m.finder.selected)
    XCTAssertNil(m.finder.report)
    XCTAssertNil(m.finder.point)
  }
  func testInterruptedSearchCannotPublish() async throws {
    let m = Studio()
    m.sample = true
    m.study = try await Study.samples()
    m.select(0)
    m.finder.search(in: m)
    m.select(1)
    XCTAssertFalse(m.finder.busy)
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertNil(m.finder.report)
  }
  func testProbeAndPickIsolation() async throws {
    let m = Studio()
    m.sample = true
    m.study = try await Study.samples()
    m.select(0)
    m.setLayout(.volume)
    m.pick(.volume, u: 0.5, v: 0.5)
    m.select(1)
    await m.picking?.value
    XCTAssertNil(m.finder.point)
    XCTAssertEqual(m.xyz, m.series?.middle)
  }
}
