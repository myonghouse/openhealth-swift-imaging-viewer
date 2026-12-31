import SwiftUI
import ViewerKit

struct Inspector: View {
  @Bindable var m: Studio
  let s: Series
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var editing: Annotation?
  @State private var note = ""
  @State private var vertices = [EditPoint]()
  @State private var vertex = 0
  @State private var dx = 0
  @State private var dy = 0
  @State private var filter = ""
  @State private var thisSlice = false
  var body: some View {
    VStack(spacing: 0) {
      #if os(macOS)
        macInspector
      #else
        Picker(
          tr("Inspector", "속성"),
          selection: $m.inspector.animation(reduceMotion ? nil : .easeInOut(duration: 0.18))
        ) {
          Text(tr("Display", "디스플레이")).tag(0)
          Text(tr("Edits", "편집")).tag(1)
          Text(tr("Tags", "태그")).tag(2)
          Text(tr("Find", "탐색")).tag(3)
        }.labelsHidden().pickerStyle(.segmented).padding(12)
        Form {
          if m.inspector == 0 {
            display
          } else if m.inspector == 1 {
            Section { edits }
          } else if m.inspector == 3 {
            Section { FindPanel(m: m, finder: m.finder, s: s) }
          } else {
            Section { tags }
          }
        }.formStyle(.grouped)
      #endif
    }
  }
  #if os(macOS)
    @State private var slabExpanded = false
    @State private var volumeExpanded = false

    private var macInspector: some View {
      let names = [
        tr("Display", "표시"), tr("Edits", "편집"), tr("Tags", "태그"), tr("Find", "탐색"),
        tr("Stats", "분석"),
      ]
      return VStack(spacing: 0) {
        Picker(tr("Inspector", "속성"), selection: $m.inspector) {
          ForEach(names.indices, id: \.self) { index in Text(names[index]).tag(index) }
        }.labelsHidden().pickerStyle(.segmented).padding(14)
        ScrollView {
          VStack(alignment: .leading, spacing: 15) {
            if m.inspector == 0 {
              display
            } else if m.inspector == 1 {
              edits
            } else if m.inspector == 2 {
              tags
            } else if m.inspector == 4 {
              AnalysisPanel(m: m, s: s).id(
                "\(m.study?.id.uuidString ?? "")-\(m.seriesIndex)-\(m.revision)")
            } else {
              FindPanel(m: m, finder: m.finder, s: s)
            }
          }.toggleStyle(.switch).controlSize(.regular)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.vertical, 12)
        }.id(m.inspector)
      }
      .onChange(of: m.display.slab, initial: true) { _, radius in
        if radius > 0 { slabExpanded = true }
      }
      .onChange(of: m.layout, initial: true) { _, value in
        if value == .volume || value == .surface || value == .grid { volumeExpanded = true }
      }
    }
  #endif

  @ViewBuilder private func options<Content: View>(
    _ title: String, icon: String,
    volume: Bool, @ViewBuilder content: @escaping () -> Content
  ) -> some View {
    #if os(macOS)
      Divider()
      DisclosureGroup(isExpanded: volume ? $volumeExpanded : $slabExpanded) {
        VStack(alignment: .leading, spacing: 12) { content() }.padding(.top, 10)
      } label: {
        HStack {
          heading(title, icon)
          Spacer()
          if !volume && m.display.slab > 0 {
            Text("\(m.display.projection.uppercased()) ±\(m.display.slab)").monospacedDigit()
          }
        }
      }
    #else
      Section {
        heading(title, icon)
        content()
      }
    #endif
  }
  private func heading(_ text: String, _ symbol: String) -> some View {
    Label(text, systemImage: symbol).font(.headline).labelStyle(.titleAndIcon).foregroundStyle(
      .primary, .tint)
  }
  private func control(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>)
    -> some View
  {
    VStack(spacing: 3) {
      HStack {
        Text(name)
        Spacer()
        TextField(name, value: value, format: .number.precision(.fractionLength(0...2)))
          .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(
            width: 75
          )
          .monospacedDigit().onSubmit {
            value.wrappedValue = max(range.lowerBound, min(range.upperBound, value.wrappedValue))
          }
      }
      Slider(value: value, in: range).controlSize(.small).accessibilityLabel(name)
    }
  }
  @ViewBuilder private var display: some View {
    ImageNavigation(m: m, s: s)
    if s.color && !s.video && !m.display.segment {
      control(tr("Brightness", "밝기"), $m.display.brightness, -128...128)
      control(tr("Contrast", "대비"), $m.display.contrast, 0...3)
      control(tr("Saturation", "채도"), $m.display.saturation, 0...3)
    }
    if !s.color {
      Section {
        HStack {
          heading(tr("Window / Level", "창 폭 · 중심"), "circle.lefthalf.filled")
          Spacer()
          Button(tr("Auto", "자동")) { m.autoWindow() }.controlSize(.small)
        }
        if !s.windows.isEmpty {
          Menu {
            ForEach(s.windows.indices, id: \.self) { index in
              let pair = s.windows[index]
              if pair.count == 2 {
                Button("W \(fmt(pair[1]))   L \(fmt(pair[0]))") {
                  m.display.applySourceWindow(pair)
                }
              }
            }
          } label: {
            Label(tr("DICOM windows", "DICOM 창 설정"), systemImage: "rectangle.stack")
          }
        }
        if s.modality == "CT" {
          LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
            preset(tr("Lung", "폐"), -500, 1600)
            preset(tr("Bone", "뼈"), 450, 1800)
            preset(tr("Brain", "뇌"), 40, 80)
            preset(tr("Soft tissue", "연조직"), 50, 400)
          }
        }
        Picker("VOI", selection: $m.display.voi) {
          Text(tr("Automatic", "자동")).tag("")
          ForEach(["LINEAR", "LINEAR_EXACT", "SIGMOID"], id: \.self) { Text($0).tag($0) }
          if s.hasLut == true { Text("LUT").tag("TABLE") }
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
        }
      }
      if !m.display.segment && !m.currentPlane.projection && s.stack && m.display.peer == nil {
        options(tr("Slab projection", "슬랩 투영"), icon: "square.3.layers.3d", volume: false) {
          Picker(tr("Slab projection", "슬랩 투영"), selection: $m.display.projection) {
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
      options(tr("3D reconstruction", "3D 재구성"), icon: "cube.transparent", volume: true) {
        if m.hasMask {
          Text(tr("The edited mask defines the surface and projection.", "편집한 마스크로 표면과 투영을 만듭니다."))
            .foregroundStyle(.secondary)
        }
        if !m.display.segment {
          control(tr("Threshold", "임계값"), $m.display.threshold, -1024...max(3071, s.window[1] * 3))
          control(tr("Upper limit", "상한"), $m.display.upper, -1023...max(4095, s.window[1] * 5))
        }
        if m.layout != .surface {
          let last = m.display.lastSlice ?? (s.dims[2] - 1)
          DisclosureGroup(tr("3D slices", "3D 단면") + "  #\(m.display.firstSlice+1)–\(last+1)") {
            Stepper(
              tr("First", "시작") + "  \(m.display.firstSlice+1)", value: $m.display.firstSlice,
              in: 0...max(0, last - 1))
            Stepper(
              tr("Last", "끝") + "  \(last+1)",
              value: Binding(get: { last }, set: { m.display.lastSlice = $0 }),
              in: min(m.display.firstSlice + 1, s.dims[2] - 1)...(s.dims[2] - 1))
            Button(tr("All slices", "모든 단면")) {
              m.display.firstSlice = 0
              m.display.lastSlice = nil
            }
          }
          Toggle(tr("Patient orientation", "환자 방향 기준"), isOn: $m.display.patientOrientation)
          Toggle(tr("Limit MIP to range", "MIP 범위 제한"), isOn: $m.display.rangeMIP).disabled(
            m.display.segment)
          Picker(tr("Volume", "볼륨"), selection: $m.display.mesh) {
            Text(tr("Ray casting", "광선 투사")).tag(false)
            Text(tr("Mesh", "메시")).tag(true)
          }.pickerStyle(.segmented)
          if m.display.mesh {
            Picker(tr("Cut plane", "절단면"), selection: $m.display.clipAxis) {
              Text(tr("Off", "끔")).tag(-1)
              Text("X").tag(0)
              Text("Y").tag(1)
              Text("Z").tag(2)
            }.pickerStyle(.segmented)
            if m.display.clipAxis >= 0 {
              Stepper(
                tr("Cut", "절단") + "  \(m.display.clipPercent)%", value: $m.display.clipPercent,
                in: 0...100)
            }
            Toggle(tr("Wireframe", "와이어프레임"), isOn: $m.display.wire)
            Stepper(
              tr("Smoothing", "표면 평활화") + "  \(m.display.smooth)", value: $m.display.smooth,
              in: 0...5)
            control(tr("Light", "조명"), $m.display.light, 0.1...2)
          } else {
            control(tr("Opacity", "불투명도"), $m.display.opacity, 0.05...1)
          }
          Picker(tr("Resolution", "해상도"), selection: $m.display.size) {
            ForEach([256, 420, 640, 896], id: \.self) { Text("\($0) px").tag($0) }
          }
        }
      }
    }
    Section {
      Button {
        m.reset()
      } label: {
        Label(tr("Reset view", "보기 초기화"), systemImage: "arrow.counterclockwise")
          .frame(maxWidth: .infinity)
      }
    }
  }
  private func preset(_ title: String, _ c: Double, _ w: Double) -> some View {
    let selected = m.display.center == c && m.display.width == w
    return Button {
      m.display.center = c
      m.display.width = w
    } label: {
      HStack(spacing: 4) {
        if selected { Image(systemName: "checkmark").imageScale(.small) }
        Text(title)
      }.frame(maxWidth: .infinity, minHeight: 24)
    }
    #if os(macOS)
      .buttonStyle(.plain)
      .padding(.vertical, 4)
      .background(
        selected ? Color.primary.opacity(0.12) : Color.secondary.opacity(0.06), in: Capsule())
    #else
      .buttonStyle(.bordered).buttonBorderShape(.capsule)
    #endif

    .accessibilityAddTraits(selected ? .isSelected : [])
  }
  @ViewBuilder private var edits: some View {
    heading(tr("Axial editor", "축상 편집"), "pencil.and.outline")
    if m.tool == .angle { Text(m.tool.title + "  \(m.angles.count)/3").foregroundStyle(.secondary) }
    if m.tool == .label { TextField(tr("Marker text", "메모 내용"), text: $m.label) }
    if m.tool == .brush || m.tool == .erase {
      if s.stack {
        Picker(tr("Brush shape", "브러시 형태"), selection: $m.spherical) {
          Text(tr("2D stroke", "2D 획")).tag(false)
          Text(tr("3D sphere", "3D 구")).tag(true)
        }.pickerStyle(.segmented)
      }
      if s.stack && m.spherical {
        control(tr("Radius · mm", "반경 · mm"), $m.sphereRadius, 0.5...50)
        Text(
          tr(
            "Release on the axial image to stamp one sphere across slices.",
            "축상 영상에서 놓은 지점을 중심으로 여러 단면에 구를 적용합니다.")
        ).font(.caption)
        Button(
          m.tool == .erase
            ? tr("Erase at crosshair", "십자선에서 지우기") : tr("Paint at crosshair", "십자선에서 칠하기")
        ) {
          m.stamp(GridPoint(m.xyz[0], m.xyz[1], m.xyz[2]))
        }.disabled(m.maskPending || m.stamping || m.maskUnavailable)
        if m.maskPending || m.stamping { ProgressView().controlSize(.small) }
      } else {
        control(tr("Radius · px", "반경 · px"), $m.radius, 1...40)
      }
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
          }.lineLimit(1)
          Spacer()
          Button {
            vertices = a.points
            vertex = 0
            note = a.label
            dx = 0
            dy = 0
            editing = a
          } label: {
            Image(systemName: "pencil")
          }.accessibilityLabel(tr("Edit annotation", "주석 수정"))
          Button {
            m.change { $0.remove(a.id) }
          } label: {
            Image(systemName: "trash")
          }.accessibilityLabel(tr("Delete annotation", "주석 삭제"))
        }
      }
    }.sheet(item: $editing) { a in
      VStack(alignment: .leading, spacing: 14) {
        Text(tr("Edit annotation", "주석 수정") + " · #\(a.slice+1)").font(.headline)
        TextField(tr("Note", "메모"), text: $note)
        if vertices.indices.contains(vertex) {
          Stepper(
            tr("Point", "점") + "  \(vertex+1) / \(vertices.count)", value: $vertex,
            in: 0...(vertices.count - 1))
          HStack {
            Text("X")
            TextField("X", value: $vertices[vertex].x, format: .number)
            Text("Y")
            TextField("Y", value: $vertices[vertex].y, format: .number)
          }.monospacedDigit()
          Divider()
        }
        Stepper(tr("Horizontal", "가로") + "   \(dx) px", value: $dx, in: (-s.dims[0])...s.dims[0])
        Stepper(tr("Vertical", "세로") + "   \(dy) px", value: $dy, in: (-s.dims[1])...s.dims[1])
        HStack {
          Button(tr("Cancel", "취소")) { editing = nil }.keyboardShortcut(.cancelAction)
          Spacer()
          Button(tr("Apply", "적용")) {
            m.change {
              try $0.update(
                a, label: note, points: vertices, offset: EditPoint(x: Double(dx), y: Double(dy)))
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
      && vertices.allSatisfy {
        (0..<Double(s.dims[0])).contains($0.x + Double(dx))
          && (0..<Double(s.dims[1])).contains($0.y + Double(dy))
      }
  }
  @ViewBuilder private var tags: some View {
    heading(tr("Series information", "시리즈 정보"), "info.circle")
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
