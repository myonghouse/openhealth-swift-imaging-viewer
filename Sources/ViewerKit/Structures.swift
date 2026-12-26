import Foundation
import simd

/// All positions refer to voxel centers on the source grid. No patient-space registration is implied.
public struct GridPoint: Equatable, Hashable, Sendable {
  public let x, y, z: Int
  public init(_ x: Int, _ y: Int, _ z: Int) {
    self.x = x
    self.y = y
    self.z = z
  }
  public var coordinates: [Int] { [x, y, z] }
  public func mm(_ spacing: [Double]) -> SIMD3<Float> {
    SIMD3(
      Float(Double(x) * spacing[0]), Float(Double(y) * spacing[1]), Float(Double(z) * spacing[2]))
  }
}

extension SurfaceMesh {
  public var gridOffset: SIMD3<Float> { minimum + (maximum - minimum) * 0.5 }
  public func voxel(at local: SIMD3<Float>, series: Series) -> GridPoint? {
    let q = local + gridOffset
    let v = (0..<3).map { Double(q[$0]) / series.spacing[$0] }
    guard
      (0..<3).allSatisfy({
        v[$0].isFinite && v[$0] >= -0.5 && v[$0] < Double(series.dims[$0]) - 0.5
      })
    else { return nil }
    return GridPoint(Int(v[0].rounded()), Int(v[1].rounded()), Int(v[2].rounded()))
  }
}

public struct Structure: Identifiable, Sendable {
  public enum Shape: Sendable { case rounded, tubular, linear }
  public let id: Int
  public let shape: Shape
  public let anchor: GridPoint
  public let start, end: Int
  public let volumeMM3: Double
  public let spans: SIMD3<Double>
  /// An approximate path within the selected component. It is not an anatomical centerline.
  public let path: [GridPoint]
  public let samples: [GridPoint]
  public let touchesEdge: Bool
}

public struct StructureSearch: Sendable {
  public let items: [Structure]
  public let excludedLarge: Int
  public let omitted: Int
  public let lower, upper: Double

  /// Six-connected components on a thresholded source grid. Work in millimetres so
  /// unequal slice spacing does not turn a ball into an apparent elongated structure.
  static func scan(
    binary: consuming [UInt8], dims: [Int], spacing: [Double], lower: Double, upper: Double
  ) throws -> Self {
    guard dims.count == 3, spacing.count == 3,
      spacing.allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 10000 }),
      dims.allSatisfy({ $0 > 0 && $0 <= 16384 }), dims.reduce(1, *) == binary.count,
      binary.count <= 128 << 20
    else { throw ViewerError.geometry }
    let w = dims[0]
    let h = dims[1]
    let d = dims[2]
    let area = w * h
    var results = [Structure]()
    var tooLarge = 0
    var total = 0
    let limit = 200_000
    var queue = [Int32]()
    var points = [Int32]()
    func point(_ i: Int) -> GridPoint { GridPoint(i % w, i / w % h, i / area) }
    for seed in binary.indices {
      if seed & 0x7fff == 0 { try Task.checkCancellation() }
      if binary[seed] == 0 { continue }
      queue.removeAll(keepingCapacity: true)
      points.removeAll(keepingCapacity: true)
      binary[seed] = 0
      queue.append(Int32(seed))
      var head = 0
      var count = 0
      var edge = false
      var minZ = d
      var maxZ = 0
      var lo = SIMD3<Int>(w, h, d)
      var hi = SIMD3<Int>.zero
      while head < queue.count {
        let i = Int(queue[head])
        head += 1
        count += 1
        if count & 8191 == 0 { try Task.checkCancellation() }
        let x = i % w
        let y = i / w % h
        let z = i / area
        if count <= limit {
          points.append(Int32(i))
          minZ = min(z, minZ)
          maxZ = max(z, maxZ)
          lo = SIMD3(min(lo.x, x), min(lo.y, y), min(lo.z, z))
          hi = SIMD3(max(hi.x, x), max(hi.y, y), max(hi.z, z))
          edge = edge || x == 0 || y == 0 || z == 0 || x == w - 1 || y == h - 1 || z == d - 1
        }
        // Compact a long frontier instead of retaining the whole background component.
        if head >= 131072 && head * 2 >= queue.count {
          queue.removeFirst(head)
          head = 0
        }
        guard queue.count - head < 2_000_000 else { throw ViewerError.limit }
        if x > 0 && binary[i - 1] != 0 {
          binary[i - 1] = 0
          queue.append(Int32(i - 1))
        }
        if x + 1 < w && binary[i + 1] != 0 {
          binary[i + 1] = 0
          queue.append(Int32(i + 1))
        }
        if y > 0 && binary[i - w] != 0 {
          binary[i - w] = 0
          queue.append(Int32(i - w))
        }
        if y + 1 < h && binary[i + w] != 0 {
          binary[i + w] = 0
          queue.append(Int32(i + w))
        }
        if z > 0 && binary[i - area] != 0 {
          binary[i - area] = 0
          queue.append(Int32(i - area))
        }
        if z + 1 < d && binary[i + area] != 0 {
          binary[i + area] = 0
          queue.append(Int32(i + area))
        }
      }
      if count > limit {
        tooLarge += 1
        continue
      }
      guard count >= 12 else { continue }
      let scale = SIMD3(spacing[0], spacing[1], spacing[2])
      let spans =
        SIMD3<Double>(Double(hi.x - lo.x + 1), Double(hi.y - lo.y + 1), Double(hi.z - lo.z + 1))
        * scale
      let volume = Double(count) * spacing[0] * spacing[1] * spacing[2]
      var sum = SIMD3<Double>.zero
      var squares = SIMD3<Double>.zero
      var products = SIMD3<Double>.zero
      func physical(_ i: Int32) -> SIMD3<Double> {
        let p = point(Int(i))
        return SIMD3(Double(p.x), Double(p.y), Double(p.z)) * scale
      }
      for i in points {
        let r = physical(i)
        sum += r
        squares += r * r
        products += SIMD3(r.x * r.y, r.x * r.z, r.y * r.z)
      }
      let population = Double(count)
      let center: SIMD3<Double> = sum / population
      let meanSquares: SIMD3<Double> = squares / population
      let centered: SIMD3<Double> = meanSquares - (center * center)
      // Include the physical extent of each voxel along every axis.
      let voxelVariance: SIMD3<Double> = (scale * scale) / 12.0
      let variance: SIMD3<Double> = centered + voxelVariance
      let offsets = SIMD3<Double>(center.x * center.y, center.x * center.z, center.y * center.z)
      let cov: SIMD3<Double> = (products / population) - offsets
      let lambda = principalVariances(variance, cov)
      let longest = sqrt(lambda[2] / lambda[1])
      let spread = sqrt(lambda[2] / lambda[0])
      let shape: Structure.Shape
      if !edge && minZ < maxZ && hi.x > lo.x && hi.y > lo.y && spread <= 1.68
        && volume / (spans.x * spans.y * spans.z) > 0.23
      {
        shape = .rounded
      } else if longest >= 1.65 && sqrt(lambda[1] / lambda[0]) < 3.8 {
        shape = sqrt(lambda[1]) < 0.8 * simd_reduce_min(scale) ? .linear : .tubular
      } else {
        continue
      }
      total += 1
      if results.count >= 24, let last = results.last, volume <= last.volumeMM3 { continue }
      var best = points[0]
      var dist = Double.infinity
      for i in points {
        let delta = physical(i) - center
        let v = simd_dot(delta, delta)
        if v < dist {
          best = i
          dist = v
        }
      }
      let path: [GridPoint] =
        shape == .rounded
        ? [] : try trace(points, seed: best, width: w, height: h).map { point(Int($0)) }
      let step = max(1, (points.count + 4095) / 4096)
      let samples = stride(from: 0, to: points.count, by: step).map { point(Int(points[$0])) }
      results.append(
        Structure(
          id: seed, shape: shape, anchor: point(Int(best)), start: minZ, end: maxZ,
          volumeMM3: volume, spans: spans, path: path, samples: samples, touchesEdge: edge))
      results.sort { $0.volumeMM3 == $1.volumeMM3 ? $0.id < $1.id : $0.volumeMM3 > $1.volumeMM3 }
      if results.count > 24 { results.removeLast() }
    }
    return Self(
      items: results, excludedLarge: tooLarge, omitted: total - results.count, lower: lower,
      upper: upper)
  }

  private static func principalVariances(_ v: SIMD3<Double>, _ c: SIMD3<Double>) -> [Double] {
    let mean = (v.x + v.y + v.z) / 3
    let a = v - SIMD3(repeating: mean)
    let p = sqrt((simd_dot(a, a) + 2 * simd_dot(c, c)) / 6)
    if p < 1e-10 { return [Double](repeating: max(mean, 1e-12), count: 3) }
    let det =
      a.x * a.y * a.z + 2 * c.x * c.y * c.z - a.x * c.z * c.z - a.y * c.y * c.y - a.z * c.x * c.x
    let angle = acos(max(-1, min(1, det / (2 * p * p * p)))) / 3
    let hi = mean + 2 * p * cos(angle)
    let lo = mean + 2 * p * cos(angle + 2 * Double.pi / 3)
    return [lo, 3 * mean - hi - lo, hi].map { max(1e-12, $0) }.sorted()
  }

  // Two graph sweeps yield an in-component path even for a bent or branching object.
  private static func trace(_ points: [Int32], seed: Int32, width: Int, height: Int) throws
    -> [Int32]
  {
    let inside = Set(points)
    let w = Int32(width)
    let a = Int32(width * height)
    func walk(_ start: Int32) throws -> [Int32] {
      var parent = [start: start]
      var q = [start]
      var head = 0
      while head < q.count {
        if head % 4096 == 0 { try Task.checkCancellation() }
        let i = q[head]
        head += 1
        for j in [i - 1, i + 1, i - w, i + w, i - a, i + a] {
          if (j == i - 1 || j == i + 1) && i / w != j / w { continue }
          if (j == i - w || j == i + w) && i / a != j / a { continue }
          if inside.contains(j) && parent[j] == nil {
            q.append(j)
            parent[j] = i
          }
        }
      }
      var path = [q.last!]
      while let last = path.last, last != start, let next = parent[last] { path.append(next) }
      return path
    }
    return try walk(walk(seed)[0])
  }
}
