import SwiftUI
import UniformTypeIdentifiers
import ViewerKit

struct ExportFile: FileDocument {
  static var readableContentTypes: [UTType] { [.data] }
  let bytes: Data
  init(_ data: Data) { bytes = data }
  init(configuration: ReadConfiguration) throws {
    guard let data = configuration.file.regularFileContents else { throw ViewerError.invalid }
    bytes = data
  }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: bytes)
  }
}

@MainActor @Observable final class MobileFiles {
  var showImport = false
  var mode = "dcm"
  var showExport = false
  var output: ExportFile?
  var filename = ""
  var source: UUID?
  var revision: Int?
  var index: Int?
  var panel: MobilePanel?
  func read(_ ext: String) {
    mode = ext
    panel = nil
    Task {
      try? await Task.sleep(for: .milliseconds(350))
      showImport = true
    }
  }
  func receive(_ urls: [URL], m: Studio, confirmed: Bool = false) {
    guard let url = urls.first else { return }
    if mode != "ohmarks" {
      m.open(urls)
      return
    }
    guard let s = m.series, s.portable, let store = m.store else { return }
    if m.dirty.contains(m.seriesIndex) && !confirmed {
      m.pendingDiscard = { [weak self, weak m] in
        guard let m else { return }
        self?.receive(urls, m: m, confirmed: true)
      }
      return
    }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    do {
      guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 16 * 1024 * 1024
      else { throw ViewerError.limit }
      try store.load(Data(contentsOf: url), expectedSeriesUID: s.reference)
      m.revision += 1
      m.dirty.remove(m.seriesIndex)
      m.refreshMask()
      m.inspector = 1
      panel = .settings
    } catch { m.message = tr("Cannot load edits for this series.", "이 시리즈의 편집 파일을 열 수 없습니다.") }
  }
  func write(_ ext: String, m: Studio) {
    guard let study = m.study else { return }
    let store = m.store
    let n = m.seriesIndex
    let view = m.currentPlane
    let slice = view.projection ? 0 : m.xyz[view.axes[2]]
    let mask = m.sliceMask(view, slice)
    let d = m.display
    let mesh = m.mesh
    let rev = store?.revision
    let version = m.maskVersion
    panel = nil
    m.playing = false
    Task {
      do {
        let data: Data
        switch ext {
        case "ohmarks":
          guard let store else { throw ViewerError.invalid }
          data = try store.encoded()
        case "stl":
          guard let mesh, !m.maskUnavailable else { throw ViewerError.invalid }
          data = mesh
        default:
          guard !m.maskUnavailable else { throw ViewerError.invalid }
          let frame = try await study.render(
            n, plane: view, index: slice, display: d, sliceMask: mask)
          if ext == "dcm" {
            data = try await Task.detached {
              try SecondaryCapture.encode(
                rgba: frame.pixels, width: frame.image.width, height: frame.image.height)
            }.value
          } else {
            guard let png = UIImage(cgImage: frame.image).pngData() else {
              throw ViewerError.invalid
            }
            data = png
          }
        }
        try await Task.sleep(for: .milliseconds(350))
        guard m.study?.id == study.id, m.seriesIndex == n, m.maskVersion == version else { return }
        output = ExportFile(data)
        filename = "OpenHealth-\(n+1).\(ext)"
        source = study.id
        index = n
        revision = ext == "ohmarks" ? rev : nil
        showExport = true
      } catch { m.message = tr("Export failed.", "내보내기에 실패했습니다.") }
    }
  }
}
extension Studio {
  func importNotes() { mobileFiles.read("ohmarks") }
  func saveNotes() { mobileFiles.write("ohmarks", m: self) }
}
