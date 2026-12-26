import SwiftUI
import ViewerKit

extension Color {
  static let panel = Color(red: 0.079, green: 0.094, blue: 0.117)
  static let bar = Color(red: 0.112, green: 0.132, blue: 0.162)
  static let accent = Color(red: 0.26, green: 0.83, blue: 0.86)
}
struct StudyCanvas: View {
  @Bindable var m: Studio
  let study: Study
  let s: Series
  var body: some View {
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
      } catch { message = tr("No automatic window is available.", "자동 창 조절을 사용할 수 없습니다.") }
    }
  }
}

struct WorkspaceBackdrop: View {
  var body: some View {
    LinearGradient(
      colors: [
        Color(red: 0.075, green: 0.18, blue: 0.22),
        Color(red: 0.055, green: 0.076, blue: 0.105),
        Color(red: 0.095, green: 0.105, blue: 0.16),
      ], startPoint: .topLeading, endPoint: .bottomTrailing
    ).ignoresSafeArea()
  }
}

extension View {
  @ViewBuilder func controlChrome(radius: CGFloat = 22) -> some View {
    #if compiler(>=6.2)
      if #available(iOS 26.0, macOS 26.0, *) {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        self.background {
          Color.clear.glassEffect(.regular, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.13), lineWidth: 0.75))
            .allowsHitTesting(false)
        }
      } else {
        self.background(.regularMaterial, in: RoundedRectangle(cornerRadius: radius))
      }
    #else
      self.background(.regularMaterial, in: RoundedRectangle(cornerRadius: radius))
    #endif
  }
}
