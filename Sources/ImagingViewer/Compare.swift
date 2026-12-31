import SwiftUI
import ViewerKit

struct Compare: View {
  @Bindable var m: Studio
  let study: Study
  @State private var other: Int?
  @State private var index = 0
  @State private var frame: Frame?
  @State private var shown: RenderKey?
  @State private var failed: RenderKey?
  @State private var retry = 0
  @State private var linked = false
  @State private var zoom = 1.0
  @State private var pan = CGSize.zero
  @GestureState private var drag = CGSize.zero
  static func bounded(_ pan: CGSize, size: CGSize, aspect: Double, zoom: Double) -> CGSize {
    let width = min(size.width, size.height * aspect) * zoom
    let x = max(0, (width - size.width) / 2)
    let y = max(0, (width / aspect - size.height) / 2)
    return CGSize(width: min(x, max(-x, pan.width)), height: min(y, max(-y, pan.height)))
  }
  @State private var useSeriesWindow = false
  static func synchronizedIndex(_ index: Int, from: Int, to: Int) -> Int {
    guard from > 1, to > 1 else { return 0 }
    return Int((Double(min(max(0, index), from - 1)) / Double(from - 1) * Double(to - 1)).rounded())
  }
  private func parameters(_ s: Series) -> Display {
    var d = m.display.renderParameters(for: .axial, comparison: true)
    if useSeriesWindow {
      d.width = s.window[1]
      d.center = s.window[0]
    }
    return d
  }
  var body: some View {
    let n = other ?? m.comparisons.first
    VStack(spacing: 0) {
      if let n, m.comparisons.contains(n) {
        let s = study.catalog.series[n]
        let position =
          linked
          ? Self.synchronizedIndex(m.xyz[2], from: m.series?.dims[2] ?? 1, to: s.dims[2]) : index
        let request = RenderKey(
          study: study.id, n: n, index: position, mask: retry, plane: .axial, display: parameters(s)
        )
        Picker(
          tr("Comparison", "비교"),
          selection: Binding(
            get: { n },
            set: { i in
              other = i
              index = study.catalog.series[i].middle[2]
              frame = nil
              shown = nil
              failed = nil
              zoom = 1
              pan = .zero
            })
        ) {
          ForEach(m.comparisons, id: \.self) { i in
            let row = study.catalog.series[i]
            Text("#\(i+1)   \(row.date ?? "")   \(m.seriesTitle(i))").tag(i)
          }
        }.padding(.horizontal, 12).frame(height: 38).viewerChrome().padding(.vertical, 2)
        GeometryReader { g in
          let shift = CGSize(width: pan.width + drag.width, height: pan.height + drag.height)
          ZStack {
            Color.black
            if failed == request {
              VStack {
                Text(tr("Rendering unavailable", "렌더링 불가"))
                Button(tr("Retry", "다시 시도")) { retry += 1 }
              }
            } else if shown?.study == request.study, shown?.n == request.n, let frame {
              Image(decorative: frame.image, scale: 1).resizable().aspectRatio(
                s.aspect(.axial), contentMode: .fit
              ).scaleEffect(zoom).offset(
                Self.bounded(shift, size: g.size, aspect: s.aspect(.axial), zoom: zoom)
              )
              .gesture(
                DragGesture().updating($drag) { value, state, _ in state = value.translation }
                  .onEnded { value in
                    pan = Self.bounded(
                      CGSize(
                        width: pan.width + value.translation.width,
                        height: pan.height + value.translation.height), size: g.size,
                      aspect: s.aspect(.axial), zoom: zoom)
                  }
              )
              .onChange(of: zoom) { _, value in
                pan = Self.bounded(pan, size: g.size, aspect: s.aspect(.axial), zoom: value)
              }
              .onChange(of: g.size) { _, size in
                pan = Self.bounded(pan, size: size, aspect: s.aspect(.axial), zoom: zoom)
              }
            } else {
              ProgressView()
            }
          }.frame(width: g.size.width, height: g.size.height).clipped()
            .overlay {
              if shown?.study == request.study, shown?.n == request.n {
                OrientationMarkers(s: s, p: .axial)
              }
            }
            .overlay(alignment: .bottomLeading) {
              if let shown, shown.study == request.study, shown.n == request.n {
                Text("W \(fmt(shown.display.width))  L \(fmt(shown.display.center))").font(
                  .caption.monospacedDigit()
                ).imageReadout()
              }
            }
            #if os(macOS)
              .background {
                SliceWheel { delta in
                  if linked {
                    m.step(delta, plane: .axial)
                  } else {
                    index = max(0, min(s.dims[2] - 1, index + delta))
                  }
                }
              }
            #endif
        }
        .overlay(alignment: .topLeading) {
          if shown != request && frame != nil { ProgressView().controlSize(.mini).padding(10) }
        }
        .onDisappear { m.comparisonPending = false }
        .task(id: request) {
          guard !Task.isCancelled else { return }
          m.comparisonPending = linked
          defer { if !Task.isCancelled { m.comparisonPending = false } }
          do {
            let next = try await study.render(
              n, plane: .axial, index: request.index, display: request.display)
            try Task.checkCancellation()
            frame = next
            shown = request
            failed = nil
          } catch {
            if !Task.isCancelled {
              failed = request
              shown = nil
              frame = nil
            }
          }
        }
        HStack {
          #if os(iOS)
            Menu {
              Toggle(tr("Link %", "비율 연동"), isOn: $linked)
              Toggle(tr("Series W/L", "원래 창"), isOn: $useSeriesWindow)
            } label: {
              Label(tr("Compare", "비교"), systemImage: linked ? "link" : "slider.horizontal.3")
                .comparisonTarget()
            }
          #else
            Toggle(tr("Link %", "비율 연동"), isOn: $linked).help(
              tr(
                "Matches relative slice positions only. No registration.",
                "단면 순서 비율만 연결하며 해부학적 위치 정합은 하지 않습니다.")
            )
            Toggle(tr("Series W/L", "원래 창"), isOn: $useSeriesWindow)
          #endif
          Spacer()
          Button {
            zoom = max(1, zoom - 0.5)
          } label: {
            Image(systemName: "minus.magnifyingglass").comparisonTarget()
          }
          Button {
            zoom = 1
          } label: {
            Text("\(Int(zoom*100))%").comparisonTarget()
          }
          Button {
            zoom = min(6, zoom + 0.5)
          } label: {
            Image(systemName: "plus.magnifyingglass").comparisonTarget()
          }
        }.font(.caption).padding(.horizontal, 8).comparisonRow()
          .onChange(of: linked) { old, new in
            if old && !new {
              index = Self.synchronizedIndex(m.xyz[2], from: m.series?.dims[2] ?? 1, to: s.dims[2])
            }
          }

        HStack {
          if linked {
            Text(tr("Relative only · not registered", "상대 순서 · 위치 정합 없음")).foregroundStyle(.yellow)
          } else {
            Slider(
              value: Binding(get: { Double(index) }, set: { index = Int($0.rounded()) }),
              in: 0...Double(max(1, s.dims[2] - 1))
            ).disabled(s.dims[2] < 2)
          }
          Text("\((shown?.index ?? position)+1) / \(s.dims[2])")
        }.font(.caption).padding(.horizontal, 10).frame(height: 34)
      }
    }.onAppear { if let n { index = study.catalog.series[n].middle[2] } }
  }
}

/// Observe the wheel only over this viewport and leave scrolling in other panes intact.
#if os(macOS)
  struct SliceWheel: NSViewRepresentable {
    var onZoom: ((Double, CGPoint) -> Void)? = nil
    let action: (Int) -> Void
    final class Wheel: NSView {
      var zoomAt: ((Double, CGPoint) -> Void)?
      var handle: ((Int) -> Void)?
      var monitor: Any?
      var remainder = 0.0
      override func hitTest(_ point: NSPoint) -> NSView? { nil }
      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor {
          NSEvent.removeMonitor(monitor)
          self.monitor = nil
        }
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
          guard let self, let window = self.window, window == event.window,
            window.attachedSheet == nil,
            self.bounds.contains(self.convert(event.locationInWindow, from: nil))
          else { return event }
          if event.phase == .began { self.remainder = 0 }
          if event.modifierFlags.contains(.option), let zoomAt = self.zoomAt {
            let point = self.convert(event.locationInWindow, from: nil)
            zoomAt(
              max(
                -0.4,
                min(0.4, event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.008 : 0.10))),
              CGPoint(x: point.x, y: self.bounds.height - point.y))
            self.remainder = 0
            return nil
          }
          guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
          else { return event }
          self.remainder += event.scrollingDeltaY / (event.hasPreciseScrollingDeltas ? 18 : 1)
          let delta = Int(self.remainder)
          if delta != 0 {
            self.handle?(-max(-6, min(6, delta)))
            self.remainder -= Double(delta)
          }
          return nil
        }
      }
      deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
    func makeNSView(context: Context) -> Wheel { Wheel() }
    func updateNSView(_ nsView: Wheel, context: Context) {
      nsView.handle = action
      nsView.zoomAt = onZoom
    }
  }

#endif
