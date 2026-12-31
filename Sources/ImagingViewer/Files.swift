import SwiftUI
import UniformTypeIdentifiers
import ViewerKit

extension Studio {
  func importHistory() {
    guard !loading, !sample, !boundToChart, let existing = study else { return }
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = true
    panel.message = tr(
      "Add earlier studies. Verify patient identity before comparing.",
      "이전 검사를 추가합니다. 비교하기 전에 환자를 확인하세요.")
    guard panel.runModal() == .OK else { return }
    let urls = panel.urls
    let ticket = UUID()
    openingID = ticket
    loading = true
    playing = false
    status = tr("Adding prior study…", "이전 검사 추가 중…")
    opening = Task {
      defer {
        if openingID == ticket {
          loading = false
          status = ""
          opening = nil
        }
      }
      do {
        let next = try await existing.addingHistory(urls)
        guard study?.id == existing.id, openingID == ticket else { return }
        study = next
        showLeft = true
        rendered.removeAll()
        invalidateProbe()
        refreshMask()
      } catch {
        if !Task.isCancelled {
          message = tr(
            "Check for duplicate, incomplete or oversized studies.", "중복, 누락 또는 크기 제한을 확인하세요.")
        }
      }
    }
  }
  func destination(_ ext: String) -> URL? {
    let p = NSSavePanel()
    p.nameFieldStringValue = "OpenHealth-\(seriesIndex+1)." + ext
    p.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
    p.canCreateDirectories = true
    if ["pgm", "txt", "raw"].contains(ext) {
      p.message = tr(
        "Source axial pixels without annotations. Check for identifying text before sharing.",
        "주석 없는 축상 원본 픽셀입니다. 공유 전에 영상 속 개인정보를 확인하세요.")
    }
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
    let axial = xyz[2]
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
        if let format = Study.PixelFormat(rawValue: ext) {
          data = try await study.sourcePixels(n, slice: axial, format: format)
        } else if ext == "stl", let stl {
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
}
