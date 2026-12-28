import CoreGraphics
import Foundation
import OpenHealthImaging

public enum ViewerError: Error { case limit, invalid, empty, geometry }
public enum Plane: String, CaseIterable, Sendable {
  case axial, coronal, sagittal, volume, mip
  public var axes: [Int] {
    switch self {
    case .coronal: return [0, 2, 1]
    case .sagittal: return [1, 2, 0]
    default: return [0, 1, 2]
    }
  }
  public var projection: Bool { self == .volume || self == .mip }
  public func point(_ xyz: [Int], dims: [Int]) -> CGPoint {
    CGPoint(x: xyz[axes[0]], y: axes[1] == 2 ? dims[2] - 1 - xyz[2] : xyz[1])
  }
  public func locate(_ xy: CGPoint, in xyz: [Int], dims: [Int]) -> [Int] {
    var v = xyz
    v[axes[0]] = max(0, min(dims[axes[0]] - 1, Int(xy.x.rounded())))
    let y = max(0, min(dims[axes[1]] - 1, Int(xy.y.rounded())))
    v[axes[1]] = axes[1] == 2 ? dims[2] - 1 - y : y
    return v
  }
}
public struct Series: Decodable, Sendable {
  public let label, modality, reference: String
  public let dims: [Int], spacing, window: [Double], axes: [[String]]
  public let tags: [String: String], stack, calibrated, video, portable, color, cine: Bool
  public let subject: Int?
  public let unit, date: String?
  public let fps: Double?, peers: [Int], windows: [[Double]]
  public var middle: [Int] { dims.map { $0 / 2 } }
  public func aspect(_ plane: Plane) -> Double {
    if plane.projection { return 1 }
    let a = plane.axes
    return Double(dims[a[0]]) / Double(dims[a[1]])
      * (calibrated || stack ? spacing[a[0]] / spacing[a[1]] : 1)
  }
}
public struct Catalog: Decodable, Sendable {
  public let series: [Series], skipped: Int
}
public struct Display: Equatable, Sendable {
  public var center = 40.0, width = 400.0, threshold = 240.0, upper = 4095.0, yaw = 18.0,
    pitch = 10.0, opacity = 0.81
  public var invert = false, hot = false, segment = false
  public var slab = 0, projection = "max", sharpen = 0.0
  public var size = 420, peer: Int?, blend = 0.5, ceiling = 8.0
  public init() {}
}
public struct AutoWindow: Decodable, Sendable { public let center, width: Double }
public struct Probe: Decodable, Sendable {
  public let value: Double
  public let roi: Stats?
  public struct Stats: Decodable, Sendable { public let count: Int, mean, sd, min, max: Double }
}
public struct Frame: Sendable {
  public let image: CGImage
  public let pixels: Data
  public let index: Int
  public init(_ data: Data, width: Int, height: Int, index: Int) throws {
    guard width > 0, height > 0, width <= 32768, height <= 32768, data.count == width * height * 4,
      let provider = CGDataProvider(data: data as CFData),
      let cg = CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider,
        decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    else { throw ViewerError.invalid }
    self.index = index
    image = cg
    pixels = data
  }
}

public struct Study: Sendable {
  public let catalog: Catalog
  private let session: ImagingSession
  public let id = UUID()
  private let sources: Set<URL>
  public func isSource(_ url: URL) -> Bool {
    sources.contains(url.resolvingSymlinksInPath().standardizedFileURL)
  }
  private init(_ session: ImagingSession, data: Data, files: Set<URL> = []) throws {
    sources = Set(files.map { $0.resolvingSymlinksInPath().standardizedFileURL })
    self.session = session
    catalog = try JSONDecoder().decode(Catalog.self, from: data)
    guard !catalog.series.isEmpty else { throw ViewerError.empty }
    for s in catalog.series {
      guard s.dims.count == 3, s.dims.allSatisfy({ $0 > 0 }), s.spacing.count == 3,
        s.spacing.allSatisfy({ $0 > 0 && $0.isFinite }), s.window.count == 2, s.axes.count == 3,
        s.axes.allSatisfy({ $0.count == 2 })
      else { throw ViewerError.geometry }
    }
  }
  public static func samples(modalities: Bool = false) async throws -> Study {
    let session = try ImagingSession()
    let data = try await session.execute(modalities ? #"{"op":"modalities"}"# : #"{"op":"demo"}"#)
    return try Study(session, data: data)
  }
  public static func open(_ roots: [URL], progress: @Sendable (Int, Int) -> Void = { _, _ in })
    async throws -> Study
  {
    let manager = FileManager.default
    var files = Set<URL>()
    let keys: Set<URLResourceKey> = [
      .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey,
    ]
    func append(_ url: URL) throws {
      guard url.pathExtension.lowercased() != "ohmarks" else { return }
      let meta = try url.resourceValues(forKeys: keys)
      guard meta.isSymbolicLink != true, meta.isRegularFile == true else { return }
      guard files.count < 4096, (meta.fileSize ?? 0) <= 128 * 1024 * 1024 else {
        throw ViewerError.limit
      }
      files.insert(url.standardizedFileURL)
    }
    for root in roots {
      let meta = try root.resourceValues(forKeys: keys)
      if meta.isDirectory == true {
        var readFailure: Error?
        guard
          let list = manager.enumerator(
            at: root, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, e in
              readFailure = e
              return false
            })
        else { throw ViewerError.invalid }
        while let url = list.nextObject() as? URL {
          try Task.checkCancellation()
          try append(url)
        }
        if let readFailure { throw readFailure }
      } else {
        try append(root)
      }
    }
    guard !files.isEmpty else { throw ViewerError.empty }
    let session = try ImagingSession()
    let list = files.sorted { $0.path < $1.path }
    for (i, url) in list.enumerated() {
      try Task.checkCancellation()
      let data = try Data(contentsOf: url, options: .mappedIfSafe)
      guard data.count <= 128 * 1024 * 1024 else { throw ViewerError.limit }
      _ = try await session.execute(#"{"op":"add"}"#, bytes: data)
      if i % 8 == 0 || i + 1 == list.count { progress(i + 1, list.count) }
    }
    try Task.checkCancellation()
    return try Study(session, data: await session.execute(#"{"op":"catalog"}"#), files: files)
  }
  private func run(_ body: [String: Any]) async throws -> Data {
    try Task.checkCancellation()
    let command = String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self)
    let result = try await session.execute(command)
    try Task.checkCancellation()
    return result
  }
  public func render(_ n: Int, plane: Plane, index: Int, display d: Display, sliceMask: Data? = nil)
    async throws -> Frame
  {
    guard catalog.series.indices.contains(n) else { throw ViewerError.invalid }
    let s = catalog.series[n]
    let axes = plane.axes
    var c: [String: Any] = [
      "op": "render", "series": n, "plane": plane.rawValue, "index": index, "center": d.center,
      "width": d.width, "invert": d.invert, "size": d.size, "yaw": d.yaw, "pitch": d.pitch,
      "opacity": d.opacity, "threshold": d.threshold, "upper": d.upper, "segmented": d.segment,
    ]
    if plane == .mip { c["hot"] = d.hot }
    if !plane.projection && !d.segment && !s.color {
      c["hot"] = d.hot
      c["sharpen"] = d.sharpen
      c["radius"] = d.slab
      c["projection"] = d.projection
      if let peer = d.peer {
        c["peer"] = peer
        c["floor"] = 0
        c["ceiling"] = d.ceiling
        c["blend"] = d.blend
      }
    }
    var pixels = try await run(c)
    // Single-frame and cine series have no volume grid. Use the same tint as the native overlay.
    if let mask = sliceMask {
      guard plane == .axial, !s.stack, mask.count == s.dims[0] * s.dims[1],
        pixels.count == mask.count * 4
      else { throw ViewerError.geometry }
      try pixels.withUnsafeMutableBytes { (bytes: UnsafeMutableRawBufferPointer) in
        for (i, v) in mask.enumerated() where v != 0 {
          if v != 1 { throw ViewerError.invalid }
          bytes[4 * i] = bytes[4 * i] / 2 + 122
          bytes[4 * i + 1] = bytes[4 * i + 1] / 2 + 54
          bytes[4 * i + 2] = bytes[4 * i + 2] / 2 + 12
        }
      }
    }
    return try Frame(
      pixels, width: plane.projection ? d.size : s.dims[axes[0]],
      height: plane.projection ? d.size : s.dims[axes[1]], index: index)
  }
  public func autoWindow(_ series: Int, index: Int) async throws -> AutoWindow {
    try JSONDecoder().decode(
      AutoWindow.self, from: await run(["op": "auto_window", "series": series, "index": index]))
  }
  public func probe(_ series: Int, plane: Plane, index: Int, points: [CGPoint]) async throws
    -> Probe
  {
    try JSONDecoder().decode(
      Probe.self,
      from: await run([
        "op": "measure", "series": series, "plane": plane.rawValue, "index": index,
        "points": points.map { [$0.x, $0.y] }, "mode": "circle",
      ]))
  }
  public func axialMask(series: Int, index: Int) async throws -> Data {
    try await session.segmentationPlane(series: series, plane: .axial, index: index)
  }
  public func replaceAxialMask(_ pixels: Data, series: Int, index: Int) async throws {
    try Task.checkCancellation()
    _ = try await session.replaceSegmentationPlane(pixels, series: series, plane: .axial, index: index)
  }
  public func clearMask(_ n: Int) async throws { try await session.clearSegmentation(series: n) }
  public func mask(_ data: Data, series: Int) async throws {
    try await session.setSegmentation(data, series: series)
  }
  public func surface(_ series: Int, display d: Display, stride: Int = 2) async throws -> Data {
    try await run([
      "op": "stl", "series": series, "threshold": d.threshold, "upper": d.upper, "smooth": 2,
      "stride": stride, "segmented": d.segment,
    ])
  }
}

extension Study {
  public func structures(
    _ series: Int, lower: Double, upper: Double, progress: @Sendable (Double) -> Void = { _ in }
  ) async throws -> StructureSearch {
    guard catalog.series.indices.contains(series), lower.isFinite, upper.isFinite, lower <= upper
    else { throw ViewerError.invalid }
    let s = catalog.series[series]
    guard s.stack, !s.color, ["CT", "MR"].contains(s.modality) else { throw ViewerError.geometry }
    let area = s.dims[0] * s.dims[1]
    let depth = s.dims[2]
    guard area * depth <= 128 << 20 else { throw ViewerError.limit }
    var data = [UInt8](repeating: 0, count: area * depth)
    let low = Float(lower)
    let high = Float(upper)
    for z in 0..<depth {
      let bytes = try await run(["op": "hu", "series": series, "index": z])
      guard bytes.count == area * 4 else { throw ViewerError.invalid }
      try bytes.withUnsafeBytes { r in
        for i in 0..<area {
          if i & 65535 == 0 { try Task.checkCancellation() }
          let v = Float(
            bitPattern: UInt32(
              littleEndian: r.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self)))
          if v >= low && v <= high { data[z * area + i] = 1 }
        }
      }
      if z % 8 == 0 { progress(Double(z) / Double(depth) * 0.8) }
    }
    progress(0.8)
    let report = try StructureSearch.scan(
      binary: data, dims: s.dims, spacing: s.spacing, lower: lower, upper: upper)
    progress(1)
    return report
  }
}

extension Study {
  /// Trace the engine's projection ray in source-grid coordinates. For MIP use
  /// the peak source value, with the nearest sample winning equal-value ties.
  public func pick(
    _ n: Int, plane: Plane, u: Double, v: Double, display d: Display,
    mask: EditStore.MaskSnapshot? = nil
  ) async throws -> GridPoint? {
    guard plane.projection, catalog.series.indices.contains(n), catalog.series[n].stack,
      (0..<1).contains(u), (0..<1).contains(v), (64...1024).contains(d.size),
      d.yaw.isFinite, d.pitch.isFinite
    else { throw ViewerError.geometry }
    let s = catalog.series[n]
    guard !d.segment || mask?.dimensions == s.dims else { throw ViewerError.invalid }
    let spacing = SIMD3<Float>(Float(s.spacing[0]), Float(s.spacing[1]), Float(s.spacing[2]))
    let dims = SIMD3<Float>(Float(s.dims[0]), Float(s.dims[1]), Float(s.dims[2]))
    let extent = dims * spacing
    let span = sqrt(extent.x * extent.x + extent.y * extent.y + extent.z * extent.z)
    let scale = span * 0.79 / Float(d.size)
    let yaw = Float(d.yaw) * (.pi / 180)
    let pitch = Float(d.pitch) * (.pi / 180)
    let right = SIMD3<Float>(cos(yaw), -sin(yaw), 0)
    let forward = SIMD3<Float>(sin(yaw) * cos(pitch), cos(yaw) * cos(pitch), -sin(pitch))
    let down = SIMD3<Float>(-sin(pitch) * sin(yaw), -sin(pitch) * cos(yaw), -cos(pitch))
    let dir = forward / spacing
    let du = (Float(Int(u * Double(d.size))) + 0.5 - Float(d.size) * 0.5) * scale
    let dv = (Float(Int(v * Double(d.size))) + 0.5 - Float(d.size) * 0.5) * scale
    let origin = dims * 0.5 + (right * du + down * dv) / spacing
    let step = max(min(spacing.x, spacing.y, spacing.z) * 0.72, span / 1152)
    guard span.isFinite, step > 0 else { throw ViewerError.geometry }
    var t = -span
    var stop = span
    for k in 0..<3 {
      if abs(dir[k]) < 1e-8 {
        if origin[k] < 0 || origin[k] >= dims[k] { return nil }
      } else {
        let a = -origin[k] / dir[k]
        let b = (dims[k] - origin[k]) / dir[k]
        t = max(t, min(a, b))
        stop = min(stop, max(a, b))
      }
    }
    var peak = -Float.infinity
    var best: GridPoint?
    var lastZ = -1
    var bytes = Data()
    while t < stop {
      try Task.checkCancellation()
      let position = origin + dir * t
      func coord(_ k: Int) -> Int { max(0, min(s.dims[k] - 1, Int(position[k]))) }
      let x = coord(0)
      let y = coord(1)
      let z = coord(2)
      let offset = y * s.dims[0] + x
      if d.segment {
        if mask?.masks[z]?[offset] == 1 { return GridPoint(x, y, z) }
      } else {
        if lastZ != z {
          bytes = try await run(["op": "hu", "series": n, "index": z])
          guard bytes.count == s.dims[0] * s.dims[1] * 4 else { throw ViewerError.invalid }
          lastZ = z
        }
        let value = bytes.withUnsafeBytes {
          Float(
            bitPattern: UInt32(
              littleEndian: $0.loadUnaligned(fromByteOffset: offset * 4, as: UInt32.self)))
        }
        if plane == .volume {
          if value >= Float(d.threshold) && value <= Float(d.upper) { return GridPoint(x, y, z) }
        } else if value > peak {
          peak = value
          best = GridPoint(x, y, z)
        }
      }
      guard t + step > t else { break }
      t += step
    }
    return best
  }
}
