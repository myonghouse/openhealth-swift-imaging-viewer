import SwiftUI
import ViewerKit

extension Color {
  #if os(macOS)
    static let panel = Color(nsColor: .windowBackgroundColor)
  #else
    static let panel = Color(uiColor: .systemBackground)
  #endif
  static let accent = Color.accentColor
}
// Inset the image before drawing the rounded frame. The scan and its gestures
// keep the same rectangular coordinate system, including all four corners.
private struct ImageTile: ViewModifier {
  @Environment(\.displayScale) private var scale
  @Environment(\.colorSchemeContrast) private var contrast
  let radius: CGFloat

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    content
      .padding(ceil(radius * 0.32) + 1)
      .background(.black, in: shape)
      .overlay {
        shape.strokeBorder(
          .white.opacity(contrast == .increased ? 0.55 : 0.24),
          lineWidth: max(0.5, 1 / scale)
        )
        .allowsHitTesting(false)
      }
  }
}

extension View {
  func imageTile(radius: CGFloat = 18) -> some View {
    modifier(ImageTile(radius: radius))
  }
}

struct StudyCanvas: View {
  @Bindable var m: Studio
  let study: Study
  let s: Series
  #if os(macOS)
    private let gap: CGFloat = 10
    private let radius: CGFloat = 18
  #else
    @Environment(\.horizontalSizeClass) private var horizontalSize
    private var gap: CGFloat { horizontalSize == .compact ? 5 : 10 }
    private var radius: CGFloat { horizontalSize == .compact ? 12 : 18 }

  #endif
  private func tile(_ plane: Plane) -> some View {
    Viewport(m: m, study: study, s: s, p: plane).imageTile(radius: radius)
  }

  var body: some View {
    Group {
      switch m.layout {
      case .compare:
        GeometryReader { proxy in
          let stacked = proxy.size.width < 720 && proxy.size.height > proxy.size.width
          let panes =
            stacked ? AnyLayout(VStackLayout(spacing: gap)) : AnyLayout(HStackLayout(spacing: gap))
          panes {
            VStack(spacing: 0) {
              Text("#\(m.seriesIndex+1)   \(s.date ?? "")   \(m.seriesTitle(m.seriesIndex))").font(
                .headline
              ).lineLimit(
                1
              ).padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 38).viewerChrome()
                .padding(.vertical, 2)
              Viewport(m: m, study: study, s: s, p: .axial)
              HStack {
                Button {
                  m.step(-1, plane: .axial)
                } label: {
                  Image(systemName: "chevron.left").comparisonTarget()
                }.disabled(m.xyz[2] == 0).accessibilityLabel(tr("Previous slice", "이전 단면"))
                Text(tr("Current series", "기준 시리즈")).font(.callout)
                Button {
                  m.step(1, plane: .axial)
                } label: {
                  Image(systemName: "chevron.right").comparisonTarget()
                }.disabled(m.xyz[2] >= s.dims[2] - 1).accessibilityLabel(tr("Next slice", "다음 단면"))
              }.comparisonRow()
              Text(tr("No spatial registration", "공간 정합 없음")).font(.caption).foregroundStyle(
                .secondary
              )
              .frame(height: 34)
            }.imageTile(radius: radius)
            Compare(m: m, study: study).imageTile(radius: radius)
          }
        }.padding(gap)
      case .grid:
        VStack(spacing: gap) {
          HStack(spacing: gap) {
            tile(.axial)
            tile(.coronal)
          }
          HStack(spacing: gap) {
            tile(.sagittal)
            tile(.volume)
          }
        }.padding(gap)
      case .surface: SurfacePanel(m: m, study: study)
      default: Viewport(m: m, study: study, s: s, p: m.currentPlane).id(m.currentPlane)
      }
    }.background(Color(white: 0.055)).environment(\.colorScheme, .dark)
  }
}

extension Studio {
  func autoWindow() {
    guard let study else { return }
    let n = seriesIndex
    let i = xyz[2]
    let before = display
    Task {
      do {
        let w = try await study.autoWindow(n, index: i)
        guard self.study?.id == study.id, n == seriesIndex, xyz[2] == i, display == before else {
          return
        }
        display.center = w.center
        display.width = w.width
      } catch {
        guard self.study?.id == study.id, n == seriesIndex, xyz[2] == i, display == before else {
          return
        }
        message = tr("No automatic window is available.", "자동 창 조절을 사용할 수 없습니다.")
      }
    }
  }
}

struct SliceControls: View {
  @Bindable var m: Studio
  let s: Series
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontal
    @Environment(\.verticalSizeClass) private var vertical
  #endif
  @State private var showingJump = false
  @State private var input = ""

  private var plane: Plane { m.currentPlane }
  private var axis: Int { plane.axes[2] }
  private var count: Int { s.dims[axis] }
  private var number: Int { m.xyz[axis] + 1 }
  private var target: Int? {
    guard let value = Int(input), value > 0, value <= count else { return nil }
    return value
  }

  var body: some View {
    HStack(spacing: 8) {
      #if os(macOS)
        HStack(spacing: 5) {
          stepButton(-1)
          play.padding(5).background(.white.opacity(0.14), in: Circle())
          stepButton(1)
        }.buttonStyle(.plain).font(.body).padding(.horizontal, 4)
        ViewThatFits(in: .horizontal) {
          HStack {
            speed
            Text(plane.title).foregroundStyle(.secondary).fixedSize()
          }.fixedSize()
          speed
          Menu {
            speedOptions.pickerStyle(.inline)
          } label: {
            Label(tr("Playback speed", "재생 속도"), systemImage: "speedometer")
          }.menuIndicator(.hidden).fixedSize().disabled(count < 2)
        }
      #else
        if let probe = m.probe {
          ProbeDetails(m: m, probe: probe, unit: s.unit ?? "")
        } else if horizontal == .regular && vertical == .regular {
          stepButton(-1)
          play
          stepButton(1)
        } else {
          play
        }
      #endif
      Slider(
        value: Binding(
          get: { Double(number) },
          set: { m.goToSlice(Int($0.rounded())) }),
        in: 1...Double(max(2, count))
      )
      #if os(macOS)
        .frame(minWidth: 120)
      #else
        .frame(minWidth: 44)
      #endif
      .accessibilityLabel(plane.title + " " + tr("slice", "단면"))
      .accessibilityValue("\(number) / \(count)")
      .accessibilityAdjustableAction { direction in
        switch direction {
        case .increment: m.goToSlice(number + 1)
        case .decrement: m.goToSlice(number - 1)
        @unknown default: break
        }
      }.disabled(count < 2)
      Button {
        m.playing = false
        input = String(number)
        showingJump = true
      } label: {
        HStack(spacing: 4) {
          Text("\(number) / \(count)").monospacedDigit()
          Image(systemName: "chevron.up.chevron.down").imageScale(.small)
        }.font(.caption).fixedSize()
          #if os(iOS)
            .frame(minWidth: 44, minHeight: 44)
          #endif
      }.help(tr("Go to slice", "단면으로 이동"))
        .accessibilityLabel(tr("Go to slice", "단면으로 이동"))
        .accessibilityValue("\(number) / \(count)")
        .popover(isPresented: $showingJump) { jump }
    }
  }

  private var play: some View {
    Button {
      m.playing.toggle()
    } label: {
      Label(
        m.playing ? tr("Pause", "일시 정지") : tr("Play", "재생"),
        systemImage: m.playing ? "pause.fill" : "play.fill"
      ).labelStyle(.iconOnly)
        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: m.playing)
        #if os(iOS)
          .frame(width: 44, height: 44)
        #else
          .frame(width: 24, height: 22).contentShape(Rectangle())
        #endif
    }.help(m.playing ? tr("Pause", "일시 정지") : tr("Play", "재생"))
      .disabled(count < 2 || m.tool.editing || m.tool == .probe)
  }

  private func stepButton(_ delta: Int) -> some View {
    let title = delta < 0 ? tr("Previous slice", "이전 단면") : tr("Next slice", "다음 단면")
    return Button {
      m.goToSlice(number + delta)
      input = String(number)
    } label: {
      Label(title, systemImage: delta < 0 ? "backward.end.fill" : "forward.end.fill")
        .labelStyle(.iconOnly)
        #if os(iOS)
          .frame(width: 44, height: 44)
        #else
          .frame(width: 24, height: 22).contentShape(Rectangle())
        #endif
    }.disabled(delta < 0 ? number == 1 : number == count).help(title)
  }

  private var speedOptions: some View {
    Picker(tr("Playback speed", "재생 속도"), selection: $m.fps) {
      ForEach(Array(Set([5.0, 12, 24, 30, m.fps])).sorted(), id: \.self) { v in
        Text("\(fmt(v)) fps").tag(v)
      }
    }
  }

  private var speed: some View {
    speedOptions.pickerStyle(.menu).disabled(count < 2)
      #if os(macOS)
        .labelsHidden().menuStyle(.borderlessButton).frame(width: 76)
      #endif
  }

  private var jump: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(plane.title + " · 1–\(count)").font(.headline)
      HStack {
        TextField(tr("Slice", "단면"), text: $input)
          .textFieldStyle(.roundedBorder).onSubmit(submit)
          #if os(iOS)
            .keyboardType(.numberPad)
          #endif
        Button(tr("Go", "이동"), action: submit).buttonStyle(.borderedProminent)
          .disabled(target == nil)
      }
      #if os(iOS)
        HStack {
          stepButton(-1)
          stepButton(1)
          Spacer()
          speed
        }
      #endif
    }.padding().frame(minWidth: 240, idealWidth: 280)
      #if os(iOS)
        .presentationDetents([.medium])
      #endif
  }
  private func submit() {
    guard let target else { return }
    m.goToSlice(target)
    showingJump = false
  }
}

struct ProbeDetails: View {
  let m: Studio
  @Environment(\.dynamicTypeSize) private var typeSize
  let probe: Probe
  let unit: String
  @State private var expanded = false

  var body: some View {
    HStack(spacing: 8) {
      Button {
        expanded = true
      } label: {
        Label("\(fmt(probe.value)) \(unit)", systemImage: "scope")
          #if os(iOS)
            .frame(minWidth: 44, minHeight: 44)
          #endif
      }.labelStyle(.titleAndIcon).lineLimit(1)
        .help(tr("Show measurement details", "측정 상세 보기"))
        .accessibilityHint(tr("Show measurement details", "측정 상세 보기"))
        .popover(isPresented: $expanded) {
          VStack(alignment: .leading, spacing: 12) {
            Text(tr("Measurement", "측정 결과")).font(.headline)
            LabeledContent(tr("Pixel value", "픽셀 값"), value: "\(fmt(probe.value)) \(unit)")
            if let roi = probe.roi {
              Divider()
              LabeledContent(tr("Mean", "평균"), value: fmt(roi.mean))
              LabeledContent(tr("Standard deviation", "표준편차"), value: fmt(roi.sd))
              LabeledContent(tr("Minimum", "최솟값"), value: fmt(roi.min))
              LabeledContent(tr("Maximum", "최댓값"), value: fmt(roi.max))
              LabeledContent(tr("Pixels", "픽셀 수"), value: roi.count.formatted())
            }
            Button(tr("Clear measurement", "측정 지우기")) { m.invalidateProbe() }
          }.monospacedDigit().padding().frame(idealWidth: 300)
            #if os(iOS)
              .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
            #endif
        }
      #if os(macOS)
        if let roi = probe.roi {
          ViewThatFits {
            Text("ROI   μ \(fmt(roi.mean))   σ \(fmt(roi.sd))   n \(roi.count)").fixedSize()
            Text("ROI")
          }
        }
        Button {
          m.invalidateProbe()
        } label: {
          Label(tr("Clear measurement", "측정 지우기"), systemImage: "xmark.circle")
        }.labelStyle(.iconOnly)
      #endif
    }.monospacedDigit()
  }
}

// Keep optical effects on controls, outside the image rendering path.
private struct ViewerChrome: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) private var opaque
  let radius: CGFloat
  @ViewBuilder func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    if opaque {
      content.background(Color.panel, in: shape)
    } else if #available(macOS 26, iOS 26, *) {
      content.background {
        shape.fill(.clear).glassEffect(.regular, in: shape)
      }
    } else {
      content.background(.regularMaterial, in: shape)
    }
  }
}

extension View {
  func viewerChrome(_ radius: CGFloat = 18) -> some View {
    modifier(ViewerChrome(radius: radius))
  }

  func imageReadout() -> some View {
    padding(.horizontal, 8).padding(.vertical, 4)
      .background(.black.opacity(0.84), in: Capsule())

  }
}

struct StudyProgress: View {
  let status: String
  let cancel: () -> Void
  var body: some View {
    ZStack {
      Color.black.opacity(0.55).ignoresSafeArea()
      VStack(spacing: 16) {
        ProgressView().controlSize(.large)
        Text(status).font(.headline).multilineTextAlignment(.center)
        Button(tr("Cancel", "취소"), action: cancel).buttonStyle(.bordered)
      }.padding(24).frame(maxWidth: 320).viewerChrome(26).padding()
    }.accessibilityElement(children: .contain)
  }
}

struct StudyWelcome<Actions: View>: View {
  @ViewBuilder let actions: () -> Actions
  var body: some View {
    ContentUnavailableView {
      Label(tr("Open a DICOM study", "DICOM 검사 열기"), systemImage: "square.stack.3d.up")
    } description: {
      Text(tr("Choose files or a study folder.", "파일 또는 검사 폴더를 선택하세요."))
    } actions: {
      actions().buttonStyle(.borderedProminent).controlSize(.large)
      Button(tr("Explore a sample", "샘플 둘러보기"), action: sample)
    }
  }
  let sample: () -> Void
}

extension Studio {
  func toolUnavailable(_ tool: Tool) -> Bool {
    layout == .surface || (tool.editing && (store == nil || layout == .compare))
      || (tool == .probe && currentPlane.projection)
  }
}

struct ToolStrip: View {
  @Bindable var m: Studio
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var selection
  #if os(macOS)
    private let side: CGFloat = 32
  #else
    private let side: CGFloat = 44
  #endif

  var body: some View {
    HStack(spacing: 2) {
      ForEach(Tool.allCases, id: \.self) { tool in
        if tool == .probe || tool == .label {
          Divider().frame(height: 20).padding(.horizontal, 3)
        }
        Button {
          if m.tool != tool { m.choose(tool) }
        } label: {
          Image(systemName: tool == .label ? "textformat" : tool.icon)
            .font(.system(size: side * 0.43, weight: .medium))
            .foregroundStyle(m.tool == tool ? Color.black : Color.white)
            .frame(width: side, height: side)
            .background {
              if m.tool == tool {
                Circle().fill(Color.white)
                  .matchedGeometryEffect(id: "activeTool", in: selection)
              }
            }
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help(tool.title).accessibilityLabel(tool.title)
          .accessibilityAddTraits(m.tool == tool ? .isSelected : [])
          .disabled(m.toolUnavailable(tool))
      }
    }
    .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: m.tool)
    .padding(4).background(.black.opacity(0.45), in: Capsule()).viewerChrome(side)

  }
}

extension View {
  @ViewBuilder func comparisonTarget() -> some View {
    #if os(iOS)
      frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
    #else
      self
    #endif
  }
  @ViewBuilder func comparisonRow() -> some View {
    #if os(iOS)
      frame(minHeight: 44)
    #else
      controlSize(.small).frame(height: 32)
    #endif
  }
}

extension ToolbarContent {
  // Keep the canvas controls reachable before secondary file actions overflow.
  @ToolbarContentBuilder func viewerPriority(_ essential: Bool) -> some ToolbarContent {
    #if compiler(>=6.4)
      if #available(iOS 27, macOS 26.1, *) {
        self.visibilityPriority(essential ? .high : .low)
      } else {
        self
      }
    #else
      self
    #endif
  }
}

// The DICOM engine returns each VOI preset as [WindowCenter, WindowWidth].
extension Display {
  mutating func applySourceWindow(_ pair: [Double]) {
    guard pair.count == 2, pair[0].isFinite, pair[1].isFinite, pair[1] > 0 else { return }
    center = pair[0]
    width = pair[1]
  }

  func interactiveProjection(_ dragging: Bool) -> Display {
    var result = self
    if dragging { result.size = min(size, 192) }
    return result
  }
}

extension Studio {
  func showSlicePlane(_ plane: Plane) {
    guard let series, !plane.projection, series.stack || plane == .axial else { return }
    if layout == .single && currentPlane == plane { return }
    setLayout(.single)
    active = plane
  }
}

struct ImageNavigation: View {
  @Bindable var m: Studio
  let s: Series

  var body: some View {
    if s.stack && m.layout != .surface && m.layout != .compare {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Label(tr("Slices", "단면"), systemImage: "square.stack.3d.up")
            .font(.headline)
          Spacer()
          Button("MPR") { m.setLayout(.grid) }.disabled(m.layout == .grid)
        }
        HStack(spacing: 5) {
          ForEach([Plane.axial, .coronal, .sagittal], id: \.self) { plane in
            let axis = plane.axes[2]
            let selected = m.currentPlane == plane
            Button {
              m.showSlicePlane(plane)
            } label: {
              VStack(spacing: 5) {
                Text(plane.title).font(.caption.weight(selected ? .bold : .regular))
                Text("\(m.xyz[axis]+1) / \(s.dims[axis])")
                  .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
              }
              .frame(maxWidth: .infinity, minHeight: 46)
              .background(
                selected ? Color.primary.opacity(0.12) : Color.clear,
                in: RoundedRectangle(cornerRadius: 11)
              )
              .contentShape(Rectangle())
            }.buttonStyle(.plain)
              .accessibilityAddTraits(selected ? .isSelected : [])
              .help(tr("Open slice at crosshair", "십자선 위치에서 단면 열기"))
          }
        }
        if m.layout == .grid || m.currentPlane.projection {
          HStack {
            Label(tr("3D camera", "3D 카메라"), systemImage: "cube")
              .font(.headline)
            Spacer()
            Button {
              m.display.yaw = Display().yaw
              m.display.pitch = Display().pitch
            } label: {
              Label(tr("Reset camera", "카메라 초기화"), systemImage: "arrow.counterclockwise")
                .labelStyle(.iconOnly)
            }.help(tr("Reset camera", "카메라 초기화"))
          }
          HStack {
            orbitButton("arrow.left", -15, 0, tr("Orbit left", "왼쪽 회전"))
            orbitButton("arrow.up", 0, 15, tr("Tilt up", "위로 회전"))
            orbitButton("arrow.down", 0, -15, tr("Tilt down", "아래로 회전"))
            orbitButton("arrow.right", 15, 0, tr("Orbit right", "오른쪽 회전"))
          }.buttonStyle(.bordered)
          Text(
            tr("Yaw", "수평") + " \(Int(m.display.yaw))°    " + tr("Pitch", "수직")
              + " \(Int(m.display.pitch))°"
          )
          .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
      }
    }
  }

  private func orbitButton(_ icon: String, _ yaw: Double, _ pitch: Double, _ title: String)
    -> some View
  {
    Button {
      m.display.yaw = (m.display.yaw + yaw).truncatingRemainder(dividingBy: 360)
      m.display.pitch = max(-89, min(89, m.display.pitch + pitch))
    } label: {
      Image(systemName: icon).frame(maxWidth: .infinity, minHeight: 24)
    }.accessibilityLabel(title).help(title)
  }
}
