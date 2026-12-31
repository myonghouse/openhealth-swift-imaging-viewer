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
    if plane != .mip { params.rangeMIP = false }
    if plane != .volume { params.mesh = false }
    if !params.mesh {
      params.clipAxis = defaults.clipAxis
      params.clipPercent = defaults.clipPercent
      params.smooth = defaults.smooth
      params.wire = false
      params.light = defaults.light
    }
    if !plane.projection {
      params.firstSlice = 0
      params.lastSlice = nil
      params.patientOrientation = false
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
  @GestureState private var dragging = false
  @State private var lastOrbit: ContinuousClock.Instant?
  @State private var path = [CGPoint]()
  @State private var pinching: Double?
  private var index: Int { p.projection ? 0 : m.xyz[p.axes[2]] }
  private var key: RenderKey {
    RenderKey(
      study: study.id, n: m.seriesIndex, index: index, mask: m.maskVersion, plane: p,
      display: m.display.interactiveProjection(p.projection && dragging && lastOrbit != nil),
      maskPending: m.maskPending)
  }
  var body: some View {
    let request = key
    VStack(spacing: 0) {
      if m.layout == .grid { paneHeader(request) }
      imageArea(request)
    }
    .task(id: request) {
      guard !m.maskUnavailable else {
        frame = nil
        shown = nil
        failed = !m.maskPending
        return
      }
      if shown == request && !failed {
        if !p.projection && m.rendered[p] != request.index { m.rendered[p] = request.index }
        return
      }
      do {
        if p.projection && request.display.size == m.display.size {
          try await Task.sleep(for: .milliseconds(65))
        }
        try Task.checkCancellation()
        let next = try await study.render(
          request.n, plane: p, index: request.index, display: request.display,
          sliceMask: m.sliceMask(p, request.index))
        try Task.checkCancellation()
        guard key == request else { return }
        frame = next
        shown = request
        #if DEBUG && os(macOS)
          if p == .volume && m.sample && CommandLine.arguments.contains("--slow-preview") {
            m.rendered[p] = request.index
          }
        #endif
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

  private func imageArea(_ request: RenderKey) -> some View {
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
        if m.layout != .grid { labels(width: g.size.width) }
      }
      .clipped().contentShape(Rectangle())
      #if os(macOS)
        .background {
          if !p.projection {
            SliceWheel(onZoom: { delta, point in
              magnify(zoom * exp(delta), at: point, size: g.size)
            }) { delta in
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
        MagnifyGesture().onChanged { v in
          if pinching == nil {
            pinching = zoom
            path = []
          }
          magnify(
            (pinching ?? 1) * v.magnification,
            at: CGPoint(x: v.startAnchor.x * g.size.width, y: v.startAnchor.y * g.size.height),
            size: g.size)
        }.onEnded { _ in pinching = nil }
      )
      .overlay(alignment: .topTrailing) {
        if m.layout != .grid && s.stack {
          HStack {
            if shown != request && !failed { ProgressView().controlSize(.mini) }
            expandButton
          }.padding(5)
        }
      }
    }
  }

  #if os(macOS)
    private let target: CGFloat = 28
  #else
    private let target: CGFloat = 44
  #endif

  private var paneTitle: String {
    p == .volume ? tr("3D Volume", "3D 볼륨") : p.title
  }

  private var expandButton: some View {
    let grid = m.layout == .grid
    let title = grid ? tr("Expand", "확대") + " " + paneTitle : tr("Return to MPR", "MPR로 돌아가기")
    return Button {
      if grid {
        if p.projection {
          m.setLayout(.volume)
          m.active = p
        } else {
          m.showSlicePlane(p)
        }
      } else {
        m.setLayout(.grid)
      }
    } label: {
      Image(systemName: grid ? "arrow.up.left.and.arrow.down.right" : "square.grid.2x2")
        .font(.system(size: 12, weight: .semibold))
        .frame(width: 28, height: 28).viewerChrome(14)
        .frame(width: target, height: target).contentShape(Rectangle())
    }.buttonStyle(.plain).help(title).accessibilityLabel(title)
  }

  private var positionText: String {
    if p.projection {
      let d = shown?.display ?? m.display
      return "\(Int(d.yaw))° · \(Int(d.pitch))°"
    }
    return "\((shown?.index ?? index) + 1) / \(s.dims[p.axes[2]])"
  }

  private func paneHeader(_ request: RenderKey) -> some View {
    let selected = m.currentPlane == p
    return HStack(spacing: 4) {
      Menu {
        Section(paneTitle) {
          Text(positionText)
          if let visible = shown?.display, !p.projection {
            Text("W \(fmt(visible.width))   L \(fmt(visible.center))")
          }
          Text(tr("Zoom", "확대") + "  \(Int(zoom * 100))%")
        }
        Section {
          paneStep(-1)
          paneStep(1)
          if p.projection {
            Button(tr("Reset camera", "카메라 초기화")) {
              m.display.yaw = Display().yaw
              m.display.pitch = Display().pitch
            }
          } else {
            Button(tr("Middle slice", "가운데 단면")) {
              m.movePane(p, by: s.middle[p.axes[2]] - index)
            }.disabled(m.tool.editing && p != .axial)
          }
        }
        Button(tr("Fit image", "영상 맞춤")) {
          zoom = 1
          offset = .zero
        }
        if !p.projection {
          Toggle(tr("Crosshair", "십자선"), isOn: $m.crosshair)
        }
      } label: {
        HStack(spacing: 5) {
          if selected {
            Image(systemName: "checkmark.circle.fill").imageScale(.small)
          }
          Text(paneTitle).font(.callout.weight(.semibold)).lineLimit(1)
          Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
        }
        .foregroundStyle(selected ? Color.white : Color.white.opacity(0.82))
        .padding(.horizontal, 4).frame(minHeight: target).contentShape(Rectangle())
      }
      .menuStyle(.borderlessButton).menuIndicator(.hidden)
      .accessibilityLabel(paneTitle).accessibilityValue(positionText)
      .accessibilityAddTraits(selected ? .isSelected : [])
      .help(tr("Pane controls", "화면 조작"))
      #if os(macOS)
        .fixedSize(horizontal: true, vertical: false)
      #else
        .lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
      #endif

      Spacer(minLength: 0)
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 3) {
          paneStep(-1).labelStyle(.iconOnly)
          Text(positionText).fixedSize()
          paneStep(1).labelStyle(.iconOnly)
        }.fixedSize()
        Text(positionText).fixedSize()
        Color.clear.frame(width: 0, height: 1)
      }.font(.callout.monospacedDigit()).foregroundStyle(.white.opacity(0.86))
      Spacer(minLength: 0)
      if shown != request && !failed {
        ProgressView().controlSize(.mini)
      }
      expandButton.layoutPriority(2)
    }
    .padding(.horizontal, 3).padding(.bottom, 3)
    .background(.black)
  }

  private func paneStep(_ direction: Int) -> some View {
    let back = direction < 0
    let title =
      p.projection
      ? (back ? tr("Orbit left", "왼쪽 회전") : tr("Orbit right", "오른쪽 회전"))
      : (back ? tr("Previous slice", "이전 단면") : tr("Next slice", "다음 단면"))
    let icon =
      p.projection
      ? (back ? "rotate.left" : "rotate.right")
      : (back ? "chevron.left" : "chevron.right")
    return Button {
      m.movePane(p, by: direction)
    } label: {
      Label(title, systemImage: icon)
        .frame(width: target, height: target).contentShape(Rectangle())
    }
    .buttonStyle(.plain).help(title).accessibilityLabel(title)
    .disabled(
      (m.tool.editing && p != .axial)
        || (!p.projection && (back ? index == 0 : index == s.dims[p.axes[2]] - 1)))
  }

  private func labels(width: CGFloat) -> some View {
    let visible = shown?.display ?? m.display
    // Keep the mid-edge orientation markers clear in narrow MPR panes.
    let narrow = width < 332 && !p.projection && s.stack
    return VStack(alignment: .leading) {
      HStack(spacing: 7) {
        Text(p.title).bold()
        if !p.projection {
          Text("\((shown?.index ?? index)+1) / \(s.dims[p.axes[2]])").monospacedDigit()
            .foregroundStyle(.secondary)
        }
      }.imageReadout()
        .padding(.top, narrow ? 20 : 0)
      Spacer()
      let details =
        p.projection
        ? "\(Int(visible.yaw))°  /  \(Int(visible.pitch))°"
        : "W \(fmt(visible.width))   L \(fmt(visible.center))"
      let scale = "\(Int(zoom*100))%"
      if !failed {
        ViewThatFits(in: .horizontal) {
          HStack {
            Text(details).fixedSize().imageReadout()
            Spacer(minLength: 4)
            Text(scale).fixedSize().imageReadout()
          }
          VStack(alignment: .leading, spacing: 2) {
            Text(details).fixedSize(horizontal: false, vertical: true)
            Text(scale)
          }.padding(5).background(.black.opacity(0.84), in: RoundedRectangle(cornerRadius: 8))
        }.font(.caption.monospacedDigit()).foregroundStyle(.white)
          .padding(.bottom, narrow ? 20 : 0)
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
      .font(.system(size: 12)).padding(10).allowsHitTesting(false)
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
        if s.stack && m.spherical && (m.tool == .brush || m.tool == .erase) {
          let center = map.view(path.last ?? current)
          let rx = m.sphereRadius * map.rect.width / (map.w * s.spacing[0])
          let ry = m.sphereRadius * map.rect.height / (map.h * s.spacing[1])
          let ring = Path(
            ellipseIn: CGRect(x: center.x - rx, y: center.y - ry, width: rx * 2, height: ry * 2))
          c.stroke(ring, with: .color(m.tool == .erase ? .red : .mint), lineWidth: 1.6)
        } else if m.tool.editing {
          draw(path, AnnotationKind(rawValue: m.tool.rawValue), "")
        }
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
  private func magnify(_ proposed: Double, at point: CGPoint, size: CGSize) {
    let next = max(0.3, min(12, proposed))
    let scale = next / zoom
    let x = point.x - size.width / 2
    let y = point.y - size.height / 2
    offset = CGSize(width: x + (offset.width - x) * scale, height: y + (offset.height - y) * scale)
    zoom = next
  }
  private func orbit(_ delta: CGSize) {
    m.display.yaw = (startDisplay.yaw + delta.width * 0.65).truncatingRemainder(dividingBy: 360)
    m.display.pitch = max(-89, min(89, startDisplay.pitch - delta.height * 0.5))
  }
  private func drag(_ map: Mapping) -> some Gesture {
    DragGesture(minimumDistance: 0)
      .updating($dragging) { _, state, _ in state = true }
      .onChanged { e in
        guard pinching == nil else { return }
        if path.isEmpty {
          guard !m.tool.editing || p == .axial else { return }
          guard
            map.rect.contains(e.startLocation) || m.tool == .pan || m.tool == .window
              || p.projection
          else { return }
          if (m.tool.editing || m.tool == .probe) && (failed || shown != key || m.playing) {
            return
          }
          startZoom = zoom
          startOffset = offset
          lastOrbit = nil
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
          let now = ContinuousClock.now
          if let lastOrbit, now - lastOrbit < .milliseconds(80) { return }
          lastOrbit = now
          orbit(d)
        } else if m.tool == .locate {
          m.xyz = p.locate(pt, in: m.xyz, dims: s.dims)
        } else if s.stack && m.spherical && (m.tool == .brush || m.tool == .erase) {
          path = [pt]
        } else if path.count < 4096 && path.last != pt {
          path.append(pt)
        }
      }.onEnded { e in
        defer {
          path = []
          lastOrbit = nil
        }
        guard pinching == nil, !path.isEmpty else { return }
        if p.projection, lastOrbit != nil {
          orbit(e.translation)
          return
        }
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

extension Studio {
  func movePane(_ plane: Plane, by delta: Int) {
    guard layout == .grid, series?.stack == true, !loading,
      !tool.editing || plane == .axial
    else { return }
    playing = false
    active = plane
    if plane.projection {
      display.yaw = (display.yaw + Double(delta) * 15).truncatingRemainder(dividingBy: 360)
    } else {
      step(delta, plane: plane)
    }
  }
}
