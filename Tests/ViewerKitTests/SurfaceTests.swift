import Foundation
import XCTest

@testable import ViewerKit

final class SurfaceTests: XCTestCase {
  private func stl(_ points: [SIMD3<Float>]) -> Data {
    var data = Data(count: 80)
    var count = UInt32(points.count / 3).littleEndian
    withUnsafeBytes(of: &count) { data.append(contentsOf: $0) }
    for start in stride(from: 0, to: points.count, by: 3) {
      let values: [Float] = [0, 0, 0] + points[start..<start + 3].flatMap { [$0.x, $0.y, $0.z] }
      for value in values {
        var bits = value.bitPattern.littleEndian
        withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
      }
      data.append(contentsOf: [0, 0])
    }
    return data
  }
  func testPositionsNormalsAndBounds() throws {
    let mesh = try SurfaceMesh.parseSTL(
      stl([SIMD3(10, 20, 30), SIMD3(12, 20, 30), SIMD3(10, 24, 30)]))
    XCTAssertEqual(mesh.triangleCount, 1)
    XCTAssertEqual(mesh.minimum, SIMD3(10, 20, 30))
    XCTAssertEqual(mesh.maximum, SIMD3(12, 24, 30))
    XCTAssertEqual(mesh.positions.count, 36)
    XCTAssertEqual(mesh.normals.count, 36)
    let x = mesh.positions.withUnsafeBytes { $0.loadUnaligned(as: Float.self) }
    XCTAssertEqual(x, -1)
    let z = mesh.normals.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: Float.self) }
    XCTAssertEqual(z, 1)
  }
  func testRejectsTruncatedAndOversized() throws {
    var valid = stl([SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)])
    valid.removeLast()
    XCTAssertThrowsError(try SurfaceMesh.parseSTL(valid)) {
      XCTAssertEqual($0 as? SurfaceMeshError, .invalidSTL)
    }
    var oversized = Data(count: 80)
    var count = UInt32(SurfaceMesh.maximumTriangles + 1).littleEndian
    withUnsafeBytes(of: &count) { oversized.append(contentsOf: $0) }
    XCTAssertThrowsError(try SurfaceMesh.parseSTL(oversized)) {
      XCTAssertEqual($0 as? SurfaceMeshError, .tooLarge)
    }
  }
  func testDegenerateAndNonfinite() {
    XCTAssertThrowsError(try SurfaceMesh.parseSTL(stl([.zero, .zero, .zero]))) {
      XCTAssertEqual($0 as? SurfaceMeshError, .empty)
    }
    XCTAssertThrowsError(
      try SurfaceMesh.parseSTL(stl([SIMD3(.nan, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)]))
    ) { XCTAssertEqual($0 as? SurfaceMeshError, .invalidCoordinate) }
  }
}
