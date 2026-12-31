import Foundation
import OpenHealthImaging

public enum DICOMFiles {
  public struct Field: Decodable, Sendable {
    public let tag: [UInt16]
    public let keyword: String?
    public let value: String?
    public let editable: Bool
  }
  public static func read(_ file: URL) throws -> Data {
    let v = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
    guard v.isRegularFile == true, v.isSymbolicLink != true, let size = v.fileSize,
      size <= 128 << 20
    else { throw ViewerError.limit }
    let data = try Data(contentsOf: file)
    guard data.count <= 128 << 20 else { throw ViewerError.limit }
    return data
  }
  public static func directory(_ url: URL) async throws -> [URL] {
    let root = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
    let list = try await ImagingSession().execute(#"{"op":"dicomdir"}"#, bytes: read(url))
    let paths = try JSONDecoder().decode([String].self, from: list)
    guard !paths.isEmpty, paths.count <= 4096 else { throw ViewerError.limit }
    return try paths.map { path in
      var file = root
      for part in path.split(separator: "/") {
        file.appendPathComponent(String(part))
        guard try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
          throw ViewerError.invalid
        }
      }
      guard file.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(root.path + "/")
      else { throw ViewerError.invalid }
      return file
    }
  }
  public static func archive(_ files: [URL]) async throws -> Data {
    let session = try ImagingSession()
    guard !files.isEmpty, files.count <= 4096 else { throw ViewerError.limit }
    _ = try await session.execute(#"{"op":"export_begin"}"#)
    var total = 0
    for file in files {
      try Task.checkCancellation()
      let bytes = try read(file)
      total += bytes.count
      guard total <= 512 << 20 else { throw ViewerError.limit }
      _ = try await session.execute(#"{"op":"export_add"}"#, bytes: bytes)
    }
    return try await session.execute(#"{"op":"export_finish"}"#)
  }
  public static func movie(_ file: URL) async throws -> Data {
    let study = try await Study.open([file])
    guard study.catalog.series.count == 1, study.catalog.series[0].video else {
      throw ViewerError.invalid
    }
    return try await study.run(["op": "video", "series": 0])
  }
  public static func pdf(_ file: URL) async throws -> Data {
    try await ImagingSession().embeddedPDF(read(file))
  }
  public static func metadata(_ data: Data) async throws -> [Field] {
    let rows = try await ImagingSession().execute(#"{"op":"metadata"}"#, bytes: data)
    return try JSONDecoder().decode([Field].self, from: rows)
  }
  public static func editedCopy(_ data: Data, field: Field, value: String) async throws -> Data {
    guard field.editable, field.tag.count == 2 else { throw ViewerError.invalid }
    let request: [String: Any] = [
      "op": "metadata_export", "edits": [["tag": field.tag, "value": value] as [String: Any]],
    ]
    let command = String(
      decoding: try JSONSerialization.data(withJSONObject: request), as: UTF8.self)
    return try await ImagingSession().execute(command, bytes: data)
  }
}
