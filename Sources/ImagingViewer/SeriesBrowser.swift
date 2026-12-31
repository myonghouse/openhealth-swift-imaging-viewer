import SwiftUI
import ViewerKit

struct Browser: View {
  @Bindable var m: Studio
  let study: Study
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Label(tr("Series", "시리즈"), systemImage: "square.stack.3d.up").font(.headline)
        Spacer()
        Text(study.catalog.series.count.formatted()).font(.caption.bold()).monospacedDigit()
          .padding(.horizontal, 8).padding(.vertical, 3).background(.quaternary, in: Capsule())
      }.padding(14)
      List {
        ForEach(study.catalog.series.indices, id: \.self) { i in
          let s = study.catalog.series[i]
          Button {
            if i != m.seriesIndex { m.select(i) }
          } label: {
            VStack(alignment: .leading, spacing: 6) {
              Thumbnail(study: study, s: s, n: i).frame(height: 94).frame(maxWidth: .infinity)
              HStack {
                Text(s.modality).font(.headline)
                if i == m.seriesIndex { Image(systemName: "checkmark").accessibilityHidden(true) }
                if m.dirty.contains(i) {
                  Image(systemName: "pencil.circle.fill").foregroundStyle(.orange)
                    .accessibilityLabel(tr("Unsaved edits", "저장하지 않은 편집"))
                }
                Spacer()
                Text("\(s.dims[2])").monospacedDigit()
                Image(systemName: "square.stack").font(.caption)
              }
              Text(m.seriesTitle(i))
                .font(.callout).lineLimit(2).foregroundStyle(.secondary)
            }.padding(.vertical, 6).contentShape(Rectangle())
          }.buttonStyle(.plain)
            .accessibilityAddTraits(i == m.seriesIndex ? .isSelected : [])
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
      }.listStyle(.sidebar)
      if !m.boundToChart {
        Divider()
        Menu(tr("Sample studies", "샘플 검사")) {
          Button(tr("Multimodality", "다중 영상")) { m.open() }
          Button(tr("Follow-up CT", "추적 CT")) { m.open(history: true) }
        }.padding(12)
      }
    }.id(study.id)
  }
}
extension Studio {
  func seriesTitle(_ index: Int) -> String {
    guard let rows = study?.catalog.series, rows.indices.contains(index) else { return "" }
    guard sample && Locale.preferredLanguages.first?.hasPrefix("ko") != true else {
      return rows[index].label
    }
    let names =
      rows.count == 2
      ? ["Chest · Current", "Chest · Prior"]
      : ["Chest · Volume", "PET · Aligned", "X-ray · AP", "MR angiography", "MR · Baseline"]
    return names.indices.contains(index) ? names[index] : rows[index].label
  }
}
struct Thumbnail: View {
  let study: Study, s: Series, n: Int
  @State private var image: CGImage?
  var body: some View {
    ZStack {
      Color.black
      if let image {
        Image(decorative: image, scale: 1).resizable().aspectRatio(
          s.aspect(.axial), contentMode: .fit)
      } else {
        Image(systemName: s.video ? "video" : "square.stack").foregroundStyle(.secondary)
      }
    }.clipShape(RoundedRectangle(cornerRadius: 10))
      .task(id: study.id) {
        guard !Task.isCancelled, !s.video else { return }
        var d = Display()
        d.center = s.window[0]
        d.width = s.window[1]
        if let f = try? await study.render(n, plane: .axial, index: s.middle[2], display: d) {
          guard !Task.isCancelled else { return }
          let scale = min(1, 280.0 / Double(max(f.image.width, f.image.height)))
          let w = max(1, Int(Double(f.image.width) * scale))
          let h = max(1, Int(Double(f.image.height) * scale))
          if let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
          {
            ctx.interpolationQuality = .medium
            ctx.draw(f.image, in: CGRect(x: 0, y: 0, width: w, height: h))
            image = ctx.makeImage()
          }
        }
      }
  }
}
private struct MeshRequest: Equatable {
  let study: UUID
  let n, mask: Int
  let threshold, upper: Double
  let segmented: Bool
}
struct SurfacePanel: View {
  @Bindable var m: Studio
  let study: Study
  @State private var failed = false
  var body: some View {
    let request = MeshRequest(
      study: study.id, n: m.seriesIndex, mask: m.maskVersion, threshold: m.display.threshold,
      upper: m.display.upper, segmented: m.display.segment)
    let settings = m.display
    ZStack {
      Color.black
      if m.maskUnavailable {
        Text(tr("Waiting for mask", "마스크 대기 중"))
      } else if let data = m.mesh, let series = m.series {
        SurfaceView(
          data: data, series: series, selection: m.finder.selected, marker: m.finder.point
        ) { p, overlay in
          if !overlay { m.finder.selected = nil }
          m.center(p, jump: true)
        }
      } else if failed {
        Text(tr("No surface. Adjust the threshold or mask.", "표면이 없습니다. 임계값이나 마스크를 변경하세요."))
      } else {
        ProgressView(tr("Building surface…", "표면 생성 중…"))
      }
    }.task(id: request) {
      m.mesh = nil
      failed = false
      guard !m.maskUnavailable else { return }
      do {
        try await Task.sleep(for: .milliseconds(200))
        let data = try await study.surface(
          request.n, display: settings, stride: settings.segment ? 1 : 2)
        try Task.checkCancellation()
        m.mesh = data
      } catch { if !Task.isCancelled { failed = true } }
    }
  }
}
