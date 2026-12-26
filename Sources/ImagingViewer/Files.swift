import SwiftUI
import UniformTypeIdentifiers
import ViewerKit

extension Studio {
  private func destination(_ ext: String) -> URL? {
    let p = NSSavePanel()
    p.nameFieldStringValue = "OpenHealth-\(seriesIndex+1)." + ext
    p.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
    p.canCreateDirectories = true
    if ["dcm", "png"].contains(ext) {
      p.message = tr(
        "Rendered pixels only, without vector notes or calibration. Check for identifying text in the image before sharing.",
        "벡터 주석과 보정을 제외한 표시 픽셀입니다. 공유 전 영상 속 개인정보를 확인하세요.")
    }
    guard p.runModal() == .OK, let url = p.url else { return nil }
    if study?.isSource(url) == true {
      message = tr("Choose a new file. The source is read-only.", "원본은 읽기 전용입니다. 다른 파일명을 선택하세요.")
      return nil
    }
    return url
  }
  func saveNotes() {
    guard let store, series?.portable == true, let url = destination("ohmarks") else { return }
    do {
      try store.encoded().write(to: url, options: .atomic)
      dirty.remove(seriesIndex)
    } catch { message = tr("Annotations could not be saved.", "주석 저장에 실패했습니다.") }
  }
  func importNotes() {
    guard let store, let s = series, s.portable else { return }
    let p = NSOpenPanel()
    p.allowedContentTypes = [UTType(filenameExtension: "ohmarks") ?? .data]
    guard p.runModal() == .OK, let url = p.url,
      !dirty.contains(seriesIndex) || confirm(tr("Replace annotations?", "주석을 교체할까요?"))
    else { return }
    do {
      let meta = try url.resourceValues(forKeys: [.fileSizeKey])
      guard (meta.fileSize ?? 0) <= 32 * 1024 * 1024 else { throw ViewerError.limit }
      try store.load(Data(contentsOf: url), expectedSeriesUID: s.reference)
      revision += 1
      dirty.remove(seriesIndex)
      refreshMask()
      inspector = 1
    } catch {
      message = tr(
        "Invalid annotation file or different source geometry.", "주석 파일이 잘못되었거나 다른 시리즈의 자료입니다.")
    }
  }
  func export(_ ext: String) {
    guard let study else { return }
    if maskUnavailable {
      message = tr("Wait for a valid mask before exporting.", "마스크를 표시한 후 내보낼 수 있습니다.")
      return
    }
    playing = false
    let p = currentPlane
    let n = seriesIndex
    let i = p.projection ? 0 : xyz[p.axes[2]]
    let d = display
    let stl = mesh
    let slice = sliceMask(p, i)
    guard let url = destination(ext) else { return }
    Task {
      do {
        let data: Data
        if ext == "stl", let stl {
          data = stl
        } else {
          let frame = try await study.render(n, plane: p, index: i, display: d, sliceMask: slice)
          data = try await Task.detached(priority: .userInitiated) {
            if ext == "dcm" {
              return try SecondaryCapture.encode(
                rgba: frame.pixels, width: frame.image.width, height: frame.image.height)
            }
            guard ext == "png",
              let png = NSBitmapImageRep(cgImage: frame.image).representation(
                using: .png, properties: [:])
            else { throw ViewerError.invalid }
            return png
          }.value
        }
        try data.write(to: url, options: .atomic)
      } catch { message = tr("Export failed.", "내보내기에 실패했습니다.") }
    }
  }
  func autoWindow() {
    guard let study else { return }
    let n = seriesIndex
    let i = xyz[2]
    Task {
      do {
        let w = try await study.autoWindow(n, index: i)
        guard self.study?.id == study.id, n == seriesIndex, xyz[2] == i else { return }
        display.center = w.center
        display.width = w.width
      } catch { message = tr("No automatic window is available.", "자동 창 조절을 사용할 수 없습니다.") }
    }
  }
}
