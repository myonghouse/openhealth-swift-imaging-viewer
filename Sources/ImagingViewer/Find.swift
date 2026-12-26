import SwiftUI
import ViewerKit

extension Structure.Shape {
  var label: String {
    switch self {
    case .rounded: return tr("Round · nodule-like", "둥근 형태 · 결절 유사")
    case .tubular: return tr("Tube · vessel-like", "관형 · 혈관 유사")
    case .linear: return tr("Line", "선형")
    }
  }
  var tint: Color {
    switch self {
    case .tubular: return .cyan
    case .linear: return .mint
    case .rounded: return .orange
    }
  }
}

@MainActor @Observable final class FinderState {
  var low = 0.0
  var high = 1.0
  var progress = 0.0
  var busy = false
  var problem: String?
  var report: StructureSearch?
  var selected: Structure?
  var point: GridPoint?
  var pathIndex = 0
  var route = UUID()
  @ObservationIgnored private var job: Task<Void, Never>?
  func invalidate() {
    route = UUID()
    job?.cancel()
    job = nil
    busy = false
    progress = 0
    problem = nil
    report = nil
    selected = nil
    point = nil
    pathIndex = 0
  }
  func reset(_ s: Series, sample: Bool) {
    invalidate()
    if sample && s.modality == "CT" {
      low = 66
      high = 145
    } else if sample && s.modality == "MR" {
      low = 475
      high = 1600
    } else {
      low = s.window[0]
      high = low + max(1, s.window[1] / 2)
    }
  }
  func search(in model: Studio) {
    guard let study = model.study, let s = model.series, s.stack, low.isFinite, high.isFinite,
      low < high
    else { return }
    invalidate()
    model.playing = false
    let ticket = route
    let n = model.seriesIndex
    let from = low
    let to = high
    busy = true
    job = Task { [weak self] in
      do {
        let result = try await study.structures(n, lower: from, upper: to) { [weak self] value in
          Task { @MainActor in
            guard let self, self.route == ticket, self.busy else { return }
            self.progress = value
          }
        }
        try Task.checkCancellation()
        guard let self, route == ticket else { return }
        busy = false
        report = result
      } catch {
        guard let self, !Task.isCancelled, route == ticket else { return }
        busy = false
        problem = tr(
          "Search stopped. Check stack geometry and intensity bounds.",
          "탐색을 중단했습니다. 스택 형상과 강도 범위를 확인하세요.")
      }
    }
  }
}
extension Studio {
  func center(_ p: GridPoint, jump: Bool) {
    guard let s = series, zip(p.coordinates, s.dims).allSatisfy({ $0 >= 0 && $0 < $1 }) else {
      return
    }
    playing = false
    finder.point = p
    if let path = finder.selected?.path, let i = path.firstIndex(of: p) { finder.pathIndex = i }
    if jump {
      setLayout(.grid)
      viewportReset += 1
    }
    xyz = p.coordinates
    crosshair = true
    invalidateProbe()
    showRight = true
    inspector = 3
  }
  func inspect(_ item: Structure) {
    guard let row = finder.report?.items.first(where: { $0.id == item.id }) else { return }
    finder.selected = row
    finder.pathIndex =
      row.path.indices.min { a, b in
        let q = row.anchor
        func dist(_ i: Int) -> Int {
          let v = row.path[i]
          return abs(q.x - v.x) + abs(q.y - v.y) + abs(q.z - v.z)
        }
        return dist(a) < dist(b)
      } ?? 0
    if layout != .surface { setLayout(.surface) }
    center(row.anchor, jump: false)
  }
}

struct FindPanel: View {
  @Bindable var m: Studio
  @Bindable var finder: FinderState
  let s: Series
  var body: some View {
    Text(tr("3D structure search", "3D 구조 탐색")).font(.headline)
    if !s.stack || s.color || !["CT", "MR"].contains(s.modality) {
      Text(
        tr(
          "Select a grayscale CT or MR stack with spatial coordinates.",
          "공간 좌표가 있는 흑백 CT 또는 MR 스택을 선택하세요.")
      ).foregroundStyle(.secondary)
    } else {
      Text(
        tr("Intensity range", "강도 범위") + " · "
          + ((s.unit ?? "").isEmpty ? tr("Stored scale", "원본 척도") : s.unit!)
      ).font(.caption).foregroundStyle(.secondary)
      HStack {
        TextField(tr("Min", "하한"), value: $finder.low, format: .number)
        Text("–")
        TextField(tr("Max", "상한"), value: $finder.high, format: .number)
      }.textFieldStyle(.roundedBorder).disabled(finder.busy)
      if finder.busy {
        ProgressView(value: finder.progress)
        Button(tr("Cancel search", "탐색 취소")) { finder.invalidate() }
      } else {
        HStack {
          Button(tr("Find shapes", "형태 찾기")) { finder.search(in: m) }.buttonStyle(
            .borderedProminent
          ).disabled(!(finder.low < finder.high && finder.low.isFinite && finder.high.isFinite))
          Button(tr("Reset", "초기화")) { finder.reset(s, sample: m.sample) }
        }
      }
      Text(
        tr(
          "Source intensities only. Shape matches can miss or merge structures. For evaluation only.",
          "원본 강도로 형태를 찾습니다. 누락되거나 주변 조직과 합쳐질 수 있습니다. 평가용입니다.")
      ).font(.caption).foregroundStyle(.secondary)
      if let error = finder.problem { Text(error).foregroundStyle(.orange) }
      if let p = finder.point {
        Divider()
        Text("X \(p.x+1)   Y \(p.y+1)   Z \(p.z+1)").monospacedDigit().foregroundStyle(Color.accent)
        HStack {
          Button(tr("View slices", "단면 보기")) { m.center(p, jump: true) }
          Button(tr("3D surface", "3D 표면")) { m.setLayout(.surface) }
        }
        if let selected = finder.selected {
          Text(selected.shape.label).foregroundStyle(selected.shape.tint)
          Text(
            String(
              format: "%.1f × %.1f × %.1f mm", selected.spans.x, selected.spans.y, selected.spans.z)
          ).monospacedDigit()
          Text(tr("Slices", "단면") + " \(selected.start+1) – \(selected.end+1)")
          if selected.touchesEdge {
            Text(tr("Touches volume edge", "볼륨 경계에 닿음")).foregroundStyle(.orange)
          }
          if selected.path.count > 1 {
            Text(tr("Path through component", "영역 내부 경로")).font(.caption)
            Slider(
              value: Binding(
                get: { Double(finder.pathIndex) },
                set: { v in
                  let i = min(selected.path.count - 1, max(0, Int(v.rounded())))
                  finder.pathIndex = i
                  m.center(selected.path[i], jump: false)
                }), in: 0...Double(selected.path.count - 1))
          }
          Button(tr("Add axial marker", "축상 마커 추가")) {
            m.change {
              try $0.add(
                Annotation(
                  kind: .label, slice: p.z, points: [EditPoint(x: Double(p.x), y: Double(p.y))],
                  label: selected.shape.label))
            }
            m.center(p, jump: true)
          }.disabled(m.store == nil)
        }
      }
      if let report = finder.report {
        Divider()
        Text(tr("Matches", "후보") + "   \(report.items.count)").font(.headline)
        Text("\(fmt(report.lower)) … \(fmt(report.upper))").font(.caption).foregroundStyle(
          .secondary)
        if report.excludedLarge + report.omitted > 0 {
          Text(
            tr("Large or additional regions omitted", "대형 또는 추가 영역 제외")
              + "   \(report.excludedLarge+report.omitted)"
          ).font(.caption).foregroundStyle(.orange)
        }
        if report.items.isEmpty {
          Text(tr("No matching shapes in this range.", "이 범위에 일치하는 형태가 없습니다."))
        }
        ForEach(report.items) { item in
          Button {
            m.inspect(item)
          } label: {
            HStack {
              Circle().fill(item.shape.tint).frame(width: 7, height: 7)
              VStack(alignment: .leading, spacing: 3) {
                Text(item.shape.label).fontWeight(.medium)
                Text(String(format: "#%d  ·  %.1f mm³", item.anchor.z + 1, item.volumeMM3)).font(
                  .caption
                ).foregroundStyle(.secondary)
              }
              Spacer()
              Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }.padding(9).background(
              finder.selected?.id == item.id ? Color.accent.opacity(0.15) : Color.bar,
              in: RoundedRectangle(cornerRadius: 8))
          }.buttonStyle(.plain)
        }
      }
    }
  }
}
