#if os(macOS)
  import SwiftUI
  import ViewerKit

  struct AnalysisPanel: View {
    @Bindable var m: Studio
    let s: Series
    @State private var first = 1
    @State private var last = 1
    @State private var roi: UUID?
    @State private var ellipse = false
    @State private var limit = false
    @State private var masked = false
    @State private var lower = 0.0
    @State private var upper = 1.0
    @State private var summary: IntensityReport?
    @State private var profile: RegionProfile?
    @State private var preview: Frame?
    @State private var previewLabel = ""
    @State private var running = false
    @State private var job: Task<Void, Never>?
    @State private var generation = UUID()
    private var regions: [Annotation] {
      m.marks.filter {
        $0.kind == .box || ($0.kind == .freehand && (3...256).contains($0.points.count))
      }
    }
    private var selection: Annotation? { regions.first { $0.id == roi } }
    private var key: String {
      "\(first) \(last) \(roi?.uuidString ?? "") \(ellipse) \(limit) \(masked) \(m.display.segment) \(lower) \(upper)"
    }
    var body: some View {
      VStack(alignment: .leading, spacing: 12) {
        Label(tr("Axial source values", "축상 원본 값"), systemImage: "chart.bar").font(.headline)
        if s.color || s.video {
          Text(tr("Requires scalar pixels.", "단일 채널 영상에서 사용할 수 있습니다."))
        } else {
          Picker(tr("Region", "영역"), selection: $roi) {
            Text(tr("Full frame", "전체 단면")).tag(UUID?.none)
            ForEach(Array(regions.enumerated()), id: \.element.id) { i, a in
              Text("\(i+1) · #\(a.slice+1) " + a.caption(s)).tag(Optional(a.id))
            }
          }
          if selection?.kind == .box { Toggle(tr("Inscribed ellipse", "내접 타원"), isOn: $ellipse) }
          if roi == nil {
            if m.display.segment {
              Toggle(tr("Painted mask only", "마스크 내부만"), isOn: $masked)
            }
            if !masked { Toggle(tr("Filter by intensity", "강도 범위 적용"), isOn: $limit) }
          } else {
            Text(
              tr(
                "Same ROI across slices. Counts use the range. Means use all ROI pixels.",
                "같은 영역을 각 단면에 적용합니다. 개수는 범위 안의 값, 평균은 영역 전체 기준입니다.")
            ).font(.caption)
          }
          if (limit && !masked) || roi != nil {
            HStack {
              TextField(tr("Lower", "하한"), value: $lower, format: .number)
              Text("–")
              TextField(tr("Upper", "상한"), value: $upper, format: .number)
            }
            Button(tr("Use 3D thresholds", "3D 임계값 가져오기")) {
              lower = m.display.threshold
              upper = m.display.upper
            }
            if lower > upper {
              Text(tr("Lower must not exceed upper.", "하한은 상한 이하여야 합니다.")).foregroundStyle(.orange)
            }
          }
          Stepper(tr("From", "시작") + "  #\(first)", value: $first, in: 1...last)
          Stepper(tr("Through", "끝") + "  #\(last)", value: $last, in: first...s.dims[2])
          HStack {
            Button(tr("Current", "현재")) {
              first = m.xyz[2] + 1
              last = first
            }
            Button(tr("All", "전체")) {
              first = 1
              last = s.dims[2]
            }
            Spacer()
            Button(tr("Analyze", "분석"), action: analyze).buttonStyle(.borderedProminent)
              .disabled(running || lower > upper)
          }
          if running { ProgressView().controlSize(.small) }
          if summary != nil || profile != nil {
            Divider()
            Text(tr("Series", "시리즈") + " \(m.seriesIndex+1) · \(s.modality) · #\(first)–\(last)")
              .font(.headline)
            Text(
              tr("Intensity unit", "강도 단위") + "  "
                + ((s.unit?.isEmpty == false ? s.unit : nil) ?? tr("Unspecified", "미지정"))
            ).font(.caption).foregroundStyle(.secondary)
          }
          if let r = summary {
            LabeledContent(tr("Pixels", "픽셀"), value: r.count.formatted())
            if r.count > 0 {
              LabeledContent("μ ± σ", value: String(format: "%.2f ± %.2f", r.mean, r.sd))
              LabeledContent("Min … Max", value: String(format: "%.2f … %.2f", r.min, r.max))
              if let ml = r.ml { Text(String(format: "%.3f mL", ml)) }
              ForEach(Array(r.bins.enumerated()), id: \.offset) { i, count in
                VStack(alignment: .leading) {
                  HStack {
                    Text(
                      [
                        "< −1000", "[−1000, −500)", "[−500, −100)", "[−100, 100)", "[100, 300)",
                        "[300, 1000)", "≥ 1000",
                      ][i])
                    Spacer()
                    Text(count.formatted())
                  }
                  ProgressView(value: Double(count), total: Double(r.count))
                }.font(.caption)
              }
            }
          }
          if let profile {
            Text(tr("In range", "범위 내") + "  \(profile.selected)")
            if let ml = profile.ml { Text(String(format: "%.3f mL", ml)) }
            if let area = profile.area { Text(String(format: "%.2f mm²", area)) }
            HStack {
              Menu(tr("Preview", "미리보기")) {
                Button(tr("Range", "범위")) { visualize(.band) }
                Button(tr("Deviation", "편차")) { visualize(.deviation) }
                Button(tr("Signal", "신호")) { visualize(.signal) }
                if s.stack && first < last && profile.selected > 0 {
                  Button("3D") { visualize(.volume) }
                  Button("ROI STL…") { visualize(.stl) }
                }
              }.disabled(running)
              Button("CSV…") {
                guard let url = m.destination("csv") else { return }
                do { try Data(profile.csv.utf8).write(to: url, options: .atomic) } catch {
                  m.message = tr("Export failed", "내보내기 실패")
                }
              }
            }
            if let preview {
              Text(previewLabel).font(.caption)
              Image(decorative: preview.image, scale: 1).resizable().aspectRatio(contentMode: .fit)
                .background(.black)
            }
            LazyVStack(alignment: .leading) {
              ForEach(profile.frames, id: \.index) { row in
                if let i = row.index {
                  Button(
                    "#\(i+1)   μ " + String(format: "%.2f", row.mean)
                      + "   \(row.hits ?? 0)/\(row.count)"
                  ) {
                    m.setLayout(.single)
                    m.active = .axial
                    m.goToSlice(i + 1)
                  }
                }
              }
            }
          }
        }
      }.monospacedDigit()
        .onAppear {
          lower = m.display.threshold
          upper = m.display.upper
          first = m.xyz[2] + 1
          last = first
        }
        .onChange(of: roi) { _, _ in
          if let a = selection {
            first = a.slice + 1
            last = first
          }
        }
        .onChange(of: m.display.segment) { _, on in if !on { masked = false } }
        .onChange(of: key) { _, _ in clear() }.onDisappear { clear() }
    }
    private func clear() {
      generation = UUID()
      job?.cancel()
      summary = nil
      profile = nil
      preview = nil
      running = false
    }
    private func visualize(_ mode: Study.RegionMode) {
      guard let study = m.study, let a = selection, first <= last,
        lower <= upper
      else { return }
      let url = mode == .stl ? m.destination("stl") : nil
      if mode == .stl && url == nil { return }
      let token = generation
      let index = m.seriesIndex
      let slices = (first - 1)...(last - 1)
      let range = lower...upper
      let display = m.display
      preview = nil
      running = true
      job = Task {
        defer { if token == generation { running = false } }
        do {
          let data = try await study.regionImage(
            index, annotation: a, slices: slices, range: range, ellipse: ellipse, mode: mode,
            display: display)
          guard generation == token else { return }
          if let url {
            try await Task.detached { try data.write(to: url, options: .atomic) }.value
            return
          }
          previewLabel =
            mode == .volume ? "3D ROI · #\(first)–\(last)" : "\(mode.rawValue) · #\(first)"
          preview = try Frame(
            data, width: mode == .volume ? 256 : s.dims[0],
            height: mode == .volume ? 256 : s.dims[1], index: first - 1)
        } catch {
          if token == generation {
            m.message = tr("Cannot render ROI. Check size and range.", "영역 크기와 범위를 확인하세요.")
          }
        }
      }
    }
    private func analyze() {
      guard let study = m.study, lower <= upper, first <= last else {
        return
      }
      clear()
      let token = generation
      let slices = (first - 1)...(last - 1)
      let range = lower...upper
      let index = m.seriesIndex
      let region = selection
      running = true
      job = Task {
        defer { if token == generation { running = false } }
        do {
          if let region {
            let result = try await study.profile(
              index, annotation: region, slices: slices, range: range, ellipse: ellipse)
            if token == generation { profile = result }
          } else {
            let result = try await study.statistics(
              index, slices: slices, range: limit && !masked ? range : nil, segmented: masked)
            if token == generation { summary = result }
          }
        } catch {
          if token == generation { m.message = tr("Check the region and range.", "영역과 범위를 확인하세요.") }
        }
      }
    }
  }
#endif
