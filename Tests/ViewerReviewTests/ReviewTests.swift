import ViewerKit
import XCTest

@testable import ImagingViewer

@MainActor
final class ReviewTests: XCTestCase {
  private func workspace() async throws -> Studio {
    let studio = Studio()
    studio.study = try await Study.samples()
    studio.select(0)
    return studio
  }
  private var pt: CGPoint { CGPoint(x: 24, y: 38) }

  func testG1EveryPlaneCorners() async {
    let dims = [4, 11, 37]
    for p in [Plane.axial, .coronal, .sagittal] {
      for x in [0, 3] {
        for y in [0, 10] {
          for z in [0, 36] {
            let v = [x, y, z]
            var anchor = [0, 0, 0]
            anchor[p.axes[2]] = v[p.axes[2]]
            XCTAssertEqual(p.locate(p.point(v, dims: dims), in: anchor, dims: dims), v)
          }
        }
      }
    }
  }
  func testG2ZoomPanRoundTrip() async throws {
    let model = try await workspace()
    let s = try XCTUnwrap(model.series)
    for p in [Plane.axial, .coronal, .sagittal] {
      let m = Mapping(
        size: CGSize(width: 540, height: 321), series: s, plane: p, zoom: 3.4,
        offset: CGSize(width: -50, height: 76))
      let q = m.voxel(m.view(pt))
      XCTAssertEqual(q.x, pt.x, accuracy: 1e-8)
      XCTAssertEqual(q.y, pt.y, accuracy: 1e-8)
    }
  }
  func testG3AnisotropicAspect() async throws {
    let m = try await workspace()
    let s = try XCTUnwrap(m.series)
    XCTAssertEqual(s.aspect(.coronal), 224.0 * 1.5 / (160.0 * 1.8), accuracy: 0.0001)
    XCTAssertEqual(s.aspect(.sagittal), 176.0 * 1.5 / (160.0 * 1.8), accuracy: 0.0001)
  }
  func testG4NoProbeOnProjection() async throws {
    let m = try await workspace()
    m.read([pt], plane: .mip)
    XCTAssertTrue(m.probePath.isEmpty)
  }
  func testG5UnslicedProbe() async throws {
    let m = try await workspace()
    m.display.slab = 8
    m.choose(.probe)
    XCTAssertEqual(m.display.slab, 0)
  }
  func testE1EraseEmptySliceRoundTrip() async throws {
    let s = try EditStore(seriesUID: "a", dimensions: [4096, 4096, 5])
    for i in 0..<5 {
      try s.paint(BrushStroke(slice: i, points: [EditPoint(x: 2, y: 2)], radius: 1, erase: true))
    }
    let file = try s.encoded()
    try s.load(file, expectedSeriesUID: "a")
    XCTAssertNil(s.maskSlice(4))
  }
  func testE2HistoryBranch() async throws {
    let s = try EditStore(seriesUID: "a", dimensions: [16, 16, 1])
    let a = Annotation(kind: .label, slice: 0, points: [EditPoint(x: 2, y: 2)], label: "test")
    try s.add(a)
    s.undo()
    try s.add(a)
    XCTAssertFalse(s.canRedo)
    s.redo()
    XCTAssertEqual(s.document.annotations, [a])
  }
  func testE3CannotOverrideCurrentSeries() async throws {
    let s = try EditStore(seriesUID: "a", dimensions: [16, 16, 1])
    let other = try EditStore(seriesUID: "b", dimensions: [16, 16, 1])
    XCTAssertThrowsError(try s.load(other.encoded(), expectedSeriesUID: "b"))
    XCTAssertEqual(s.document.seriesUID, "a")
  }
  func testE4EraseRestoresEmptyState() async throws {
    let m = try await workspace()
    m.choose(.brush)
    m.edit([pt])
    XCTAssertTrue(m.hasMask)
    m.choose(.erase)
    m.edit([pt])
    XCTAssertFalse(m.hasMask)
    m.change { $0.undo() }
    XCTAssertTrue(m.hasMask)
  }
  func testE5UndoEmptyIsClean() async throws {
    let m = try await workspace()
    m.change { $0.undo() }
    XCTAssertTrue(m.dirty.isEmpty)
  }
  func testP1RapidProbeSwitch() async throws {
    let m = try await workspace()
    m.choose(.probe)
    for _ in 0..<10 { m.read([pt], plane: .axial) }
    m.select(1)
    await m.probing?.value
    XCTAssertNil(m.probe)
    XCTAssertTrue(m.probePath.isEmpty)
  }
  func testP2CancelledRender() async throws {
    let study = try await Study.samples()
    let task = Task { try await study.render(0, plane: .volume, index: 0, display: Display()) }
    task.cancel()
    do {
      _ = try await task.value
      XCTFail("Cancelled projection was returned")
    } catch is CancellationError {}
  }
  func testP3MaskTaskCannotLeak() async throws {
    let m = try await workspace()
    m.choose(.brush)
    m.edit([pt])
    let task = m.maskTask
    m.select(1)
    await task?.value
    XCTAssertFalse(m.display.segment)
    XCTAssertFalse(m.hasMask)
  }
  func testP4ReleaseEmptyMaskStorage() async throws {
    let s = try EditStore(seriesUID: "a", dimensions: [1024, 1024, 64])
    for z in 0..<20 {
      try s.paint(BrushStroke(slice: z, points: [EditPoint(x: 1, y: 1)], radius: 1))
      s.undo()
      XCTAssertNil(s.maskSlice(z).map(\.count))
    }
  }
  func testP5NoRedundantUploadForLabel() async throws {
    let m = try await workspace()
    m.choose(.label)
    m.edit([pt])
    let version = m.maskVersion
    m.change { $0.undo() }
    XCTAssertEqual(m.maskVersion, version)
  }
  func testU1ResetDiscardsProbe() async throws {
    let m = try await workspace()
    m.choose(.probe)
    m.read([pt], plane: .axial)
    m.reset()
    XCTAssertTrue(m.probePath.isEmpty)
  }
  func testU2SwitchToolClearsROI() async throws {
    let m = try await workspace()
    m.choose(.probe)
    m.read([pt], plane: .axial)
    m.choose(.pan)
    XCTAssertTrue(m.probePath.isEmpty)
  }
  func testU3NavigationClearsAngle() async throws {
    let m = try await workspace()
    m.choose(.angle)
    m.edit([pt])
    m.step(1)
    XCTAssertTrue(m.angles.isEmpty)
  }
  func testU4NoCineWhileMeasuring() async throws {
    let m = try await workspace()
    m.playing = true
    m.choose(.probe)
    XCTAssertFalse(m.playing)
  }
  func testU5SeriesNavigationPreservesEdits() async throws {
    let m = try await workspace()
    m.choose(.label)
    m.edit([pt])
    m.select(1)
    XCTAssertTrue(m.marks.isEmpty)
    m.select(0)
    XCTAssertEqual(m.marks.count, 1)
    XCTAssertTrue(m.dirty.contains(0))
    XCTAssertFalse(m.dirty.contains(1))
  }
}

extension ReviewTests {
  func testReplacingStudyAtSameIndexResetsInteractionState() async throws {
    let m = try await workspace()
    let oldID = m.study?.id
    m.rendered[.axial] = m.xyz[2]
    m.comparisonPending = true
    m.label = "Old annotation"
    m.message = "Previous study"
    m.open()
    await m.opening?.value
    XCTAssertNotNil(m.study)
    XCTAssertNotEqual(m.study?.id, oldID)
    XCTAssertEqual(m.seriesIndex, 0)
    XCTAssertTrue(m.rendered.isEmpty)
    XCTAssertFalse(m.comparisonPending)
    XCTAssertEqual(m.label, Studio().label)
    XCTAssertNil(m.message)
    XCTAssertFalse(m.loading)
    XCTAssertEqual(m.status, "")
  }

  func testMaskPlaneWritesAndCoalescedChangesMatchNativePixels() async throws {
    let m = try await workspace()
    let study = try XCTUnwrap(m.study)
    let store = try XCTUnwrap(m.store)
    let z = m.xyz[2]
    m.choose(.brush)
    m.edit([pt])
    XCTAssertEqual(store.changedMaskSlice(since: nil), z)
    await m.maskTask?.value
    XCTAssertTrue(m.display.segment)
    let first = try await study.axialMask(series: 0, index: z)
    XCTAssertEqual(first, store.maskSlice(z))
    let baseline = store.maskRevision
    m.step(1)
    m.edit([pt])
    m.edit([CGPoint(x: 65, y: 50)])
    XCTAssertEqual(store.changedMaskSlice(since: baseline), z + 1)
    await m.maskTask?.value
    let second = try await study.axialMask(series: 0, index: z + 1)
    XCTAssertEqual(second, store.maskSlice(z + 1))
    m.change { $0.undo() }
    m.change { $0.undo() }
    await m.maskTask?.value
    let erased = try await study.axialMask(series: 0, index: z + 1)
    XCTAssertEqual(erased, Data(count: first.count))
    let preserved = try await study.axialMask(series: 0, index: z)
    XCTAssertEqual(preserved, first)
    let beforeBatch = store.maskRevision
    m.change { $0.redo() }
    m.step(1)
    m.edit([pt])
    XCTAssertNil(store.changedMaskSlice(since: beforeBatch))
    await m.maskTask?.value
    for slice in z...z + 2 {
      let actual = try await study.axialMask(series: 0, index: slice)
      XCTAssertEqual(actual, store.maskSlice(slice))
    }
    let beforeLoad = store.maskRevision
    try store.load(store.encoded(), expectedSeriesUID: store.document.seriesUID)
    XCTAssertNil(store.changedMaskSlice(since: beforeLoad))
    m.select(1)
    await m.maskTask?.value
    let cleared = try await study.axialMask(series: 0, index: z)
    XCTAssertEqual(cleared, Data(count: first.count))
  }
}

extension ReviewTests {
  func testManualSliceNavigationUsesActivePlaneAndPauses() async throws {
    let m = try await workspace()
    let s = try XCTUnwrap(m.series)
    for plane in [Plane.axial, .coronal, .sagittal] {
      m.active = plane
      let axis = plane.axes[2]
      let count = s.dims[axis]
      var expected = m.xyz
      m.playing = true
      m.goToSlice(1)
      expected[axis] = 0
      XCTAssertFalse(m.playing)
      XCTAssertEqual(m.xyz, expected)
      m.goToSlice(count)
      expected[axis] = count - 1
      m.goToSlice(0)
      m.goToSlice(count + 1)
      XCTAssertEqual(m.xyz, expected)
    }
    m.setLayout(.volume)
    let old = m.xyz
    m.goToSlice(1)
    XCTAssertEqual(m.xyz, old)
  }
}
