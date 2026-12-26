import SwiftUI
import ViewerKit

struct Compare: View {
  @Bindable var m: Studio
  let study: Study
  @State private var other: Int?
  @State private var index = 0
  @State private var frame: Frame?
  var body: some View {
    let n = other ?? m.comparisons.first
    VStack {
      if let n, m.comparisons.contains(n) {
        let s = study.catalog.series[n]
        Picker(
          tr("Comparison", "비교"),
          selection: Binding(
            get: { n },
            set: { i in
              other = i
              index = study.catalog.series[i].middle[2]
              frame = nil
            })
        ) {
          ForEach(m.comparisons, id: \.self) { i in
            let row = study.catalog.series[i]
            Text("#\(i+1)   \(row.date ?? "")   \(row.label)").tag(i)
          }
        }.padding(12)
        GeometryReader { g in
          ZStack {
            Color.black
            if let frame {
              Image(decorative: frame.image, scale: 1).resizable().aspectRatio(
                s.aspect(.axial), contentMode: .fit)
            } else {
              ProgressView()
            }
          }.frame(width: g.size.width, height: g.size.height)
        }
        .task(
          id: RenderKey(
            study: study.id, n: n, index: index, mask: 0, plane: .axial, display: m.display)
        ) {
          var d = m.display
          d.peer = nil
          d.segment = false
          do {
            let result = try await study.render(n, plane: .axial, index: index, display: d)
            try Task.checkCancellation()
            frame = result
          } catch { if !Task.isCancelled { frame = nil } }
        }
        HStack {
          Text(tr("Independent slice", "독립 단면"))
          Slider(
            value: Binding(get: { Double(index) }, set: { index = Int($0.rounded()) }),
            in: 0...Double(max(1, s.dims[2] - 1))
          ).disabled(s.dims[2] < 2)
          Text("\((frame?.index ?? index)+1) / \(s.dims[2])")
        }.font(.caption).padding(12)
      }
    }.onAppear { if let n { index = study.catalog.series[n].middle[2] } }
  }
}

/// Observe the wheel only over this viewport and leave scrolling in other panes intact.
#if os(macOS)
  struct SliceWheel: NSViewRepresentable {
    let action: (Int) -> Void
    final class Wheel: NSView {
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
    func updateNSView(_ nsView: Wheel, context: Context) { nsView.handle = action }
  }

#endif
