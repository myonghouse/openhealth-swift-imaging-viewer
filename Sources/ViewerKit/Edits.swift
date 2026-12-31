import Foundation

public enum EditError: Error, Equatable {
  case invalidDocument, wrongSeries, invalidGeometry, limitExceeded
}

/// Image coordinates are zero-based voxels in the axial plane.
public struct EditPoint: Codable, Equatable, Sendable {
  public var x: Double
  public var y: Double
  public init(x: Double, y: Double) {
    self.x = x
    self.y = y
  }
}

public enum AnnotationKind: String, Codable, CaseIterable, Sendable {
  case line, box, angle, label, freehand
}

public struct Annotation: Codable, Equatable, Identifiable, Sendable {
  public var id: UUID
  public var kind: AnnotationKind
  public var slice: Int
  public var points: [EditPoint]
  public var label: String
  public init(
    id: UUID = UUID(), kind: AnnotationKind, slice: Int, points: [EditPoint], label: String = ""
  ) {
    self.id = id
    self.kind = kind
    self.slice = slice
    self.points = points
    self.label = label
  }
}

public struct BrushStroke: Codable, Equatable, Sendable {
  public var slice: Int
  public var points: [EditPoint]
  /// Radius in axial voxels. Erasing writes zero to the mask.
  public var radius: Double
  public var erase: Bool
  // Flattened, nonoverlapping changed voxels. Radius is in mm for these strokes.
  var volumeRuns: [Range<Int>]?
  public init(slice: Int, points: [EditPoint], radius: Double, erase: Bool = false) {
    self.slice = slice
    self.points = points
    self.radius = radius
    self.erase = erase
  }
}

public struct EditDocument: Codable, Equatable, Sendable {
  public var version: Int = 1
  public var seriesUID: String
  public var dimensions: [Int]
  /// Voxel spacing in millimetres. Nil preserves pixel measurements.
  public var spacing: [Double]?
  public var annotations: [Annotation]
  public var strokes: [BrushStroke]
  public init(
    seriesUID: String, dimensions: [Int], spacing: [Double]? = nil,
    annotations: [Annotation] = [], strokes: [BrushStroke] = []
  ) {
    self.seriesUID = seriesUID
    self.dimensions = dimensions
    self.spacing = spacing
    self.annotations = annotations
    self.strokes = strokes
  }
}

public enum Geometry {
  private static func scaled(_ point: EditPoint, _ spacing: [Double]?) -> EditPoint {
    guard let spacing, spacing.count >= 2, spacing[0].isFinite, spacing[1].isFinite,
      spacing[0] > 0, spacing[1] > 0
    else { return point }
    return EditPoint(x: point.x * spacing[0], y: point.y * spacing[1])
  }
  public static func distance(_ a: EditPoint, _ b: EditPoint, spacing: [Double]? = nil) -> Double {
    let a = scaled(a, spacing)
    let b = scaled(b, spacing)
    return hypot(b.x - a.x, b.y - a.y)
  }
  public static func boxArea(_ a: EditPoint, _ b: EditPoint, spacing: [Double]? = nil) -> Double {
    let a = scaled(a, spacing)
    let b = scaled(b, spacing)
    return abs((b.x - a.x) * (b.y - a.y))
  }
  /// The second point is the angle vertex. A zero-length arm has no angle.
  public static func angle(
    _ a: EditPoint, _ vertex: EditPoint, _ b: EditPoint,
    spacing: [Double]? = nil
  ) -> Double? {
    let a = scaled(a, spacing)
    let v = scaled(vertex, spacing)
    let b = scaled(b, spacing)
    let u = EditPoint(x: a.x - v.x, y: a.y - v.y)
    let w = EditPoint(x: b.x - v.x, y: b.y - v.y)
    let denominator = hypot(u.x, u.y) * hypot(w.x, w.y)
    guard denominator > 0, denominator.isFinite else { return nil }
    return acos(max(-1, min(1, (u.x * w.x + u.y * w.y) / denominator))) * 180 / .pi
  }
  public static func pathLength(_ points: [EditPoint], spacing: [Double]? = nil) -> Double {
    zip(points, points.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1, spacing: spacing) }
  }
}

/// Stores sidecar edits only. Original image bytes are never changed.
@MainActor public final class EditStore {
  public private(set) var document: EditDocument
  public var canUndo: Bool { !past.isEmpty }
  public var canRedo: Bool { !future.isEmpty }
  private enum Change {
    case replace(Annotation, Annotation, Int)
    case insert(Annotation, Int)
    case remove(Annotation, Int)
    case volume(BrushStroke, Int)
    case paint(BrushStroke, [Int], work: Int)
  }
  private var past: [Entry] = []
  private var future: [Entry] = []
  private var masks: [Int: Data] = [:]
  private var historyCells = 0
  private var replayWork = 0
  private static let replayLimit = 32 * 1024 * 1024
  private var encodedBytes = 0
  private var paintedCounts: [Int: Int] = [:]
  public var hasPaint: Bool { !masks.isEmpty }
  public private(set) var revision = 0
  public private(set) var maskRevision = 0
  private var lastSlice: Int?
  private var sliceBase = 0

  // A nil baseline denotes a new, empty engine volume.
  public func changedMaskSlice(since baseline: Int?) -> Int? {
    guard let baseline else { return masks.count == 1 ? masks.keys.first : nil }
    guard baseline >= sliceBase, baseline < maskRevision else { return nil }
    return lastSlice
  }
  private struct Entry {
    let change: Change
    let byteDelta: Int
  }
  private static let maxFile = 16 * 1024 * 1024
  private static let maxMask = 64 * 1024 * 1024
  private static let maxHistoryCells = 2 * 1024 * 1024

  public init(document: EditDocument) throws {
    try Self.validate(document)
    self.document = document
    encodedBytes = try JSONEncoder().encode(document).count
    guard encodedBytes <= Self.maxFile else { throw EditError.limitExceeded }
    var work = 0
    for stroke in document.strokes {
      if let runs = stroke.volumeRuns {
        work += try applyVolume(runs, erase: stroke.erase, remaining: Self.replayLimit - work)
        continue
      }
      let cells = try Self.raster(stroke, document.dimensions, work: &work, limit: Self.replayLimit)
      try apply(stroke, cells: cells)
    }
    replayWork = work
  }
  public convenience init(seriesUID: String, dimensions: [Int], spacing: [Double]? = nil) throws {
    try self.init(
      document: EditDocument(seriesUID: seriesUID, dimensions: dimensions, spacing: spacing))
  }
  public func add(_ annotation: Annotation) throws {
    try Self.validate(annotation, document.dimensions)
    guard document.annotations.count < 10000,
      !document.annotations.contains(where: { $0.id == annotation.id })
    else { throw EditError.limitExceeded }
    let index = document.annotations.count
    let cost = try costOfAppending(annotation, empty: index == 0)
    document.annotations.append(annotation)
    remember(.insert(annotation, index), cost)
  }
  /// Reject stale selections and keep a correction in a single undo step.
  public func update(
    _ expected: Annotation, label: String, points: [EditPoint]? = nil,
    offset: EditPoint = EditPoint(x: 0, y: 0)
  ) throws {
    guard let i = document.annotations.firstIndex(of: expected) else {
      throw EditError.invalidDocument
    }
    var next = expected
    next.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
    next.points = (points ?? expected.points).map {
      EditPoint(x: $0.x + offset.x, y: $0.y + offset.y)
    }
    try Self.validate(next, document.dimensions)
    guard next.kind != .label || !next.label.isEmpty else { throw EditError.invalidDocument }
    guard next != expected else { return }
    let encoder = JSONEncoder()
    let delta = try encoder.encode(next).count - encoder.encode(expected).count
    guard encodedBytes + delta <= Self.maxFile else { throw EditError.limitExceeded }
    document.annotations[i] = next
    remember(.replace(expected, next, i), delta)
  }
  public func remove(_ id: UUID) {
    guard let i = document.annotations.firstIndex(where: { $0.id == id }) else { return }
    guard let bytes = try? JSONEncoder().encode(document.annotations[i]).count else { return }
    let value = document.annotations.remove(at: i)
    remember(.remove(value, i), -bytes - (document.annotations.isEmpty ? 0 : 1))
  }
  private func costOfAppending<T: Encodable>(_ item: T, empty: Bool) throws -> Int {
    let bytes = try JSONEncoder().encode(item).count + (empty ? 0 : 1)
    guard encodedBytes + bytes <= Self.maxFile else { throw EditError.limitExceeded }
    return bytes
  }
  /// Validate all runs and the resulting memory footprint before committing any slice.
  private func applyVolume(_ runs: [Range<Int>], erase: Bool, remaining: Int) throws -> Int {
    let size = document.dimensions[0] * document.dimensions[1]
    var end = 0
    var work = 0
    var newSlices = Set<Int>()
    guard !runs.isEmpty, runs.count <= 100_000 else { throw EditError.limitExceeded }
    for run in runs {
      guard run.lowerBound >= end, run.upperBound <= size * document.dimensions[2],
        run.lowerBound < run.upperBound,
        run.lowerBound / size == (run.upperBound - 1) / size
      else { throw EditError.invalidGeometry }
      end = run.upperBound
      work += run.count
      guard work <= remaining else { throw EditError.limitExceeded }
      let z = run.lowerBound / size
      if masks[z] == nil && !erase { newSlices.insert(z) }
      let plane = masks[z]
      for i in run where (plane?[i % size] ?? 0) != (erase ? 1 : 0) {
        throw EditError.invalidDocument
      }
    }
    guard (masks.count + newSlices.count) * size <= Self.maxMask else {
      throw EditError.limitExceeded
    }
    var z = -1
    var cells = [Int]()
    for run in runs {
      let slice = run.lowerBound / size
      if slice != z {
        if z >= 0 { set(slice: z, cells: cells, value: erase ? 0 : 1) }
        z = slice
        cells.removeAll(keepingCapacity: true)
      }
      cells.append(contentsOf: (run.lowerBound - z * size)..<(run.upperBound - z * size))
    }
    set(slice: z, cells: cells, value: erase ? 0 : 1)
    return work
  }
  public func paint(_ stroke: BrushStroke) throws {
    try Self.validate(stroke, document.dimensions)
    guard document.strokes.count < 10000 else { throw EditError.limitExceeded }
    if let runs = stroke.volumeRuns {
      let cost = try costOfAppending(stroke, empty: document.strokes.isEmpty)
      let work = try applyVolume(
        runs, erase: stroke.erase, remaining: min(4 << 20, Self.replayLimit - replayWork))
      document.version = 2
      document.strokes.append(stroke)
      replayWork += work
      remember(.volume(stroke, work), cost)
      return
    }
    var work = 0
    let touched = try Self.raster(stroke, document.dimensions, work: &work, limit: 4 * 1024 * 1024)
    guard replayWork + work <= Self.replayLimit else { throw EditError.limitExceeded }
    let cost = try costOfAppending(stroke, empty: document.strokes.isEmpty)
    let old = masks[stroke.slice]
    let desired: UInt8 = stroke.erase ? 0 : 1
    let changed = touched.filter { (old?[$0] ?? 0) != desired }
    try apply(stroke, cells: changed)
    document.strokes.append(stroke)
    replayWork += work
    remember(.paint(stroke, changed, work: work), cost)
  }
  public func undo() {
    guard let change = past.popLast() else { return }
    switch change.change {
    case .replace(let old, _, let i): document.annotations[i] = old
    case .insert(_, let i): document.annotations.remove(at: i)
    case .remove(let a, let i): document.annotations.insert(a, at: i)
    case .volume(let s, let work):
      do { _ = try applyVolume(s.volumeRuns ?? [], erase: !s.erase, remaining: work) } catch {
        past.append(change)
        return
      }
      document.strokes.removeLast()
      replayWork -= work
    case .paint(let s, let cells, let work):
      set(slice: s.slice, cells: cells, value: s.erase ? 1 : 0)
      document.strokes.removeLast()
      replayWork -= work
    }
    encodedBytes -= change.byteDelta
    revision += 1
    future.append(change)
  }
  public func redo() {
    guard let change = future.popLast() else { return }
    switch change.change {
    case .replace(_, let new, let i): document.annotations[i] = new
    case .insert(let a, let i): document.annotations.insert(a, at: i)
    case .remove(_, let i): document.annotations.remove(at: i)
    case .volume(let s, let work):
      do { _ = try applyVolume(s.volumeRuns ?? [], erase: s.erase, remaining: work) } catch {
        future.append(change)
        return
      }
      document.strokes.append(s)
      replayWork += work
    case .paint(let s, let cells, let work):
      set(slice: s.slice, cells: cells, value: s.erase ? 0 : 1)
      document.strokes.append(s)
      replayWork += work
    }
    encodedBytes += change.byteDelta
    revision += 1
    past.append(change)
  }
  /// A value snapshot can be packed away from the main actor.
  public struct MaskSnapshot: Sendable {
    let dimensions: [Int]
    let masks: [Int: Data]
    public func packed() -> Data {
      var output = Data(count: dimensions.reduce(1, *))
      let size = dimensions[0] * dimensions[1]
      for (z, slice) in masks { output.replaceSubrange((z * size)..<((z + 1) * size), with: slice) }
      return output
    }
  }
  public func maskSnapshot() -> MaskSnapshot {
    MaskSnapshot(dimensions: document.dimensions, masks: masks)
  }
  public func maskData() -> Data { maskSnapshot().packed() }
  public func maskSlice(_ slice: Int) -> Data? { masks[slice] }
  public func encoded() throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let data = try encoder.encode(document)
    guard data.count <= Self.maxFile else { throw EditError.limitExceeded }
    return data
  }
  /// Validation and replay finish before the existing document is replaced.
  public func load(_ data: Data, expectedSeriesUID: String) throws {
    guard data.count <= Self.maxFile else { throw EditError.limitExceeded }
    let incoming = try JSONDecoder().decode(EditDocument.self, from: data)
    guard document.seriesUID == expectedSeriesUID, incoming.seriesUID == expectedSeriesUID else {
      throw EditError.wrongSeries
    }
    guard incoming.dimensions == document.dimensions, incoming.spacing == document.spacing else {
      throw EditError.invalidDocument
    }
    let rebuilt = try EditStore(document: incoming)
    document = rebuilt.document
    masks = rebuilt.masks
    paintedCounts = rebuilt.paintedCounts
    replayWork = rebuilt.replayWork
    encodedBytes = rebuilt.encodedBytes
    revision += 1
    maskRevision += 1
    lastSlice = nil
    past.removeAll()
    future.removeAll()
    historyCells = 0
  }
  private func remember(_ change: Change, _ delta: Int) {
    revision += 1
    encodedBytes += delta
    future.removeAll()
    past.append(Entry(change: change, byteDelta: delta))
    historyCells = past.reduce(0) { result, value in
      if case .paint(_, let cells, _) = value.change { return result + cells.count }
      return result
    }
    while past.count > 100 || historyCells > Self.maxHistoryCells {
      if case .paint(_, let cells, _) = past.removeFirst().change { historyCells -= cells.count }
    }
  }
  private func apply(_ stroke: BrushStroke, cells: [Int]) throws {
    let size = document.dimensions[0] * document.dimensions[1]
    if masks[stroke.slice] == nil && !cells.isEmpty {
      if stroke.erase { return }
      guard (masks.count + 1) * size <= Self.maxMask else { throw EditError.limitExceeded }
      masks[stroke.slice] = Data(count: size)
    }
    set(slice: stroke.slice, cells: cells, value: stroke.erase ? 0 : 1)
  }
  private func set(slice: Int, cells: [Int], value: UInt8) {
    guard !cells.isEmpty else { return }
    // Remove the buffer from the dictionary while mutating to preserve unique storage.
    var data =
      masks.removeValue(forKey: slice)
      ?? Data(count: document.dimensions[0] * document.dimensions[1])
    var count = paintedCounts[slice] ?? 0
    let original = count
    for cell in cells where data[cell] != value {
      data[cell] = value
      count += value == 1 ? 1 : -1
    }
    if count != original {
      if lastSlice != slice { sliceBase = maskRevision }
      lastSlice = slice
      maskRevision += 1
    }
    if count == 0 {
      paintedCounts[slice] = nil
    } else {
      masks[slice] = data
      paintedCounts[slice] = count
    }
  }
  private static func validate(_ d: EditDocument) throws {
    guard d.version == 1 || d.version == 2,
      d.version == 2 || !d.strokes.contains(where: { $0.volumeRuns != nil }), !d.seriesUID.isEmpty,
      d.seriesUID.utf8.count <= 256,
      d.dimensions.count == 3, d.dimensions.allSatisfy({ (1...8192).contains($0) }),
      d.dimensions[0] <= 4096, d.dimensions[1] <= 4096,
      d.dimensions.reduce(1, *) <= 128 * 1024 * 1024,
      d.annotations.count <= 10000, d.strokes.count <= 10000,
      Set(d.annotations.map(\.id)).count == d.annotations.count
    else { throw EditError.invalidDocument }
    if let spacing = d.spacing {
      guard spacing.count == 3, spacing.allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 10000 }) else {
        throw EditError.invalidDocument
      }
    }
    for a in d.annotations { try validate(a, d.dimensions) }
    for s in d.strokes { try validate(s, d.dimensions) }
  }
  private static func validate(_ a: Annotation, _ dims: [Int]) throws {
    let validCount: Bool
    switch a.kind {
    case .line, .box: validCount = a.points.count == 2
    case .angle: validCount = a.points.count == 3
    case .label: validCount = a.points.count == 1
    case .freehand: validCount = (2...4096).contains(a.points.count)
    }
    guard validCount, (0..<dims[2]).contains(a.slice), a.label.utf8.count <= 2048,
      a.points.allSatisfy({
        $0.x.isFinite && $0.y.isFinite && $0.x >= 0 && $0.y >= 0 && $0.x < Double(dims[0])
          && $0.y < Double(dims[1])
      })
    else { throw EditError.invalidGeometry }
  }
  private static func validate(_ s: BrushStroke, _ dims: [Int]) throws {
    guard (0..<dims[2]).contains(s.slice), (1...4096).contains(s.points.count),
      s.radius.isFinite, s.radius >= 0.5, s.radius <= 128,
      s.points.allSatisfy({
        $0.x.isFinite && $0.y.isFinite && abs($0.x) <= Double(dims[0]) * 2
          && abs($0.y) <= Double(dims[1]) * 2
      })
    else {
      throw EditError.invalidGeometry
    }
  }
  private static func raster(_ s: BrushStroke, _ dims: [Int], work: inout Int, limit: Int) throws
    -> [Int]
  {
    var result = Set<Int>()
    func disk(_ p: EditPoint) throws {
      let x0 = max(0, Int(ceil(p.x - s.radius)))
      let x1 = min(dims[0] - 1, Int(floor(p.x + s.radius)))
      let y0 = max(0, Int(ceil(p.y - s.radius)))
      let y1 = min(dims[1] - 1, Int(floor(p.y + s.radius)))
      guard x0 <= x1, y0 <= y1 else { return }
      work += (x1 - x0 + 1) * (y1 - y0 + 1)
      guard work <= limit else { throw EditError.limitExceeded }
      for y in y0...y1 {
        for x in x0...x1 {
          if hypot(Double(x) - p.x, Double(y) - p.y) <= s.radius { result.insert(y * dims[0] + x) }
        }
      }
    }
    try disk(s.points[0])
    for (a, b) in zip(s.points, s.points.dropFirst()) where a != b {
      let steps = max(1, Int(ceil(hypot(b.x - a.x, b.y - a.y) / max(0.5, s.radius * 0.5))))
      for i in 1...steps {
        let t = Double(i) / Double(steps)
        try disk(EditPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
      }
    }
    return Array(result)
  }
}
