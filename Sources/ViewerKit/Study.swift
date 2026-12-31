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
  public let hasLut: Bool?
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
  public var brightness = 0.0, contrast = 1.0, saturation = 1.0, patientOrientation = false
  public var firstSlice = 0, lastSlice: Int?, clipAxis = -1, clipPercent = 50
  public var mesh = false, wire = false, rangeMIP = false, smooth = 2, light = 1.0
  public var voi = ""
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
  let session: ImagingSession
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
    let files = try await collect(roots)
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
    return try Study(
      session, data: await session.execute(#"{"op":"catalog"}"#), files: files.union(roots))
  }
  private static func collect(_ roots: [URL]) async throws -> Set<URL> {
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
      } else if root.lastPathComponent.uppercased() == "DICOMDIR" {
        for file in try await DICOMFiles.directory(root) { try append(file) }
      } else {
        try append(root)
      }
    }
    guard !files.isEmpty else { throw ViewerError.empty }
    return files
  }
  /// Append-only engine transaction. Previously published indices remain stable.
  package func addingHistory(_ urls: [URL]) async throws -> Study {
    let files = try await Self.collect(urls)
    let data = try await session.appendHistory(
      files.sorted { $0.path < $1.path }, expectedCount: catalog.series.count)
    return try Study(session, data: data, files: sources.union(files).union(urls))
  }
  func run(_ body: [String: Any]) async throws -> Data {
    try Task.checkCancellation()
    let command = String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self)
    let result = try await session.execute(command)
    try Task.checkCancellation()
    return result
  }
  private func renderRequest(_ n: Int, _ plane: Plane, _ index: Int, _ d: Display) -> [String: Any]
  {
    var c: [String: Any] = [
      "op": "render", "series": n, "plane": plane.rawValue, "index": index, "center": d.center,
      "width": d.width, "invert": d.invert, "size": d.size, "yaw": d.yaw, "pitch": d.pitch,
      "opacity": d.opacity, "threshold": d.threshold, "upper": d.upper, "segmented": d.segment,
    ]
    if plane.projection {
      c["patient_orientation"] = d.patientOrientation
      c["start"] = d.firstSlice
      if let last = d.lastSlice { c["end"] = last }
    }
    if catalog.series[n].color && !d.segment {
      c["color_adjust"] = [d.brightness, d.contrast, d.saturation]
    }
    if !d.voi.isEmpty { c["voi"] = d.voi }
    if plane == .mip {
      c["hot"] = d.hot
      c["mip_range"] = d.rangeMIP
    }
    if plane == .volume && d.mesh {
      c["plane"] = "mesh"
      c["smooth"] = d.smooth
      c["stride"] = 2
      c["light"] = d.light
      c["wire"] = d.wire
      if d.clipAxis >= 0 { c["clip"] = [d.clipAxis, d.clipPercent] }
    }
    return c
  }
  public func render(_ n: Int, plane: Plane, index: Int, display d: Display, sliceMask: Data? = nil)
    async throws -> Frame
  {
    guard catalog.series.indices.contains(n) else { throw ViewerError.invalid }
    let s = catalog.series[n]
    let axes = plane.axes
    var c = renderRequest(n, plane, index, d)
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
    _ = try await session.replaceSegmentationPlane(
      pixels, series: series, plane: .axial, index: index)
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
    var request = renderRequest(n, plane, 0, d)
    request["op"] = "pick"
    request["points"] = [[Int(u * Double(d.size)), Int(v * Double(d.size))]]
    guard let hit = try JSONDecoder().decode([Int]?.self, from: await run(request)) else {
      return nil
    }
    guard hit.count == 3, hit.indices.allSatisfy({ (0..<s.dims[$0]).contains(hit[$0]) }) else {
      throw ViewerError.geometry
    }
    return GridPoint(hit[0], hit[1], hit[2])
  }
}

extension Study {
  /// Verified, sequential ingestion for DICOMweb. No temporary study or chart identifier is written.
  public static func verifiedSeries(
    study: String, series: String, instances: [String],
    fetch: @MainActor (String) async throws -> Data
  ) async throws -> Study {
    guard !instances.isEmpty, instances.count <= 4096, Set(instances).count == instances.count,
      !study.isEmpty, !series.isEmpty
    else { throw ViewerError.invalid }
    let session = try ImagingSession()
    var total = 0
    for instance in instances {
      try Task.checkCancellation()
      let data = try await fetch(instance)
      try Task.checkCancellation()
      guard data.count <= 128 << 20, data.count <= (512 << 20) - total else {
        throw ViewerError.limit
      }
      total += data.count
      let body: [String: Any] = ["op": "add", "expected": [study, series, instance]]
      let command = String(
        decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self)
      _ = try await session.execute(command, bytes: data)
    }
    try Task.checkCancellation()
    let result = try Study(session, data: await session.execute(#"{"op":"catalog"}"#))
    guard result.catalog.skipped == 0 else {
      throw ViewerError.invalid
    }
    return result
  }
}

extension ImagingSession {
  // Keep begin/add/commit in one actor turn. Other clients cannot interleave a second import.
  fileprivate func appendHistory(_ files: [URL], expectedCount: Int) throws -> Data {
    let rows = try JSONDecoder().decode(Catalog.self, from: execute(#"{"op":"catalog"}"#))
    guard rows.series.count == expectedCount else { throw ViewerError.invalid }
    _ = try execute(#"{"op":"history_begin"}"#)
    do {
      for url in files {
        try Task.checkCancellation()
        _ = try execute(#"{"op":"history_add"}"#, bytes: DICOMFiles.read(url))
      }
      try Task.checkCancellation()
      return try execute(#"{"op":"history_commit"}"#)
    } catch {
      _ = try? execute(#"{"op":"history_cancel"}"#)
      throw error
    }
  }
}
