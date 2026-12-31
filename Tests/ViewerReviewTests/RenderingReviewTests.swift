import ViewerKit
import XCTest

@testable import ImagingViewer

@MainActor final class RenderingReviewTests: XCTestCase {
  func testComparisonPaletteProtectsReferenceState() async throws {
    let m = Studio()
    m.study = try await Study.samples()
    m.select(0)
    XCTAssertFalse(m.toolUnavailable(.brush))
    m.setLayout(.compare)
    for tool in Tool.allCases where tool.editing {
      XCTAssertTrue(m.toolUnavailable(tool))
    }
    XCTAssertFalse(m.toolUnavailable(.window))
    XCTAssertFalse(m.toolUnavailable(.zoom))
    m.setLayout(.surface)
    XCTAssertTrue(Tool.allCases.allSatisfy { m.toolUnavailable($0) })
  }

  func testPaneControlsMoveOnlySelectedAxisAndProtectEditing() async throws {
    let m = Studio()
    m.study = try await Study.samples()
    m.select(0)
    m.setLayout(.grid)
    var expected = m.xyz
    for plane in [Plane.axial, .coronal, .sagittal] {
      m.playing = true
      m.movePane(plane, by: 1)
      expected[plane.axes[2]] += 1
      XCTAssertEqual(m.xyz, expected)
      XCTAssertEqual(m.active, plane)
      XCTAssertFalse(m.playing)
    }
    let yaw = m.display.yaw
    m.movePane(.volume, by: -1)
    XCTAssertEqual(m.display.yaw, yaw - 15)
    XCTAssertEqual(m.xyz, expected)
    m.choose(.brush)
    m.movePane(.coronal, by: -1)
    XCTAssertEqual(m.xyz, expected)
    XCTAssertEqual(m.active, .axial)
  }

  func testDICOMWindowOrderAndPreviewIsolation() async {
    var display = Display()
    display.size = 896
    display.applySourceWindow([-120, 900])
    XCTAssertEqual(display.width, 900)
    XCTAssertEqual(display.center, -120)
    let original = display
    for pair in [[0.0], [20, 0], [Double.nan, 40]] { display.applySourceWindow(pair) }
    XCTAssertEqual(display, original)
    XCTAssertEqual(display.interactiveProjection(true).size, 192)
    XCTAssertEqual(display.interactiveProjection(false), original)
  }

  func testPlaneSelectionKeepsCrosshair() async throws {
    let m = Studio()
    m.study = try await Study.samples()
    m.select(0)
    let point = m.xyz
    for plane in [Plane.sagittal, .axial, .coronal] {
      m.showSlicePlane(plane)
      XCTAssertEqual(m.currentPlane, plane)
      XCTAssertEqual(m.xyz, point)
    }
    m.showSlicePlane(.volume)
    XCTAssertEqual(m.currentPlane, .coronal)
  }

  func testOrbitUpdatesOnlyProjection() async {
    let source = UUID()
    let d = Display()
    func key(_ plane: Plane, _ settings: Display) -> RenderKey {
      RenderKey(study: source, n: 0, index: 4, mask: 0, plane: plane, display: settings)
    }
    var changed = 0
    for i in 1...120 {
      var next = d
      next.yaw += Double(i)
      next.pitch = 23
      next.opacity = 0.8
      next.threshold = 200
      next.size = 640
      for p in [Plane.axial, .coronal, .sagittal, .volume] where key(p, d) != key(p, next) {
        changed += 1
        XCTAssertEqual(p, .volume)
      }
    }
    XCTAssertEqual(changed, 120)
    var window = d
    window.center = 20
    XCTAssertNotEqual(key(.axial, d), key(.axial, window))
    var fusion = d
    fusion.peer = 1
    fusion.blend = 0.9
    XCTAssertNotEqual(key(.axial, d), key(.axial, fusion))
    XCTAssertEqual(fusion.renderParameters(for: .axial, comparison: true), d)
  }
  func testRelativeComparisonIsBounded() async {
    XCTAssertEqual(Compare.synchronizedIndex(100, from: 101, to: 48), 47)
    XCTAssertEqual(Compare.synchronizedIndex(50, from: 101, to: 41), 20)
    XCTAssertEqual(Compare.synchronizedIndex(-1, from: 100, to: 23), 0)
    XCTAssertEqual(Compare.synchronizedIndex(10, from: 1, to: 30), 0)
  }
  func testCineWaitsForRenderedSlice() async throws {
    let m = Studio()
    m.study = try await Study.samples()
    m.select(0)
    let initial = m.xyz[2]
    m.playing = true
    m.cineStep()
    XCTAssertEqual(m.xyz[2], initial)
    m.rendered[.axial] = initial
    m.cineStep()
    XCTAssertEqual(m.xyz[2], initial + 1)
    m.cineStep()
    XCTAssertEqual(m.xyz[2], initial + 1)
    m.showLightbox = true
    m.rendered[.axial] = initial + 1
    m.cineStep()
    XCTAssertEqual(m.xyz[2], initial + 1)
  }
  func testAxialNormalizationPreservesPixels() async throws {
    let study = try await Study.samples()
    var d = Display()
    d.yaw = 72
    d.upper = 1000
    d.size = 220
    d.threshold = 300
    d.invert = true
    let z = study.catalog.series[0].middle[2]
    let a = try await study.render(0, plane: .axial, index: z, display: d)
    let b = try await study.render(
      0, plane: .axial, index: z, display: d.renderParameters(for: .axial))
    XCTAssertEqual(a.image.dataProvider?.data as Data?, b.image.dataProvider?.data as Data?)
  }

  func testEditTransactionUndoAndWrongSelection() async throws {
    let store = try EditStore(seriesUID: "1.2.3", dimensions: [32, 32, 4])
    let a = Annotation(kind: .label, slice: 2, points: [EditPoint(x: 8, y: 10)], label: "First")
    try store.add(a)
    try store.update(a, label: "Second", offset: .init(x: 1, y: 0))
    let edited = store.document.annotations[0]
    XCTAssertEqual(edited.points[0].x, 9)
    XCTAssertThrowsError(try store.update(a, label: "Stale"))
    XCTAssertThrowsError(try store.update(edited, label: "Bad", offset: .init(x: 100, y: 0)))
    XCTAssertEqual(store.document.annotations[0], edited)
    store.undo()
    XCTAssertEqual(store.document.annotations[0], a)
    store.redo()
    XCTAssertEqual(store.document.annotations[0], edited)
    XCTAssertNoThrow(try store.encoded())
  }

  func testFocusedPaneRestorationAndPanBounds() async {
    let m = Studio()
    m.showRight = false
    m.toggleFocus()
    XCTAssertTrue(m.focusMode)
    m.toggleFocus()
    XCTAssertTrue(m.showLeft)
    XCTAssertFalse(m.showRight)
    let size = CGSize(width: 400, height: 200)
    XCTAssertEqual(
      Compare.bounded(CGSize(width: 900, height: -500), size: size, aspect: 2, zoom: 2),
      CGSize(width: 200, height: -100))
    XCTAssertEqual(Compare.bounded(size, size: size, aspect: 1, zoom: 1), .zero)
  }

  func testReenteringSameLayoutRetainsReadyFrame() async throws {
    let m = Studio()
    m.study = try await Study.samples()
    m.select(0)
    m.setLayout(.single)
    let z = m.xyz[2]
    m.rendered[.axial] = z
    m.setLayout(.single)
    m.playing = true
    m.cineStep()
    XCTAssertEqual(m.xyz[2], z + 1)
    m.setLayout(.compare)
    m.comparisonPending = true
    m.rendered[.axial] = z + 1
    m.playing = true
    m.cineStep()
    XCTAssertEqual(m.xyz[2], z + 1)
  }
}
