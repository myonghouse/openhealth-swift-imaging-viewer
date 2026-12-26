import SwiftUI
import ViewerKit

extension Display {
  func renderParameters(for plane: Plane, comparison: Bool = false) -> Display {
    var params = self
    let defaults = Display()
    if comparison {
      params.segment = false
      params.peer = nil
    }
    if !plane.projection {
      params.yaw = defaults.yaw
      params.pitch = defaults.pitch
      params.threshold = defaults.threshold
      params.upper = defaults.upper
      params.opacity = defaults.opacity
      params.size = defaults.size
    }
    if plane.projection || params.segment {
      params.peer = nil
      params.sharpen = defaults.sharpen
      params.slab = 0
      if plane != .mip { params.hot = false }
    }
    if params.slab == 0 { params.projection = defaults.projection }
    if params.peer == nil {
      params.blend = defaults.blend
      params.ceiling = defaults.ceiling
    }
    return params
  }
}
struct RenderKey: Equatable {
  let study: UUID
  let n, index, mask: Int
  let plane: Plane
  let display: Display
  var maskPending = false
  init(
    study: UUID, n: Int, index: Int, mask: Int, plane: Plane, display: Display,
    maskPending: Bool = false
  ) {
    self.study = study
    self.n = n
    self.index = index
    self.mask = mask
    self.plane = plane
    self.display = display.renderParameters(for: plane)
    self.maskPending = maskPending
  }
}
struct Mapping {
  let rect: CGRect
  let w, h: Double
  init(size: CGSize, series s: Series, plane p: Plane, zoom: Double, offset: CGSize) {
    let aspect = s.aspect(p)
    let width = min(size.width, size.height * aspect) * zoom
    let height = width / aspect
    rect = CGRect(
      x: (size.width - width) / 2 + offset.width, y: (size.height - height) / 2 + offset.height,
      width: width, height: height)
    w = Double(s.dims[p.axes[0]])
    h = Double(s.dims[p.axes[1]])
  }
  func view(_ p: CGPoint) -> CGPoint {
    CGPoint(
      x: rect.minX + (p.x + 0.5) * rect.width / w, y: rect.minY + (p.y + 0.5) * rect.height / h)
  }
  func voxel(_ p: CGPoint) -> CGPoint {
    CGPoint(
      x: max(0, min(w - 1, (p.x - rect.minX) * w / rect.width - 0.5)),
      y: max(0, min(h - 1, (p.y - rect.minY) * h / rect.height - 0.5)))
  }
}

struct OrientationMarkers: View {
  let s: Series, p: Plane
  var body: some View {
    if s.stack && !p.projection {
      let x = s.axes[p.axes[0]]
      let y = s.axes[p.axes[1]]
      ZStack {
        HStack {
          marker(x[0])
          Spacer()
          marker(x[1])
        }
        VStack {
          marker(y[p == .axial ? 0 : 1])
          Spacer()
          marker(y[p == .axial ? 1 : 0])
        }
      }.padding(5).allowsHitTesting(false)
    }
  }
  func marker(_ text: String) -> some View {
    Text(text).font(.system(size: 11, weight: .bold)).foregroundStyle(.white).padding(4).background(
      .black.opacity(0.78), in: RoundedRectangle(cornerRadius: 5))
  }
}
struct Viewport: View {
  @Bindable var m: Studio
  let study: Study, s: Series, p: Plane
  @State private var frame: Frame?
  @State private var shown: RenderKey?
  @State private var failed = false
  @State private var zoom = 1.0
  @State private var offset = CGSize.zero
  @State private var startZoom = 1.0
  @State private var startOffset = CGSize.zero
  @State private var startDisplay = Display()
  @State private var path = [CGPoint]()
  @State private var pinching: Double?
  private var index: Int { p.projection ? 0 : m.xyz[p.axes[2]] }
  private var key: RenderKey {
    RenderKey(
      study: study.id, n: m.seriesIndex, index: index, mask: m.maskVersion, plane: p,
      display: m.display, maskPending: m.maskPending)
  }
  var body: some View {
    let request = key
    GeometryReader { g in
      let map = Mapping(size: g.size, series: s, plane: p, zoom: zoom, offset: offset)
      ZStack {
        Color.black
        if let frame, !failed {
          Image(decorative: frame.image, scale: 1).resizable().interpolation(.high)
            .frame(width: map.rect.width, height: map.rect.height).position(
              x: map.rect.midX, y: map.rect.midY)
          if !p.projection && shown == request { overlays(map) }
          OrientationMarkers(s: s, p: p)
        } else if failed {
          Text(tr("Rendering unavailable", "렌더링 불가")).foregroundStyle(.orange)
        } else {
          ProgressView().controlSize(.small)
        }
        labels
      }
      .clipped().contentShape(Rectangle())
      #if os(macOS)
        .background {
          if !p.projection {
            SliceWheel { delta in
              guard !m.loading, !m.tool.editing || p == .axial else { return }
              m.playing = false
              m.active = p
              m.step(delta, plane: p)
            }
          }
        }
      #endif
      .gesture(drag(map))
      .simultaneousGesture(
        MagnificationGesture().onChanged { v in
          if pinching == nil {
            pinching = zoom
            path = []
          }
          zoom = max(0.3, min(12, (pinching ?? 1) * v))
        }.onEnded { _ in pinching = nil }
      )
      .overlay(
        Rectangle().strokeBorder(
          m.active == p ? p.tint.opacity(0.85) : .white.opacity(0.12),
          lineWidth: m.active == p ? 2 : 1
        ).allowsHitTesting(false)
      )
      .overlay(alignment: .topTrailing) {
        HStack {
          if shown != request && !failed { ProgressView().controlSize(.mini) }
          Button {
            if m.layout == .grid {
              m.setLayout(p == .volume ? .volume : .single)
              m.active = p
            } else {
              m.setLayout(.grid)
            }
          } label: {
            Image(
              systemName: m.layout == .grid
                ? "arrow.up.left.and.arrow.down.right" : "square.grid.2x2"
            ).padding(8)
          }
          .accessibilityLabel(m.layout == .grid ? tr("Expand pane", "화면 확대") : "MPR").buttonStyle(
            .plain
          ).disabled(!s.stack)
        }.padding(5)
      }
    }
    .task(id: request) {
      guard !m.maskUnavailable else {
        frame = nil
        shown = nil
        failed = !m.maskPending
        return
      }
      if shown == request && !failed {
        m.rendered[p] = request.index
        return
      }
      do {
        if p.projection { try await Task.sleep(for: .milliseconds(65)) }
        let next = try await study.render(
          request.n, plane: p, index: request.index, display: request.display,
          sliceMask: m.sliceMask(p, request.index))
        try Task.checkCancellation()
        guard key == request else { return }
        frame = next
        shown = request
        if !p.projection && m.rendered[p] != request.index { m.rendered[p] = request.index }
        failed = false
      } catch {
        if !Task.isCancelled && key == request {
          shown = nil
          if m.active == p { m.playing = false }
          failed = true
          frame = nil
        }
      }
    }
    .onChange(of: m.viewportReset) { _, _ in
      zoom = 1
      offset = .zero
      path = []
    }
    .onChange(of: index) { _, _ in path = [] }
  }

  private var labels: some View {
    let visible = shown?.display ?? m.display
    return VStack(alignment: .leading) {
      HStack(spacing: 7) {
        Circle().fill(p.tint).frame(width: 6, height: 6)
        Text(p.title).bold()
        if !p.projection {
          Text("\((shown?.index ?? index)+1) / \(s.dims[p.axes[2]])").monospacedDigit()
            .foregroundStyle(.secondary)
        }
      }.padding(.horizontal, 9).padding(.vertical, 5).background(
        .black.opacity(0.68), in: Capsule())
      Spacer()
      HStack {
        if p.projection {
          Text("\(Int(visible.yaw))°  /  \(Int(visible.pitch))°")
        } else {
          Text("W \(fmt(visible.width))   L \(fmt(visible.center))").padding(4).background(
            .black.opacity(0.78), in: Capsule())
        }
        Spacer()
        Text("\(Int(zoom*100))%").padding(4).background(.black.opacity(0.78), in: Capsule())
      }.font(.system(size: 10, design: .monospaced)).foregroundStyle(.white.opacity(0.78)).shadow(
        color: .black, radius: 2)
    }.font(.system(size: 12)).padding(10).allowsHitTesting(false)
  }

  private func overlays(_ map: Mapping) -> some View {
    let marks = p == .axial ? m.marks.filter { $0.slice == index } : []
    let current = p.point(m.xyz, dims: s.dims)
    let cross = m.crosshair && s.stack
    let pending = m.angles.map(\.cg)
    let roi = m.probePlane == p ? m.probePath : []
    return Canvas { c, size in
      func line(_ a: CGPoint, _ b: CGPoint, _ color: Color, _ width: Double = 1.3) {
        var l = Path()
        l.move(to: a)
        l.addLine(to: b)
        c.stroke(l, with: .color(color), lineWidth: width)
      }
      func draw(_ points: [CGPoint], _ kind: AnnotationKind?, _ text: String) {
        let pts = points.map(map.view)
        guard let first = pts.first, let last = pts.last else { return }
        if kind == .box {
          c.stroke(
            Path(
              CGRect(
                x: min(first.x, last.x), y: min(first.y, last.y), width: abs(first.x - last.x),
                height: abs(first.y - last.y))), with: .color(.yellow), lineWidth: 1.5)
        } else {
          for (a, b) in zip(pts, pts.dropFirst()) { line(a, b, .yellow, 1.7) }
        }
        for pt in [first, last] {
          c.fill(
            Path(ellipseIn: CGRect(x: pt.x - 3, y: pt.y - 3, width: 6, height: 6)),
            with: .color(.yellow))
        }
        if !text.isEmpty {
          let caption = c.resolve(
            Text(String(text.prefix(64))).font(.system(size: 12, weight: .semibold))
              .foregroundColor(.yellow))
          let measured = caption.measure(in: CGSize(width: max(20, size.width - 20), height: 48))
          let origin = CGPoint(
            x: max(5, min(last.x + 12, size.width - measured.width - 6)),
            y: max(5, min(last.y - measured.height - 17, size.height - measured.height - 6)))
          let rect = CGRect(origin: origin, size: measured)
          c.fill(
            Path(roundedRect: rect.insetBy(dx: -4, dy: -3), cornerRadius: 4),
            with: .color(.black.opacity(0.8)))
          c.draw(caption, in: rect)
        }
      }
      if cross {
        let q = map.view(current)
        for (a, b) in [
          (CGPoint(x: q.x, y: 0), CGPoint(x: q.x, y: q.y - 8)),
          (CGPoint(x: q.x, y: q.y + 8), CGPoint(x: q.x, y: size.height)),
        ] { line(a, b, (p == .sagittal ? Color.cyan : Color.orange).opacity(0.62), 0.8) }
        line(
          CGPoint(x: 0, y: q.y), CGPoint(x: q.x - 8, y: q.y),
          (p == .axial ? Color.cyan : .mint).opacity(0.68), 0.8)
        line(
          CGPoint(x: q.x + 8, y: q.y), CGPoint(x: size.width, y: q.y),
          (p == .axial ? Color.cyan : .mint).opacity(0.68), 0.8)
      }
      if p == .axial {
        for a in marks { draw(a.points.map(\.cg), a.kind, a.caption(s)) }
        if !pending.isEmpty { draw(pending, .angle, "") }
        if m.tool.editing { draw(path, AnnotationKind(rawValue: m.tool.rawValue), "") }
      }
      if !m.playing, let a = roi.first, let b = roi.last {
        let x = map.view(a)
        let y = map.view(b)
        let r = max(3, hypot(y.x - x.x, y.y - x.y))
        c.stroke(
          Path(ellipseIn: CGRect(x: x.x - r, y: x.y - r, width: 2 * r, height: 2 * r)),
          with: .color(.yellow), lineWidth: 1.5)
      }
    }.allowsHitTesting(false)
  }
  private func drag(_ map: Mapping) -> some Gesture {
    DragGesture(minimumDistance: 0).onChanged { e in
      guard pinching == nil else { return }
      if path.isEmpty {
        guard !m.tool.editing || p == .axial else { return }
        guard
          map.rect.contains(e.startLocation) || m.tool == .pan || m.tool == .window || p.projection
        else { return }
        if (m.tool.editing || m.tool == .probe) && (failed || shown != key || m.playing) { return }
        startZoom = zoom
        startOffset = offset
        startDisplay = m.display
        path = [map.voxel(e.startLocation)]
        m.active = p
        if p.projection { m.playing = false }
      }
      let d = e.translation
      let pt = map.voxel(e.location)
      if m.tool == .pan {
        offset = CGSize(width: startOffset.width + d.width, height: startOffset.height + d.height)
      } else if m.tool == .zoom {
        zoom = max(0.3, min(12, startZoom * exp(-d.height / 180)))
      } else if m.tool == .window {
        let k = max(0.01, startDisplay.width / 180)
        m.display.width = max(1, startDisplay.width + d.width * k)
        m.display.center = startDisplay.center - d.height * k
      } else if p.projection {
        guard hypot(d.width, d.height) > 3 else { return }
        m.display.yaw = (startDisplay.yaw + d.width * 0.65).truncatingRemainder(dividingBy: 360)
        m.display.pitch = max(-89, min(89, startDisplay.pitch - d.height * 0.5))
      } else if m.tool == .locate {
        m.xyz = p.locate(pt, in: m.xyz, dims: s.dims)
      } else if path.count < 4096 && path.last != pt {
        path.append(pt)
      }
    }.onEnded { e in
      defer { path = [] }
      guard pinching == nil, !path.isEmpty else { return }
      if p.projection, m.tool == .locate, shown == key, !failed,
        hypot(e.translation.width, e.translation.height) <= 3, map.rect.contains(e.location)
      {
        m.pick(
          p, u: (e.location.x - map.rect.minX) / map.rect.width,
          v: (e.location.y - map.rect.minY) / map.rect.height)
        return
      }
      guard !path.isEmpty, !p.projection, !failed, shown == key else { return }
      if m.tool == .probe, let a = path.first, let b = path.last {
        m.read(a == b ? [a] : [a, b], plane: p)
      } else if m.tool.editing && p == .axial && shown?.index == index {
        m.edit(path)
      }
    }
  }
}

func fmt(_ value: Double) -> String { String(format: abs(value) > 10 ? "%.0f" : "%.2f", value) }
