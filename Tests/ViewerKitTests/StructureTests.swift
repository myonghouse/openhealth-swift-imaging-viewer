import XCTest

@testable import ViewerKit

final class StructureTests: XCTestCase {
  func testPhantomCT() async throws {
    let study = try await Study.samples()
    for n in [0, 1] {
      let result = try await study.structures(n, lower: 66, upper: 145)
      let round = try XCTUnwrap(
        result.items.first {
          $0.shape == .rounded && abs($0.anchor.x - 67) <= 1 && abs($0.anchor.y - 105) <= 1
        })
      XCTAssertEqual(round.anchor.z, 80)
      XCTAssertTrue(result.items.contains { $0.shape == .tubular && $0.path.count > 20 })
    }
  }
  func testPhantomMRA() async throws {
    let study = try await Study.samples(modalities: true)
    let result = try await study.structures(3, lower: 475, upper: 1600)
    let tube = try XCTUnwrap(result.items.first { $0.shape == .tubular })
    for (a, b) in zip(tube.path, tube.path.dropFirst()) {
      XCTAssertEqual(abs(a.x - b.x) + abs(a.y - b.y) + abs(a.z - b.z), 1)
    }
    do {
      _ = try await study.structures(2, lower: 0, upper: 1000)
      XCTFail("Projection is not a stack")
    } catch ViewerError.geometry {}
  }
  func testLinesAndEdges() throws {
    var data = [UInt8](repeating: 0, count: 32 * 32 * 32)
    for i in 2...28 { data[(i * 32 + 14) * 32 + 8] = 1 }
    let r = try StructureSearch.scan(
      binary: data, dims: [32, 32, 32], spacing: [1, 1, 1], lower: 1, upper: 2)
    XCTAssertEqual(r.items.count, 1)
    XCTAssertEqual(r.items.first?.shape, .linear)
    XCTAssertEqual(r.items.first?.path.count, 27)
  }
  func testMapping() async throws {
    let study = try await Study.samples()
    let s = study.catalog.series[0]
    let data = try await study.surface(0, display: Display())
    let mesh = try SurfaceMesh.parseSTL(data)
    for p in [GridPoint(0, 0, 0), GridPoint(66, 102, 77), GridPoint(223, 175, 159)] {
      XCTAssertEqual(mesh.voxel(at: p.mm(s.spacing) - mesh.gridOffset, series: s), p)
    }
    XCTAssertNil(mesh.voxel(at: SIMD3(repeating: 1e6), series: s))
  }

  func testRayMatchesVisibleObject() async throws {
    let study = try await Study.samples()
    var d = Display()
    d.yaw = 0
    d.pitch = 0
    d.size = 401
    d.threshold = 60
    d.upper = 150
    let hit = try await study.pick(0, plane: .volume, u: 0.5, v: 0.5, display: d)
    let p = try XCTUnwrap(hit)
    XCTAssertEqual(p.x, 112)
    XCTAssertEqual(p.z, 80)
    let probe = try await study.probe(
      0, plane: .axial, index: p.z, points: [CGPoint(x: p.x, y: p.y)])
    XCTAssertTrue((60...150).contains(probe.value))
    let miss = try await study.pick(0, plane: .volume, u: 0, v: 0, display: d)
    XCTAssertNil(miss)
    for (yaw, pitch) in [(18.0, 10.0), (90.0, 0.0), (-85.0, 25.0)] {
      d.yaw = yaw
      d.pitch = pitch
      d.width = 4000
      d.center = 1000
      let mip = try await study.render(0, plane: .mip, index: 0, display: d)
      let voxel = try await study.pick(0, plane: .mip, u: 0.5, v: 0.5, display: d)
      let peak = try XCTUnwrap(voxel)
      let slice = try await study.render(0, plane: .axial, index: peak.z, display: d)
      XCTAssertEqual(mip.pixels[4 * (200 * 401 + 200)], slice.pixels[4 * (peak.y * 224 + peak.x)])
    }
  }
  func testSliceOverlayForRadiograph() async throws {
    let study = try await Study.samples(modalities: true)
    let s = study.catalog.series[2]
    var d = Display()
    d.center = s.window[0]
    d.width = s.window[1]
    let original = try await study.render(2, plane: .axial, index: 0, display: d)
    var mask = Data(count: s.dims[0] * s.dims[1])
    mask[10] = 1
    let marked = try await study.render(2, plane: .axial, index: 0, display: d, sliceMask: mask)
    XCTAssertEqual(marked.pixels[40], original.pixels[40] / 2 + 122)
    XCTAssertEqual(marked.pixels[41], original.pixels[41] / 2 + 54)
    XCTAssertEqual(marked.pixels.prefix(40), original.pixels.prefix(40))
  }
  func testCancellationDuringSearch() async throws {
    let study = try await Study.samples()
    let task = Task { try await study.structures(0, lower: 0, upper: 100) }
    task.cancel()
    do {
      _ = try await task.value
      XCTFail("cancelled")
    } catch is CancellationError {}
  }
}
