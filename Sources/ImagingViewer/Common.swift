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
struct StudyCanvas: View {
  @Bindable var m: Studio
  let study: Study
  let s: Series
  var body: some View {
    Group {
      switch m.layout {
    case .compare:
      HStack(spacing: 2) {
        VStack(spacing: 0) {
          Text("#\(m.seriesIndex+1)   \(s.date ?? "")   \(s.label)").lineLimit(1).frame(height: 42)
          Viewport(m: m, study: study, s: s, p: .axial)
          HStack {
            Button {
              m.step(-1, plane: .axial)
            } label: {
              Image(systemName: "chevron.left")
            }.disabled(m.xyz[2] == 0).accessibilityLabel(tr("Previous slice", "이전 단면"))
            Text(tr("Current series", "기준 시리즈")).font(.callout)
            Button {
              m.step(1, plane: .axial)
            } label: {
              Image(systemName: "chevron.right")
            }.disabled(m.xyz[2] >= s.dims[2] - 1).accessibilityLabel(tr("Next slice", "다음 단면"))
          }.controlSize(.small).frame(height: 32)
          Text(tr("No spatial registration", "공간 정합 없음")).font(.caption).foregroundStyle(.secondary)
            .frame(height: 34)
        }
        Compare(m: m, study: study)
      }
    case .grid:
      VStack(spacing: 2) {
        HStack(spacing: 2) {
          Viewport(m: m, study: study, s: s, p: .axial)
          Viewport(m: m, study: study, s: s, p: .coronal)
        }
        HStack(spacing: 2) {
          Viewport(m: m, study: study, s: s, p: .sagittal)
          Viewport(m: m, study: study, s: s, p: .volume)
        }
      }
    case .surface: SurfacePanel(m: m, study: study)
      default: Viewport(m: m, study: study, s: s, p: m.currentPlane).id(m.currentPlane)
      }
    }.environment(\.colorScheme, .dark)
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
        stepButton(-1)
        play
        stepButton(1)
        speed
        Text(plane.title).foregroundStyle(plane.tint).fixedSize()
      #else
        if let probe = m.probe {
          ProbeDetails(m: m, probe: probe, unit: s.unit ?? "")
        } else {
          play
        }
      #endif
      Slider(
        value: Binding(
          get: { Double(number) },
          set: { m.goToSlice(Int($0.rounded())) }),
        in: 1...Double(max(2, count))
      ).accessibilityLabel(plane.title + " " + tr("slice", "단면"))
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
    Button { m.playing.toggle() } label: {
      Label(
        m.playing ? tr("Pause", "일시 정지") : tr("Play", "재생"),
        systemImage: m.playing ? "pause.fill" : "play.fill"
      ).labelStyle(.iconOnly)
        #if os(iOS)
          .frame(width: 44, height: 44)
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
        #endif
    }.disabled(delta < 0 ? number == 1 : number == count).help(title)
  }

  private var speed: some View {
    Picker(tr("Playback speed", "재생 속도"), selection: $m.fps) {
      ForEach(Array(Set([5.0, 12, 24, 30, m.fps])).sorted(), id: \.self) { v in
        Text("\(fmt(v)) fps").tag(v)
      }
    }.pickerStyle(.menu).disabled(count < 2)
      #if os(macOS)
        .labelsHidden().frame(width: 88)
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
      Button { expanded = true } label: {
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
        Button { m.invalidateProbe() } label: {
          Label(tr("Clear measurement", "측정 지우기"), systemImage: "xmark.circle")
        }.labelStyle(.iconOnly)
      #endif
    }.monospacedDigit()
  }
}
