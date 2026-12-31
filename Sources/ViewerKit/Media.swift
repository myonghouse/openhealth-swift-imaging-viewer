import Foundation
import OpenHealthImaging

public typealias AtlasGeometry = AnatomyGeometry

public enum AnatomyAtlas {
  public static func load(_ url: URL) async throws -> AtlasGeometry {
    try Task.checkCancellation()
    let result = try await ImagingSession().anatomy(glb: DICOMFiles.read(url))
    try Task.checkCancellation()
    return result
  }
}

extension Study {
  public func movie(_ series: Int) async throws -> Data {
    guard catalog.series.indices.contains(series), catalog.series[series].video else {
      throw ViewerError.invalid
    }
    return try await run(["op": "video", "series": series])
  }

  /// Return a reversible sparse change, leaving the live segmentation untouched.
  public func sphere(
    _ series: Int, center: GridPoint, radiusMM: Double, erase: Bool,
    snapshot: EditStore.MaskSnapshot
  ) async throws -> BrushStroke? {
    guard catalog.series.indices.contains(series), radiusMM.isFinite, (0.5...50).contains(radiusMM)
    else { throw ViewerError.invalid }
    let s = catalog.series[series]
    guard s.stack, s.dims == snapshot.dimensions,
      center.coordinates.enumerated().allSatisfy({ (0..<s.dims[$0.offset]).contains($0.element) })
    else { throw ViewerError.geometry }
    return try await session.sphereChange(series, center, radiusMM, erase, snapshot, s)
  }
}

extension ImagingSession {
  // A single actor turn prevents a renderer from observing the temporary edit.
  fileprivate func sphereChange(
    _ n: Int, _ center: GridPoint, _ radius: Double, _ erase: Bool,
    _ snapshot: EditStore.MaskSnapshot, _ s: Series
  ) throws -> BrushStroke? {
    try Task.checkCancellation()
    // Never clear a preexisting volume based solely on a caller's snapshot.
    if snapshot.masks.isEmpty {
      do {
        _ = try segmentation(series: n, slices: center.z...center.z)
        throw ViewerError.invalid
      } catch ImagingError.response("mask") {}
    }
    let old = try brushSegmentation(
      series: n, voxel: center.coordinates, radiusMM: radius, erase: erase)
    guard !old.isEmpty else { return nil }
    // Restore before propagating any error, including cancellation.
    let change = Result<BrushStroke?, Error> {
      try changedRows(n, center, radius, erase, snapshot, s)
    }
    if snapshot.masks.isEmpty {
      try clearSegmentation(series: n)
    } else {
      do {
        _ = try brushSegmentation(
          series: n, voxel: center.coordinates, radiusMM: radius, erase: erase, restore: old)
      } catch {
        try setSegmentation(snapshot.packed(), series: n)
      }
    }
    return try change.get()
  }
  private func changedRows(
    _ n: Int, _ center: GridPoint, _ radius: Double, _ erase: Bool,
    _ snapshot: EditStore.MaskSnapshot, _ s: Series
  ) throws -> BrushStroke? {
    let size = s.dims[0] * s.dims[1]
    let extent = s.spacing.enumerated().map {
      Int(min(Double(s.dims[$0.offset]), ceil(radius / $0.element) + 1))
    }
    var spans = [Range<Int>]()
    for z in max(0, center.z - extent[2])...min(s.dims[2] - 1, center.z + extent[2]) {
      try Task.checkCancellation()
      let plane = try segmentationPlane(series: n, plane: .axial, index: z)
      let prior = snapshot.masks[z]
      guard plane.count == size else { throw ViewerError.geometry }
      for y in max(0, center.y - extent[1])...min(s.dims[1] - 1, center.y + extent[1]) {
        let lo = y * s.dims[0] + max(0, center.x - extent[0])
        let hi = y * s.dims[0] + min(s.dims[0], center.x + extent[0] + 1)
        var start: Int?
        for i in lo...hi {
          if i < hi && plane[i] != (prior?[i] ?? 0) {
            guard plane[i] == (erase ? 0 : 1) else { throw ViewerError.invalid }
            if start == nil { start = i }
          } else if let a = start {
            spans.append((z * size + a)..<(z * size + i))
            guard spans.count <= 100_000 else { throw EditError.limitExceeded }
            start = nil
          }
        }
      }
    }
    guard !spans.isEmpty else { return nil }
    var stroke = BrushStroke(
      slice: center.z, points: [EditPoint(x: Double(center.x), y: Double(center.y))],
      radius: radius, erase: erase)
    stroke.volumeRuns = spans
    return stroke
  }
}
