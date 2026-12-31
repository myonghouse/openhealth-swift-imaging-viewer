import Foundation

public struct IntensityReport: Decodable, Sendable {
  public let count: Int
  public let min, max, mean, sd: Double
  public let bins: [Int]
  public let ml: Double?
  public let index, hits: Int?
}
public struct RegionProfile: Decodable, Sendable {
  public let frames: [IntensityReport]
  public let selected: Int
  public let area, ml: Double?
  public var csv: String {
    var output = "slice,count,min,max,mean,sd,in_range\n"
    for row in frames {
      guard let index = row.index, let hits = row.hits else { continue }
      output += "\(index+1),\(row.count),\(row.min),\(row.max),\(row.mean),\(row.sd),\(hits)\n"
    }
    return output
  }
}
extension Study {
  public func statistics(
    _ series: Int, slices: ClosedRange<Int>, range: ClosedRange<Double>? = nil,
    segmented: Bool = false
  ) async throws -> IntensityReport {
    let bytes = try await run([
      "op": "stats", "series": series, "start": slices.lowerBound, "end": slices.upperBound,
      "segmented": segmented, "mask": range != nil, "threshold": range?.lowerBound ?? 0,
      "upper": range?.upperBound ?? 0,
    ])
    return try JSONDecoder().decode(IntensityReport.self, from: bytes)
  }
  public func profile(
    _ series: Int, annotation: Annotation, slices: ClosedRange<Int>, range: ClosedRange<Double>,
    ellipse: Bool = false
  ) async throws -> RegionProfile {
    let request = try regionRequest(series, annotation, slices, range, ellipse, "profile")
    return try JSONDecoder().decode(RegionProfile.self, from: await run(request))
  }
  private func regionRequest(
    _ series: Int, _ annotation: Annotation, _ slices: ClosedRange<Int>,
    _ range: ClosedRange<Double>, _ ellipse: Bool, _ op: String
  ) throws -> [String: Any] {
    guard
      annotation.kind == .box
        || (annotation.kind == .freehand && (3...256).contains(annotation.points.count))
    else { throw ViewerError.geometry }
    let region: [String: Any] = [
      "shape": annotation.kind == .freehand ? "polygon" : (ellipse ? "ellipse" : "rect"),
      "points": annotation.points.map { [$0.x, $0.y] }, "first": slices.lowerBound,
      "last": slices.upperBound,
    ]
    return [
      "op": op, "series": series, "region": region, "threshold": range.lowerBound,
      "upper": range.upperBound,
    ]
  }
  public enum RegionMode: String, CaseIterable, Sendable {
    case band, deviation, signal, volume, stl
  }
  public func regionImage(
    _ series: Int, annotation: Annotation, slices: ClosedRange<Int>, range: ClosedRange<Double>,
    ellipse: Bool, mode: RegionMode, display: Display
  ) async throws -> Data {
    let op = mode == .volume ? "roi3d" : (mode == .stl ? "roi_stl" : "review")
    var request = try regionRequest(series, annotation, slices, range, ellipse, op)
    request["index"] = slices.lowerBound
    request["mode"] = mode.rawValue
    request["center"] = display.center
    request["width"] = display.width
    request["size"] = mode == .volume ? 256 : 0
    request["opacity"] = 0.65
    request["yaw"] = display.yaw
    request["pitch"] = display.pitch
    request["patient_orientation"] = display.patientOrientation
    return try await run(request)
  }
  public enum PixelFormat: String, CaseIterable, Sendable { case pgm, txt, raw }
  public func sourcePixels(_ series: Int, slice: Int, format: PixelFormat) async throws -> Data {
    try await run([
      "op": format == .txt ? "export_pixels" : "export_" + format.rawValue, "series": series,
      "index": slice,
    ])
  }
}
