import Foundation
import OpenHealthImaging

/// Series identifiers stay in memory. Never partition a series by an arbitrary file count.
public struct DirectoryIndex: Sendable {
  public struct Group: Identifiable, Sendable {
    public let id = UUID()
    public let modality: String
    public let dimensions: [Int]
    public var files: [URL]
  }
  public let groups: [Group]
  public let unclassified: [URL]
  private struct Header: Decodable {
    let key: String
    let modality: String
    let dims: [Int]
  }

  public static func scan(_ root: URL) async throws -> Self {
    let session = try ImagingSession()
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
    var failed = false
    guard
      let walker = FileManager.default.enumerator(
        at: root, includingPropertiesForKeys: Array(keys),
        options: [.skipsHiddenFiles, .skipsPackageDescendants],
        errorHandler: { _, _ in
          failed = true
          return false
        })
    else { throw ViewerError.empty }
    var groups = [Group]()
    var positions = [String: Int]()
    var other = [URL]()
    var count = 0
    while let url = walker.nextObject() as? URL {
      try Task.checkCancellation()
      let values = try url.resourceValues(forKeys: keys)
      guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
      count += 1
      guard count <= 100_000 else { throw ViewerError.limit }
      guard let size = values.fileSize, size > 0, size <= 128 << 20,
        let bytes = try? Data(contentsOf: url, options: .mappedIfSafe),
        let info = try? await session.execute(#"{"op":"folder_info"}"#, bytes: bytes),
        let header = try? JSONDecoder().decode(Header.self, from: info),
        header.dims.count == 3
      else {
        other.append(url)
        continue
      }
      // Missing identifiers must never merge unrelated objects.
      let key = header.key.isEmpty ? UUID().uuidString : header.key
      if let i = positions[key] {
        groups[i].files.append(url)
      } else {
        positions[key] = groups.count
        groups.append(Group(modality: header.modality, dimensions: header.dims, files: [url]))
      }
    }
    guard !failed else { throw ViewerError.invalid }
    return Self(groups: groups.sorted { $0.files.count > $1.files.count }, unclassified: other)
  }
}
