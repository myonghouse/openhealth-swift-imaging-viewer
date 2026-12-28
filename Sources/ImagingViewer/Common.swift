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
