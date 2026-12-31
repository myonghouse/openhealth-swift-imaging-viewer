import ViewerKit
import XCTest

final class WorkstationTests: XCTestCase {
  @MainActor func testVertexHistory() async throws {
    let a = Annotation(kind: .box, slice: 0, points: [.init(x: 2, y: 2), .init(x: 7, y: 7)])
    let store = try EditStore(
      document: .init(seriesUID: "1.2", dimensions: [10, 10, 2], annotations: [a]))
    var p = a.points
    p[1].x = 8
    try store.update(a, label: "m", points: p)
    XCTAssertThrowsError(try store.update(a, label: "", points: p))
    store.undo()
    XCTAssertEqual(store.document.annotations, [a])
    store.redo()
    XCTAssertEqual(store.document.annotations.first?.points, p)
  }
  func testIntensityAndExports() async throws {
    let study = try await Study.samples()
    let s = study.catalog.series[0]
    let stats = try await study.statistics(0, slices: 0...1)
    XCTAssertEqual(stats.count, 2 * s.dims[0] * s.dims[1])
    XCTAssertEqual(stats.bins.reduce(0, +), stats.count)
    let a = Annotation(kind: .box, slice: 0, points: [.init(x: 12, y: 20), .init(x: 22, y: 25)])
    let r = try await study.profile(0, annotation: a, slices: 0...2, range: -9999...9999)
    XCTAssertEqual(r.selected, 150)
    XCTAssertEqual(r.csv.split(separator: "\n").count, 4)
    for mode in Study.RegionMode.allCases {
      let image = try await study.regionImage(
        0, annotation: a, slices: 0...2, range: -9999...9999, ellipse: true, mode: mode,
        display: Display())
      if mode == .volume {
        XCTAssertEqual(image.count, 256 * 256 * 4)
      } else if mode == .stl {
        XCTAssertGreaterThan(image.count, 84)
      } else {
        XCTAssertEqual(image.count, s.dims[0] * s.dims[1] * 4)
      }
    }
    for format in Study.PixelFormat.allCases {
      let bytes = try await study.sourcePixels(0, slice: 0, format: format)
      XCTAssertFalse(bytes.isEmpty)
      if format == .raw { XCTAssertEqual(bytes.count, s.dims[0] * s.dims[1] * 4) }
    }
    var d = Display()
    d.size = 96
    d.mesh = true
    d.smooth = 0
    let frame = try await study.render(0, plane: .volume, index: 0, display: d)
    XCTAssertEqual(frame.pixels.count, 96 * 96 * 4)
    _ = try await study.pick(0, plane: .volume, u: 0.5, v: 0.5, display: d)
  }
  func testVerifiedIngestionAndFiles() async throws {
    let bytes = try SecondaryCapture.encode(
      rgba: Data(repeating: 255, count: 32 * 32 * 4), width: 32, height: 32)
    let fields = try await DICOMFiles.metadata(bytes)
    func uid(_ group: UInt16, _ tag: UInt16) throws -> String {
      try XCTUnwrap(fields.first { $0.tag == [group, tag] }?.value)
    }
    let study = try uid(32, 13)
    let series = try uid(32, 14)
    let instance = try uid(8, 24)
    let field = try XCTUnwrap(fields.first { $0.keyword == "PatientName" })
    let edited = try await DICOMFiles.editedCopy(bytes, field: field, value: "Synthetic")
    let changed = try await DICOMFiles.metadata(edited)
    XCTAssertEqual(changed.first { $0.tag == field.tag }?.value, "Synthetic")
    let result = try await Study.verifiedSeries(study: study, series: series, instances: [instance])
    { _ in bytes }
    XCTAssertEqual(result.catalog.series.count, 1)
    do {
      _ = try await Study.verifiedSeries(study: study, series: series, instances: ["1.2.3"]) { _ in
        bytes
      }
      XCTFail("Wrong SOP accepted")
    } catch {}
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try bytes.write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let original = try await Study.open([file])
    do {
      _ = try await original.addingHistory([file])
      XCTFail("Duplicate accepted")
    } catch {}
    let second = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try SecondaryCapture.encode(
      rgba: Data(repeating: 125, count: 32 * 32 * 4), width: 32, height: 32
    ).write(to: second)
    defer { try? FileManager.default.removeItem(at: second) }
    let appended = try await original.addingHistory([second])
    XCTAssertEqual(appended.catalog.series.count, 2)
    XCTAssertEqual(appended.catalog.series[0].reference, original.catalog.series[0].reference)
    XCTAssertTrue(appended.isSource(file) && appended.isSource(second))
    let zip = try await DICOMFiles.archive([file])
    XCTAssertTrue(zip.starts(with: [80, 75]))
  }
}
