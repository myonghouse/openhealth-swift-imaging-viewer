import SwiftUI
import ViewerKit

struct Inspector: View {
  @Bindable var m: Studio
  let s: Series
  @State private var editing: Annotation?
  @State private var note = ""
  @State private var dx = 0
  @State private var dy = 0
  @State private var filter = ""
  @State private var thisSlice = false
  var body: some View {
    VStack(spacing: 0) {
      Picker("", selection: $m.inspector) {
        Text(tr("Display", "디스플레이")).tag(0)
        Text(tr("Edits", "편집")).tag(1)
        Text(tr("Tags", "태그")).tag(2)
        Text(tr("Find", "탐색")).tag(3)
      }.labelsHidden().pickerStyle(.segmented).padding(12)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          if m.inspector == 0 {
            display
          } else if m.inspector == 1 {
            edits
          } else if m.inspector == 3 {
            FindPanel(m: m, finder: m.finder, s: s)
          } else {
            tags
          }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
      }
    }.background(Color.panel)
      #if os(iOS)
        .font(.subheadline)
      #else
        .font(.system(size: 12))
      #endif
  }
  private func heading(_ text: String) -> some View {
    Text(text.uppercased()).font(.system(size: 10, weight: .bold)).tracking(1).foregroundStyle(
      .secondary)
  }
  private func control(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>)
    -> some View
  {
    VStack(spacing: 3) {
      HStack {
        Text(name)
        Spacer()
        TextField("", value: value, format: .number.precision(.fractionLength(0...2)))
          .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 75)
          .monospacedDigit().onSubmit {
            value.wrappedValue = max(range.lowerBound, min(range.upperBound, value.wrappedValue))
          }
      }
      Slider(value: value, in: range).controlSize(.small).accessibilityLabel(name)
    }
  }
  @ViewBuilder private var display: some View {
    if !s.color {
      HStack {
        heading(tr("Window / Level", "창 폭 · 중심"))
        Spacer()
        Button(tr("Auto", "자동")) { m.autoWindow() }.controlSize(.small)
      }
      if s.modality == "CT" {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
          preset(tr("Lung", "폐"), -500, 1600)
          preset(tr("Bone", "뼈"), 450, 1800)
          preset(tr("Brain", "뇌"), 40, 80)
          preset(tr("Soft tissue", "연조직"), 50, 400)
        }
      }
      let span = max(s.modality == "CT" ? 2048 : 1, s.window[1])
      control(tr("Width", "창 폭"), $m.display.width, 0.01...max(3, span * 4))
      control(
        tr("Level", "중심"), $m.display.center, (s.window[0] - 2 * span)...(s.window[0] + 2 * span))
      Toggle(tr("Invert grayscale", "흑백 반전"), isOn: $m.display.invert)
      if !m.display.segment && !m.currentPlane.projection {
        Toggle(tr("Heatmap", "열지도"), isOn: $m.display.hot)
        if ["CR", "DX", "MG", "RF"].contains(s.modality) {
          control(tr("Sharpen", "선명도"), $m.display.sharpen, 0...2)
        }
        if !s.peers.isEmpty, let study = m.study {
          Picker(tr("Fusion", "융합"), selection: $m.display.peer) {
            Text(tr("Off", "끄기")).tag(Int?.none)
            ForEach(s.peers.filter { $0 != m.seriesIndex }, id: \.self) { n in
              Text("\(n+1)  \(study.catalog.series[n].modality)").tag(Optional(n))
            }
          }.onChange(of: m.display.peer) { _, _ in m.display.slab = 0 }
          if m.display.peer != nil {
            control(tr("Blend", "혼합"), $m.display.blend, 0...1)
            control(tr("Upper limit", "상한"), $m.display.ceiling, 0.01...4000)
          }
        }
        if s.stack && m.display.peer == nil {
          Divider()
          heading(tr("Slab projection", "슬랩 투영"))
          Picker("", selection: $m.display.projection) {
            Text("MIP").tag("max")
            Text("MinIP").tag("min")
            Text(tr("Mean", "평균")).tag("mean")
          }.pickerStyle(.segmented).labelsHidden()
          Stepper(tr("Radius", "반경") + "   ±\(m.display.slab)", value: $m.display.slab, in: 0...32)
            .disabled(m.tool == .probe || m.tool.editing)
        }
      }
    }
    if s.stack {
      Divider()
      heading(tr("3D reconstruction", "3D 재구성"))
      if m.hasMask {
        Text(tr("The edited mask defines the surface and projection.", "편집한 마스크로 표면과 투영을 만듭니다."))
          .foregroundStyle(.secondary)
      }
      if !m.display.segment {
        control(tr("Threshold", "임계값"), $m.display.threshold, -1024...max(3071, s.window[1] * 3))
        control(tr("Upper limit", "상한"), $m.display.upper, -1023...max(4095, s.window[1] * 5))
      }
      if m.layout != .surface {
        control(tr("Opacity", "불투명도"), $m.display.opacity, 0.05...1)
        Picker(tr("Resolution", "해상도"), selection: $m.display.size) {
          ForEach([256, 420, 640, 896], id: \.self) { Text("\($0) px").tag($0) }
        }
      }
    }
    Divider()
    Button(tr("Reset view", "보기 초기화")) { m.reset() }.frame(maxWidth: .infinity)
  }
  private func preset(_ title: String, _ c: Double, _ w: Double) -> some View {
    Button {
      m.display.center = c
      m.display.width = w
    } label: {
      Text(title).frame(maxWidth: .infinity)
    }.controlSize(.regular)
  }
  @ViewBuilder private var edits: some View {
    heading(tr("Axial editor", "축상 편집"))
    if m.tool == .angle { Text(m.tool.title + "  \(m.angles.count)/3").foregroundStyle(.mint) }
    if m.tool == .label { TextField(tr("Marker text", "메모 내용"), text: $m.label) }
    if m.tool == .brush || m.tool == .erase {
      control(tr("Radius · px", "반경 · px"), $m.radius, 1...40)
    }
    HStack {
      Button(tr("Undo", "실행 취소")) { m.change { $0.undo() } }.disabled(
        !m.canUndo)
      Button(tr("Redo", "다시 실행")) { m.change { $0.redo() } }.disabled(
        !m.canRedo)
    }
    Text(
      tr("Annotations", "주석") + "   \(m.marks.count)   ·   " + tr("Strokes", "획")
        + "   \(m.store?.document.strokes.count ?? 0)"
    ).foregroundStyle(.secondary)
    Button {
      m.playing = false
      let point = EditPoint(x: Double(m.xyz[0]), y: Double(m.xyz[1]))
      let key = Annotation(
        kind: .label, slice: m.xyz[2], points: [point],
        label: tr("Key image", "주요 영상") + " #\(m.xyz[2]+1)")
      m.change { try $0.add(key) }
    } label: {
      Label(tr("Mark key image", "주요 영상 표시"), systemImage: "bookmark")
    }.disabled(m.store == nil)
    if !m.marks.isEmpty {
      TextField(tr("Filter notes or slice", "주석·단면 번호 검색"), text: $filter)
      Toggle(tr("Current axial slice", "현재 축상 단면만"), isOn: $thisSlice)
    }
    LazyVStack(spacing: 10) {
      ForEach(
        m.marks.filter { mark in
          (!thisSlice || mark.slice == m.xyz[2])
            && (filter.isEmpty || mark.label.localizedCaseInsensitiveContains(filter)
              || String(mark.slice + 1) == filter)
        }
      ) { a in
        HStack {
          Button("#\(a.slice+1)   " + a.caption(s)) {
            m.setLayout(.single)
            m.active = .axial
            if let p = a.points.first { m.xyz = [Int(p.x), Int(p.y), a.slice] }
          }.lineLimit(1).buttonStyle(.plain)
          Spacer()
          Button {
            note = a.label
            dx = 0
            dy = 0
            editing = a
          } label: {
            Image(systemName: "pencil")
          }.buttonStyle(.plain).accessibilityLabel(tr("Edit annotation", "주석 수정"))
          Button {
            m.change { $0.remove(a.id) }
          } label: {
            Image(systemName: "trash")
          }.buttonStyle(.plain)
        }
      }
    }.sheet(item: $editing) { a in
      VStack(alignment: .leading, spacing: 14) {
        Text(tr("Edit annotation", "주석 수정") + " · #\(a.slice+1)").font(.headline)
        TextField(tr("Note", "메모"), text: $note)
        Stepper(tr("Horizontal", "가로") + "   \(dx) px", value: $dx, in: (-s.dims[0])...s.dims[0])
        Stepper(tr("Vertical", "세로") + "   \(dy) px", value: $dy, in: (-s.dims[1])...s.dims[1])
        HStack {
          Button(tr("Cancel", "취소")) { editing = nil }.keyboardShortcut(.cancelAction)
          Spacer()
          Button(tr("Apply", "적용")) {
            m.change {
              try $0.update(a, label: note, offset: EditPoint(x: Double(dx), y: Double(dy)))
            }
            editing = nil
          }.keyboardShortcut(.defaultAction).disabled(!valid(a))
        }
      }.padding(20).frame(minWidth: 280)
    }
    Divider()
    HStack {
      Button(tr("Load edits", "편집 열기")) { m.importNotes() }
      Button(tr("Save edits", "편집 저장")) { m.saveNotes() }.buttonStyle(.borderedProminent)
    }.disabled(!s.portable)
    Text(
      s.portable
        ? tr(
          "Edits are saved in a separate .ohmarks file for this series.",
          "이 시리즈의 편집 내용을 별도 .ohmarks 파일에 저장합니다.")
        : tr(
          "No stable instance identifiers. Edits are session-only.",
          "고정 인스턴스 ID가 없어 편집은 이 세션에서만 유지됩니다.")
    ).font(.caption).foregroundStyle(.secondary)
  }
  private func valid(_ a: Annotation) -> Bool {
    note.utf8.count <= 2048
      && (a.kind != .label || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      && a.points.allSatisfy {
        (0..<Double(s.dims[0])).contains($0.x + Double(dx))
          && (0..<Double(s.dims[1])).contains($0.y + Double(dy))
      }
  }
  @ViewBuilder private var tags: some View {
    heading(tr("Series information", "시리즈 정보"))
    tag("Modality", s.modality)
    tag("Dimensions", s.dims.map(String.init).joined(separator: " × "))
    if s.calibrated {
      tag("Spacing", s.spacing.map { String(format: "%.3f", $0) }.joined(separator: " × ") + " mm")
    }
    if let date = s.date, !date.isEmpty { tag("Date", date) }
    ForEach(s.tags.keys.sorted(), id: \.self) { k in tag(k, s.tags[k] ?? "") }
  }
  private func tag(_ k: String, _ v: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(k).foregroundStyle(.secondary)
      Text(v).textSelection(.enabled)
    }
  }
}
