import SwiftUI
import UniformTypeIdentifiers
import ViewerKit

func tr(_ en: String, _ ko: String) -> String {
  Locale.preferredLanguages.first?.hasPrefix("ko") == true ? ko : en
}
enum Layout: String, CaseIterable {
  case grid, single, volume, mip, surface, compare
  var title: String {
    switch self {
    case .compare: return tr("Compare", "비교")
    case .grid: return "MPR"
    case .single: return tr("Slice", "단면")
    case .volume: return "3D"
    case .mip: return "MIP"
    case .surface: return tr("Surface", "표면")
    }
  }
  var icon: String {
    switch self {
    case .compare: return "rectangle.split.2x1"
    case .grid: return "square.grid.2x2"
    case .single: return "square"
    case .volume: return "cube.transparent"
    case .mip: return "square.3.layers.3d"
    case .surface: return "cube"
    }
  }
}
enum Tool: String, CaseIterable {
  case locate, window, pan, zoom, probe, line, angle, box, label, freehand, brush, erase
  var icon: String {
    [
      "scope", "circle.lefthalf.filled", "hand.raised", "magnifyingglass", "eyedropper", "ruler",
      "angle", "rectangle.dashed", "text.bubble", "pencil.tip", "paintbrush.pointed", "eraser",
    ][Self.allCases.firstIndex(of: self)!]
  }
  var title: String {
    [
      tr("Crosshair", "십자선"), tr("Window / level", "창 폭·중심"), tr("Pan", "이동"), tr("Zoom", "확대"),
      tr("Probe / circular ROI", "픽셀·원형 ROI"), tr("Length", "거리"),
      tr("Angle · click three points", "각도 · 세 점 클릭"), tr("Area", "면적"), tr("Text marker", "텍스트"),
      tr("Freehand", "자유 곡선"), tr("Mask brush", "마스크 브러시"), tr("Erase mask", "마스크 지우기"),
    ][Self.allCases.firstIndex(of: self)!]
  }
  var editing: Bool {
    AnnotationKind(rawValue: rawValue) != nil || self == .brush || self == .erase
  }
}
extension Plane {
  var title: String {
    switch self {
    case .axial: return tr("Axial", "축상")
    case .coronal: return tr("Coronal", "관상")
    case .sagittal: return tr("Sagittal", "시상")
    case .volume: return tr("Volume", "볼륨")
    case .mip: return "MIP"
    }
  }
  var tint: Color {
    switch self {
    case .axial: return .mint
    case .sagittal: return .orange
    case .coronal: return .cyan
    default: return .purple
    }
  }
}
extension EditPoint {
  var cg: CGPoint { CGPoint(x: x, y: y) }
  init(_ p: CGPoint) { self.init(x: p.x, y: p.y) }
}
extension Annotation {
  func caption(_ s: Series) -> String {
    if kind != .label && !label.isEmpty {
      var copy = self
      copy.label = ""
      return label + " · " + copy.caption(s)
    }
    let sp = s.calibrated ? s.spacing : nil
    let unit = sp == nil ? "px" : "mm"
    switch kind {
    case .label: return label
    case .box:
      return String(format: "%.1f %@²", Geometry.boxArea(points[0], points[1], spacing: sp), unit)
    case .angle:
      return Geometry.angle(points[0], points[1], points[2], spacing: sp).map {
        String(format: "%.1f°", $0)
      } ?? "—"
    default: return String(format: "%.1f %@", Geometry.pathLength(points, spacing: sp), unit)
    }
  }
}

@MainActor @Observable final class Studio {
  let finder = FinderState()
  var study: Study?
  var seriesIndex = 0
  var series: Series? { study?.catalog.series[seriesIndex] }
  var suggestedFolder: URL?
  var browseFolder = false
  var editKeys = false
  var fileTools = false
  var boundToChart = false
  var sample = false
  var loading = false
  var status = ""
  var message: String?
  var xyz = [0, 0, 0] { didSet { if oldValue != xyz { invalidateProbe() } } }
  var display = Display()
  var layout = Layout.grid
  var active = Plane.axial
  var tool = Tool.locate {
    didSet {
      invalidateProbe()
    }
  }
  var angles = [EditPoint]()
  var label = tr("Note", "메모")
  var radius = 6.0
  var atlas = false
  var movie: MovieSource?
  var pendingVideo: MovieSource?
  var spherical = false
  var sphereRadius = 5.0
  var stamping = false
  @ObservationIgnored var stampTask: Task<Void, Never>?
  var probe: Probe?
  var probePath: [CGPoint] = []
  var probePlane = Plane.axial
  var crosshair = true
  var playing = false
  var showLightbox = false
  var rendered: [Plane: Int] = [:]
  var comparisonPending = false
  var focusMode: Bool { !showLeft && !showRight }
  @ObservationIgnored private var priorPanes = (true, true)
  func toggleFocus() {
    if focusMode {
      (showLeft, showRight) = priorPanes
    } else {
      priorPanes = (showLeft, showRight)
      showLeft = false
      showRight = false
    }
  }
  func cineStep() {
    guard playing, !loading, !maskUnavailable, !showLightbox, !active.projection,
      !(layout == .compare && comparisonPending),
      rendered[active] == xyz[active.axes[2]]
    else { return }
    step(1, wrap: true)
  }
  var fps = 12.0
  var viewportReset = 0
  var revision = 0
  var maskVersion = 0
  var inspector = 0
  var showLeft = true
  var showRight = true
  var stores = [Int: EditStore]()
  var dirty = Set<Int>()
  var store: EditStore? { stores[seriesIndex] }
  var marks: [Annotation] {
    _ = revision
    return store?.document.annotations ?? []
  }
  var hasMask: Bool {
    _ = revision
    return store?.hasPaint == true
  }
  var mesh: Data?
  var maskPending = false
  var maskUnavailable: Bool { hasMask && series?.stack == true && !display.segment }
  func sliceMask(_ plane: Plane, _ index: Int) -> Data? {
    guard plane == .axial, series?.stack == false else { return nil }
    return store?.maskSlice(index)
  }
  var canUndo: Bool {
    _ = revision
    return store?.canUndo == true
  }
  var canRedo: Bool {
    _ = revision
    return store?.canRedo == true
  }
  var comparisons: [Int] {
    guard let study, let s = series, let id = s.subject else { return [] }
    return study.catalog.series.indices.filter { i in
      let other = study.catalog.series[i]
      return i != seriesIndex && other.subject == id && other.modality == s.modality && !other.video
    }
  }
  var currentPlane: Plane {
    switch layout {
    case .volume: return .volume
    case .mip: return .mip
    case .surface: return .volume
    default: return active
    }
  }
  @ObservationIgnored var opening: Task<Void, Never>?
  @ObservationIgnored var maskTask: Task<Void, Never>?
  @ObservationIgnored var probing: Task<Void, Never>?
  var openingID = UUID()
  #if os(iOS)
    var pendingDiscard: (() -> Void)?
    var mobileFiles = MobileFiles()
  #else
    func confirm(_ prompt: String) -> Bool {
      let a = NSAlert()
      a.messageText = prompt
      a.informativeText = tr(
        "Unsaved annotations and masks will be lost.", "저장하지 않은 주석과 마스크가 사라집니다.")
      a.addButton(withTitle: tr("Cancel", "취소"))
      a.addButton(withTitle: tr("Discard", "버리기"))
      return a.runModal() == .alertSecondButtonReturn
    }
    func importPanel() {
      guard !boundToChart else { return }
      let p = NSOpenPanel()
      p.canChooseDirectories = true
      p.canChooseFiles = true
      p.allowsMultipleSelection = true
      p.prompt = tr("Open DICOM", "DICOM 열기")
      if p.runModal() == .OK { open(p.urls) }
    }
  #endif
  func open(_ urls: [URL] = [], history: Bool = false, discardConfirmed: Bool = false) {
    guard !boundToChart else { return }
    #if os(iOS)
      if !dirty.isEmpty && !discardConfirmed {
        pendingDiscard = { [weak self] in self?.open(urls, history: history, discardConfirmed: true)
        }
        return
      }
    #else
      guard dirty.isEmpty || confirm(tr("Replace the study?", "영상을 교체할까요?")) else { return }
    #endif
    opening?.cancel()
    playing = false
    loading = true
    status = tr("Reading series…", "시리즈 읽는 중…")
    let ticket = UUID()
    openingID = ticket
    opening = Task {
      defer {
        if openingID == ticket {
          loading = false
          status = ""
          opening = nil
        }
      }
      do {
        let next: Study
        if urls.isEmpty {
          next = try await Study.samples(modalities: !history)
        } else {
          #if os(iOS)
            let grants = urls.filter { $0.startAccessingSecurityScopedResource() }
            defer { for url in grants { url.stopAccessingSecurityScopedResource() } }
          #endif
          next = try await Study.open(urls) { i, n in
            Task { @MainActor in
              guard self.loading, self.openingID == ticket else { return }
              self.status = "DICOM   \(i) / \(n)"
            }
          }
        }
        try Task.checkCancellation()
        guard let index = next.catalog.series.firstIndex(where: { !$0.video }) else {
          playing = false
          movie = MovieSource(study: next, index: 0)
          return
        }
        stores = [:]
        dirty = []
        clearSeriesState()
        message = nil
        seriesIndex = 0
        study = next
        sample = urls.isEmpty
        select(index)
      } catch is CancellationError {} catch {
        #if os(macOS)
          if !Task.isCancelled, case ViewerError.limit = error, urls.count == 1,
            (try? urls[0].resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
          {
            suggestedFolder = urls[0]
            browseFolder = true
            return
          }
        #endif
        if !Task.isCancelled {
          message = tr(
            "Unable to open this study. Check the file format, available memory and supported transfer syntaxes.",
            "영상을 열 수 없습니다. 파일 형식, 메모리와 지원되는 전송 구문을 확인하세요.")
        }
      }
    }
  }
  private func clearSeriesState() {
    rendered.removeAll()
    comparisonPending = false
    label = tr("Note", "메모")
  }
  func select(_ n: Int) {
    guard let study, study.catalog.series.indices.contains(n) else { return }
    let s = study.catalog.series[n]
    guard !s.video else {
      playing = false
      movie = MovieSource(study: study, index: n)
      return
    }
    if seriesIndex != n { clearSeriesState() }
    showLightbox = false
    seriesIndex = n
    if stores[n] == nil {
      stores[n] = try? EditStore(
        seriesUID: s.portable ? s.reference : study.id.uuidString + "-\(n)", dimensions: s.dims,
        spacing: s.calibrated ? s.spacing : nil)
    }
    finder.reset(s, sample: sample)
    fps = min(60, max(1, s.fps ?? 12))
    layout = s.stack ? .grid : .single
    reset()
    inspector = 0
  }
  func reset() {
    guard let s = series else { return }
    playing = false
    tool = .locate
    spherical = false
    active = .axial
    xyz = s.middle
    viewportReset += 1
    mesh = nil
    display = Display()
    display.center = s.window[0]
    display.width = s.window[1]
    if s.modality != "CT" {
      display.threshold = s.window[0]
      display.upper = max(s.window[0] + s.window[1] * 4, s.window[0] + 1)
    }
    crosshair = true
    refreshMask()
  }
  func setLayout(_ next: Layout) {
    invalidateProbe()
    playing = false
    if layout != next { rendered.removeAll() }
    showLightbox = false
    layout = next
    if next == .surface && inspector != 3 { inspector = 0 }
    if next == .single && active.projection { active = .axial }
    if next == .grid || next == .compare { active = .axial }
    tool = .locate
    mesh = nil
  }
  func choose(_ next: Tool) {
    if next == .probe {
      playing = false
      display.slab = 0
    }
    if next.editing {
      invalidateProbe()
      if layout != .grid && layout != .single { setLayout(.single) }
      active = .axial
      inspector = 1
      showRight = true
      playing = false
      display.slab = 0
    }
    tool = next
  }
  func goToSlice(_ number: Int) {
    let plane = currentPlane
    guard let series, !plane.projection, number > 0, number <= series.dims[plane.axes[2]] else {
      return
    }
    playing = false
    xyz[plane.axes[2]] = number - 1
  }
  func step(_ delta: Int, plane: Plane? = nil, wrap: Bool = false) {
    guard let s = series else { return }
    let p = plane ?? active
    guard !p.projection else { return }
    let axis = p.axes[2]
    let n = s.dims[axis]
    let v = xyz[axis] + (wrap ? delta % n : max(-n, min(n, delta)))
    xyz[axis] = wrap ? (v + n) % n : max(0, min(n - 1, v))
  }
  func invalidateProbe() {
    angles = []
    probe = nil
    probePath = []
    probing?.cancel()
    picking?.cancel()
  }
  @ObservationIgnored var picking: Task<Void, Never>?
  func pick(_ plane: Plane, u: Double, v: Double) {
    guard let study, plane.projection, !maskUnavailable else { return }
    let n = seriesIndex
    let d = display
    let version = maskVersion
    let source = layout
    let mask = display.segment ? store?.maskSnapshot() : nil
    picking?.cancel()
    picking = Task {
      do {
        let point = try await study.pick(n, plane: plane, u: u, v: v, display: d, mask: mask)
        guard !Task.isCancelled, self.study?.id == study.id, seriesIndex == n, d == display,
          version == maskVersion, source == layout
        else { return }
        if let point {
          finder.selected = nil
          center(point, jump: true)
        }
      } catch {
        if !Task.isCancelled { message = tr("Could not locate the voxel.", "위치를 찾을 수 없습니다.") }
      }
    }
  }
  func read(_ points: [CGPoint], plane: Plane) {
    invalidateProbe()
    guard let study, !plane.projection, !points.isEmpty, display.slab == 0 else { return }
    playing = false
    let n = seriesIndex
    let index = xyz[plane.axes[2]]
    probe = nil
    probePath = points
    probePlane = plane
    probing = Task {
      let r = try? await study.probe(n, plane: plane, index: index, points: points)
      guard !Task.isCancelled, self.study?.id == study.id, seriesIndex == n,
        xyz[plane.axes[2]] == index, probePlane == plane, tool == .probe
      else { return }
      probe = r
    }
  }
  func change(_ edit: (EditStore) throws -> Void) {
    guard let store else { return }
    do {
      let before = store.revision
      let previousMask = store.maskRevision
      try edit(store)
      guard before != store.revision else { return }
      dirty.insert(seriesIndex)
      revision += 1
      if previousMask != store.maskRevision { refreshMask() }
    } catch {
      message = tr("Edit rejected. Check coordinates and size.", "좌표나 크기를 확인하세요. 편집을 적용하지 못했습니다.")
    }
  }
  func refreshMask() {
    maskTask?.cancel()
    let previous = maskTask
    let n = seriesIndex
    let version = maskVersion + 1
    maskVersion = version
    display.segment = false
    mesh = nil
    maskPending = false
    guard let study, let store, let s = series else { return }
    let needsMask = s.stack && store.hasPaint
    maskPending = needsMask
    maskTask = Task {
      defer { if maskVersion == version { maskPending = false } }
      await previous?.value
      guard !Task.isCancelled else { return }
      do {
        // The native engine shares a volume budget between all loaded series.
        // Keep only the active reconstruction. Other edits remain sparse.
        if uploadedMask?.study != study.id { uploadedMask = nil }
        if let old = uploadedMask, old.n != n || !needsMask {
          try await study.clearMask(old.n)
          uploadedMask = nil
        }
        guard needsMask else { return }
        try await Task.sleep(for: .milliseconds(45))
        let revision = store.maskRevision
        let baseline = uploadedMask?.revision
        if baseline != revision {
          if let z = store.changedMaskSlice(since: baseline) {
            let bytes = store.maskSlice(z) ?? Data(count: s.dims[0] * s.dims[1])
            try await study.replaceAxialMask(bytes, series: n, index: z)
          } else {
            let snapshot = store.maskSnapshot()
            let bytes = await Task.detached(priority: .userInitiated) { snapshot.packed() }.value
            try Task.checkCancellation()
            try await study.mask(bytes, series: n)
          }
          // Even a cancelled write may have completed. The next task waits for this baseline.
          uploadedMask = (study.id, n, revision)
        }
        try Task.checkCancellation()
        guard self.study?.id == study.id, seriesIndex == n, maskVersion == version else { return }
        display.segment = true
      } catch {
        if !Task.isCancelled { message = tr("Mask could not be displayed.", "마스크를 표시할 수 없습니다.") }
      }
    }
  }
  @ObservationIgnored private var uploadedMask: (study: UUID, n: Int, revision: Int)?
  func stamp(_ center: GridPoint) {
    guard let study, let store, series?.stack == true, !maskUnavailable, !maskPending, !stamping,
      !loading, !playing, tool == .brush || tool == .erase
    else { return }
    let n = seriesIndex
    let rev = store.revision
    let erase = tool == .erase
    let r = sphereRadius
    let snapshot = store.maskSnapshot()
    stamping = true
    stampTask = Task {
      defer { stamping = false }
      do {
        guard
          let stroke = try await study.sphere(
            n, center: center, radiusMM: r, erase: erase, snapshot: snapshot)
        else { return }
        try Task.checkCancellation()
        guard self.study?.id == study.id, seriesIndex == n, self.store === store,
          store.revision == rev, !loading
        else { return }
        change { try $0.paint(stroke) }
      } catch {
        if !Task.isCancelled {
          message = tr("Cannot apply 3D brush. Check radius and mask.", "3D 브러시 반경과 마스크를 확인하세요.")
        }
      }
    }
  }
  func edit(_ path: [CGPoint]) {
    guard let z = xyz.last, let first = path.first, let last = path.last else { return }
    var pts = path.map(EditPoint.init)
    if tool == .brush || tool == .erase {
      if spherical && series?.stack == true {
        stamp(GridPoint(Int(last.x.rounded()), Int(last.y.rounded()), z))
        return
      }
      change {
        try $0.paint(BrushStroke(slice: z, points: pts, radius: radius, erase: tool == .erase))
      }
      return
    }
    guard let kind = AnnotationKind(rawValue: tool.rawValue) else { return }
    switch kind {
    case .angle:
      angles.append(EditPoint(last))
      guard angles.count == 3 else { return }
      pts = angles
      angles = []
    case .label: pts = [EditPoint(last)]
    case .line, .box:
      guard first != last else { return }
      pts = [EditPoint(first), EditPoint(last)]
    case .freehand: guard pts.count >= 2 else { return }
    }
    change {
      try $0.add(Annotation(kind: kind, slice: z, points: pts, label: kind == .label ? label : ""))
    }
  }
}
