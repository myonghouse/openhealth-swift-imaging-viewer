import Foundation
import simd

public enum SurfaceMeshError: Error, Equatable {
  case invalidSTL, tooLarge, invalidCoordinate, empty
}

/// Triangle positions are centered for display. Bounds retain the source millimetre coordinates.
public struct SurfaceMesh: Sendable, Identifiable {
  public static let maximumTriangles = 1_000_000
  public let id = UUID()
  public let positions: Data
  public let normals: Data
  public let triangleCount: Int
  public let minimum: SIMD3<Float>
  public let maximum: SIMD3<Float>
  public var size: SIMD3<Float> { maximum - minimum }
  public var radius: Float { max(simd_length(size) * 0.5, 0.01) }

  public static func parseSTL(_ data: Data) throws -> SurfaceMesh {
    guard data.count >= 84 else { throw SurfaceMeshError.invalidSTL }
    return try data.withUnsafeBytes { bytes in
      func number(_ offset: Int) -> UInt32 {
        UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
      }
      let count = Int(number(80))
      guard count <= maximumTriangles else { throw SurfaceMeshError.tooLarge }
      guard data.count == 84 + count * 50 else { throw SurfaceMeshError.invalidSTL }
      guard count > 0 else { throw SurfaceMeshError.empty }
      var vertices = [Float]()
      var normals = [Float]()
      vertices.reserveCapacity(count * 9)
      normals.reserveCapacity(count * 9)
      var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
      var hi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
      for triangle in 0..<count {
        if triangle % 4096 == 0 { try Task.checkCancellation() }
        let start = 84 + triangle * 50 + 12
        func point(_ index: Int) throws -> SIMD3<Float> {
          let offset = start + index * 12
          let p = SIMD3<Float>((0..<3).map { Float(bitPattern: number(offset + $0 * 4)) })
          guard p.x.isFinite, p.y.isFinite, p.z.isFinite,
            simd_reduce_max(simd_abs(p)) <= 10_000_000
          else { throw SurfaceMeshError.invalidCoordinate }
          return p
        }
        let a = try point(0)
        let b = try point(1)
        let c = try point(2)
        let cross = simd_cross(b - a, c - a)
        let length = simd_length(cross)
        guard length > 1e-12 else { continue }
        let normal = cross / length
        for p in [a, b, c] {
          lo = simd_min(lo, p)
          hi = simd_max(hi, p)
          vertices.append(contentsOf: [p.x, p.y, p.z])
          normals.append(contentsOf: [normal.x, normal.y, normal.z])
        }
      }
      guard !vertices.isEmpty else { throw SurfaceMeshError.empty }
      let center = lo + (hi - lo) * 0.5
      for i in stride(from: 0, to: vertices.count, by: 3) {
        vertices[i] -= center.x
        vertices[i + 1] -= center.y
        vertices[i + 2] -= center.z
      }
      return SurfaceMesh(
        positions: vertices.withUnsafeBytes { Data($0) },
        normals: normals.withUnsafeBytes { Data($0) },
        triangleCount: vertices.count / 9, minimum: lo, maximum: hi)
    }
  }
}
