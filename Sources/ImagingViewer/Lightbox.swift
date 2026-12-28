import SwiftUI
import ViewerKit

enum LightboxRange {
  static func indices(total: Int, anchor: Int, columns: Int) -> Range<Int> {
    guard total > 0 else { return 0..<0 }
    let side = columns == 3 ? 3 : 2
    let count = min(total, side * side)
    let selected = max(0, min(total - 1, anchor))
    let start = max(0, min(total - count, selected - (count - 1) / 2))
    return start..<(start + count)
  }

  static func shift(total: Int, anchor: Int, columns: Int, pages: Int) -> Int {
    guard total > 0 else { return 0 }
    let current = max(0, min(total - 1, anchor))
    let side = columns == 3 ? 3 : 2
    let delta = max(-1, min(1, pages)) * side * side
    return max(0, min(total - 1, current + delta))
  }
}

private struct LightboxKey: Equatable {
  let study: UUID
  let series: Int
  let slices: Range<Int>
  let display: Display
  let mask: Int
  let unavailable: Bool
  let pending: Bool
}

struct Lightbox: View {
  @Bindable var m: Studio
  var onOpen: (() -> Void)? = nil
  @State private var columns = 2
  @State private var anchor: Int?
  @State private var frames: [Int: CGImage] = [:]
  @State private var shown: LightboxKey?
  @State private var failures = Set<Int>()

  var body: some View {
    Group {
      if let study = m.study, let series = m.series, series.dims.count == 3,
        series.dims.allSatisfy({ $0 > 0 })
      {
        sheet(study, series)
      } else {
        ContentUnavailableView(
          tr("No series selected", "선택한 시리즈 없음"), systemImage: "square.grid.2x2")
      }
    }
    .onChange(of: m.study?.id) { _, _ in anchor = nil }
    .onChange(of: m.seriesIndex) { _, _ in anchor = nil }
    .onChange(of: m.xyz[2]) { _, _ in anchor = nil }
  }

  private func sheet(_ study: Study, _ series: Series) -> some View {
    let center = anchor ?? m.xyz[2]
    let range = LightboxRange.indices(total: series.dims[2], anchor: center, columns: columns)
    let request = LightboxKey(
      study: study.id, series: m.seriesIndex, slices: range,
      display: m.display.renderParameters(for: .axial),
      mask: m.maskVersion, unavailable: m.maskUnavailable, pending: m.maskPending)
    return VStack(spacing: 10) {
      GeometryReader { geometry in
        let height = max(90, (geometry.size.height - CGFloat(columns - 1) * 5) / CGFloat(columns))
        ScrollView {
          LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: columns), spacing: 5
          ) {
            ForEach(range, id: \.self) { index in
              tile(series, index, request).frame(height: height)
            }
          }
        }
      }
    }
    .padding(10)
    .background(Color.black)
    .safeAreaInset(edge: .top, spacing: 0) {
      controls(series, range, center).background(.bar)
    }
    .task(id: request) {
      frames = [:]
      failures = []
      shown = request
      guard !request.unavailable else { return }
      // Keep at most one native render in flight and nine retained frames.
      let order = Array(range).sorted { abs($0 - center) < abs($1 - center) }
      for index in order {
        do {
          try Task.checkCancellation()
          let mask = m.sliceMask(.axial, index)
          let frame = try await study.render(
            request.series, plane: .axial, index: index, display: request.display, sliceMask: mask)
          try Task.checkCancellation()
          guard shown == request, frame.index == index else { return }
          frames[index] = try thumbnail(frame.image)
        } catch {
          guard !Task.isCancelled, shown == request else { return }
          failures.insert(index)
        }
      }
    }
  }

  private func controls(_ series: Series, _ range: Range<Int>, _ center: Int) -> some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 3) {
        Text(tr("Axial contact sheet", "축상 연속 단면")).font(.headline)
        Text("#\(m.seriesIndex + 1) · \(series.modality) · \(series.label)")
          .font(.caption).foregroundStyle(.secondary).lineLimit(1)
      }
      Spacer(minLength: 8)
      Text("\(range.lowerBound + 1)–\(range.upperBound) / \(series.dims[2])")
        .font(.callout.monospacedDigit()).fixedSize()
      Picker(tr("Grid", "배치"), selection: $columns) {
        Text("2 × 2").tag(2)
        Text("3 × 3").tag(3)
      }.pickerStyle(.segmented).frame(width: 130)
      Button {
        anchor = LightboxRange.shift(
          total: series.dims[2], anchor: center, columns: columns, pages: -1)
      } label: {
        Image(systemName: "chevron.left")
      }
      .disabled(range.lowerBound == 0)
      .accessibilityLabel(tr("Previous slices", "이전 단면"))
      Button {
        anchor = LightboxRange.shift(
          total: series.dims[2], anchor: center, columns: columns, pages: 1)
      } label: {
        Image(systemName: "chevron.right")
      }
      .disabled(range.upperBound == series.dims[2])
      .accessibilityLabel(tr("Next slices", "다음 단면"))
      Button(tr("Current", "현재 단면")) { anchor = nil }
        .disabled(range.contains(m.xyz[2]) && anchor == nil)
    }
    .padding(12)
  }

  private func tile(_ series: Series, _ index: Int, _ request: LightboxKey) -> some View {
    Button {
      guard m.study?.id == request.study, m.seriesIndex == request.series, !m.loading else {
        return
      }
      m.playing = false
      m.active = .axial
      m.xyz[2] = index
      m.setLayout(.single)
      onOpen?()
    } label: {
      GeometryReader { geometry in
        let map = Mapping(
          size: geometry.size, series: series, plane: .axial, zoom: 1, offset: .zero)
        ZStack {
          Color.black
          if shown == request, let image = frames[index] {
            Image(decorative: image, scale: 1).resizable().interpolation(.high)
              .frame(width: map.rect.width, height: map.rect.height)
              .position(x: map.rect.midX, y: map.rect.midY)
          } else if request.unavailable || (shown == request && failures.contains(index)) {
            Text(
              request.pending
                ? tr("Updating mask…", "마스크 갱신 중…") : tr("Rendering unavailable", "렌더링 불가")
            )
            .font(.caption).foregroundStyle(.orange)
          } else {
            ProgressView().controlSize(.small)
          }
          VStack {
            HStack {
              Text("\(index + 1) / \(series.dims[2])").monospacedDigit()
              Spacer()
              if index == m.xyz[2] { Image(systemName: "scope").foregroundStyle(Color.accent) }
            }
            Spacer()
            HStack {
              Text("W \(fmt(request.display.width))  L \(fmt(request.display.center))")
              Spacer()
            }.font(.system(size: 10, design: .monospaced))
          }
          .font(.caption).foregroundStyle(.white).padding(9)
          .shadow(color: .black, radius: 2)
        }.clipped()
      }
      .overlay(
        Rectangle().strokeBorder(
          index == m.xyz[2] ? Color.accent : .white.opacity(0.18),
          lineWidth: index == m.xyz[2] ? 2 : 1)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(tr("Open the source slice at full resolution", "원본 해상도의 단면 열기"))
    .accessibilityLabel(tr("Open axial slice", "축상 단면 열기") + " \(index + 1) / \(series.dims[2])")
    .accessibilityAddTraits(index == m.xyz[2] ? .isSelected : [])
  }

  private func thumbnail(_ image: CGImage) throws -> CGImage {
    let scale = min(1, 512 / Double(max(image.width, image.height)))
    let width = max(1, Int(Double(image.width) * scale))
    let height = max(1, Int(Double(image.height) * scale))
    guard
      let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw ViewerError.limit }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    guard let result = context.makeImage() else { throw ViewerError.invalid }
    return result
  }
}
