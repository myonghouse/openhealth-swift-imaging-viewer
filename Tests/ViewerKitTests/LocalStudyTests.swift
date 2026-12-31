import Foundation
import ViewerKit
import XCTest

final class LocalStudyTests: XCTestCase {
  func testLocalDirectory() async throws {
    guard let root = ProcessInfo.processInfo.environment["IMAGING_LOCAL_TEST_DIR"] else {
      throw XCTSkip("Local study test requires explicit opt-in.")
    }
    let index: DirectoryIndex
    do { index = try await DirectoryIndex.scan(URL(fileURLWithPath: root)) } catch {
      return XCTFail("Local indexing failed")
    }
    print(
      "LOCAL_INDEX groups=\(index.groups.count) images=\(index.groups.reduce(0) { $0 + $1.files.count }) other=\(index.unclassified.count)"
    )
    var loaded = 0
    var failed = 0
    var slices = 0
    var volumes = 0
    var skipped = 0
    var videos = 0
    for group in index.groups {
      do {
        let study = try await Study.open(group.files)
        skipped += study.catalog.skipped
        for (i, s) in study.catalog.series.enumerated() {
          if s.video {
            videos += 1
            continue
          }
          var d = Display()
          d.center = s.window[0]
          d.width = s.window[1]
          d.size = 96
          for plane in s.stack ? [Plane.axial, .coronal, .sagittal, .mip, .volume] : [.axial] {
            let frame = try await study.render(
              i, plane: plane, index: plane.projection ? 0 : s.middle[plane.axes[2]], display: d)
            guard !frame.pixels.isEmpty else { throw ViewerError.invalid }
            if plane.projection { volumes += 1 } else { slices += 1 }
          }
          loaded += 1
        }
      } catch { failed += 1 }
    }
    print(
      "LOCAL_RESULT series=\(loaded) planes=\(slices) projections=\(volumes) failures=\(failed) skipped=\(skipped) videos=\(videos)"
    )
    XCTAssertGreaterThan(loaded, 0)
    XCTAssertEqual(failed, 0)
    XCTAssertEqual(skipped, 0)
  }
}
