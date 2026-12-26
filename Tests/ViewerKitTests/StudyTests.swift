import XCTest

@testable import ViewerKit

final class StudyTests: XCTestCase {
  func testSpatialMapping() {
    let dims = [20, 30, 40]
    let position = [5, 10, 20]
    for plane in [Plane.axial, .sagittal, .coronal] {
      let p = plane.point(position, dims: dims)
      XCTAssertEqual(plane.locate(p, in: position, dims: dims), position)
      XCTAssertEqual(p.y, plane == .axial ? 10 : 19)
    }
    XCTAssertEqual(Plane.sagittal.locate(.zero, in: position, dims: dims), [5, 0, 39])
  }
  func testSeriesRenderingAndROI() async throws {
    let study = try await Study.samples(modalities: true)
    let s = study.catalog.series[0]
    XCTAssertEqual(study.catalog.series.map(\.modality), ["CT", "PT", "DX", "MR", "MR"])
    XCTAssertTrue(s.stack)
    XCTAssertTrue(s.peers.contains(1))
    XCTAssertFalse(study.catalog.series[2].stack)
    var d = Display()
    d.size = 128
    for plane in Plane.allCases {
      let f = try await study.render(0, plane: plane, index: s.middle[plane.axes[2]], display: d)
      XCTAssertEqual(f.image.width, plane.projection ? d.size : s.dims[plane.axes[0]])
      XCTAssertEqual(f.image.height, plane.projection ? d.size : s.dims[plane.axes[1]])
    }
    let w = try await study.autoWindow(0, index: 80)
    XCTAssertGreaterThan(w.width, 0)
    let probe = try await study.probe(
      0, plane: .axial, index: 80, points: [CGPoint(x: 112, y: 88), CGPoint(x: 126, y: 88)])
    XCTAssertGreaterThan(try XCTUnwrap(probe.roi?.count), 1)
    d.slab = 2
    _ = try await study.render(0, plane: .coronal, index: 80, display: d)
    d.slab = 0
    d.peer = 1
    _ = try await study.render(0, plane: .axial, index: 80, display: d)
  }
  func testDICOMCaptureRoundTrip() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    var pixels = Data()
    for i in 0..<256 { pixels.append(contentsOf: [UInt8(i), UInt8(255 - i), 80, 255]) }
    let dcm = try SecondaryCapture.encode(rgba: pixels, width: 16, height: 16)
    try dcm.write(to: dir.appendingPathComponent("image.dcm"))
    try Data("unrelated".utf8).write(to: dir.appendingPathComponent("readme.txt"))
    let s = try await Study.open([dir])
    XCTAssertTrue(s.isSource(dir.appendingPathComponent("image.dcm")))
    XCTAssertFalse(s.isSource(dir.appendingPathComponent("new.dcm")))
    XCTAssertEqual(s.catalog.skipped, 1)
    XCTAssertEqual(s.catalog.series[0].dims, [16, 16, 1])
    let frame = try await s.render(0, plane: .axial, index: 0, display: Display())
    XCTAssertTrue(frame.pixels == pixels)
  }
  func testMaskAlignmentAndSTL() async throws {
    let study = try await Study.samples()
    let s = study.catalog.series[0]
    XCTAssertNotEqual(s.reference, study.catalog.series[1].reference)
    var mask = Data(count: s.dims.reduce(1, *))
    for z in 76...84 {
      for y in 80...96 { for x in 104...120 { mask[(z * s.dims[1] + y) * s.dims[0] + x] = 1 } }
    }
    try await study.mask(mask, series: 0)
    var d = Display()
    for p in [Plane.axial, .coronal, .sagittal] {
      d.segment = false
      let i = s.middle[p.axes[2]]
      let point = p.point(s.middle, dims: s.dims)
      let plain = try await study.render(0, plane: p, index: i, display: d)
      d.segment = true
      let overlay = try await study.render(0, plane: p, index: i, display: d)
      let pos = 4 * (Int(point.y) * overlay.image.width + Int(point.x))
      XCTAssertNotEqual(plain.pixels[pos..<pos + 3], overlay.pixels[pos..<pos + 3])
      XCTAssertEqual(plain.pixels.prefix(4), overlay.pixels.prefix(4))
    }
    let mesh = try await study.surface(0, display: d, stride: 1)
    _ = try SurfaceMesh.parseSTL(mesh)
  }
}
