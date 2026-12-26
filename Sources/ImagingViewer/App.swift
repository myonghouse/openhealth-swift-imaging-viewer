import SwiftUI
import ViewerKit

#if DEBUG
  import SceneKit
#endif

extension Color {
  static let panel = Color(red: 0.079, green: 0.094, blue: 0.117)
  static let bar = Color(red: 0.112, green: 0.132, blue: 0.162)
  static let accent = Color(red: 0.26, green: 0.83, blue: 0.86)
}
@MainActor final class Delegate: NSObject, NSApplicationDelegate {
  let model = Studio()
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if model.dirty.isEmpty || model.confirm(tr("Quit Imaging Viewer?", "영상 뷰어를 종료할까요?")) {
      return .terminateNow
    }
    sender.windows.first?.makeKeyAndOrderFront(nil)
    return .terminateCancel
  }
  func application(_ application: NSApplication, open urls: [URL]) { model.open(urls) }
}

@main @MainActor struct ImagingApp: App {
  @NSApplicationDelegateAdaptor(Delegate.self) var delegate
  var body: some Scene {
    let m = delegate.model
    Window("OpenHealth Imaging", id: "viewer") {
      Workspace(m: m).frame(minWidth: 1050, minHeight: 685)
        .preferredColorScheme(.dark).tint(Color.accent)
        .task {
          if m.study == nil && !m.loading { m.open() }
          #if DEBUG
            if CommandLine.arguments.contains("--preview") { await preview(m) }
          #endif
        }
    }.defaultSize(width: 1420, height: 885)
      .commands {
        CommandGroup(replacing: .newItem) {
          Button(tr("Open DICOM…", "DICOM 열기…")) { m.importPanel() }.keyboardShortcut("o")
          Button(tr("Sample series", "샘플 시리즈")) { m.open() }
          Button(tr("Follow-up sample", "추적 검사 샘플")) { m.open(history: true) }
        }
        CommandGroup(replacing: .saveItem) {
          Button(tr("Save edits…", "편집 저장…")) { m.saveNotes() }.keyboardShortcut("s").disabled(
            m.series?.portable != true)
          Button(tr("Load edits…", "편집 열기…")) { m.importNotes() }.disabled(
            m.series?.portable != true)
        }
        CommandMenu(tr("Viewer", "뷰어")) {
          Button(tr("Previous slice", "이전 단면")) { m.step(-1) }.keyboardShortcut(
            .leftArrow, modifiers: [])
          Button(tr("Next slice", "다음 단면")) { m.step(1) }.keyboardShortcut(
            .rightArrow, modifiers: [])
          Button(tr("Reset", "초기화")) { m.reset() }.keyboardShortcut("0")
          Button(tr("Undo edit", "편집 취소")) { m.change { $0.undo() } }.keyboardShortcut(
            "z", modifiers: [.command, .option])
        }
      }
  }
  #if DEBUG
    func preview(_ m: Studio) async {
      for _ in 0..<220 where m.study == nil { try? await Task.sleep(for: .milliseconds(50)) }
      if CommandLine.arguments.contains("--find") {
        if CommandLine.arguments.contains("--mra") { m.select(3) }
        m.finder.search(in: m)
        for _ in 0..<420 where m.finder.busy { try? await Task.sleep(for: .milliseconds(50)) }
        let rounded = CommandLine.arguments.contains("--rounded")
        if let item = m.finder.report?.items.first(where: {
          $0.shape == (rounded ? .rounded : .tubular)
        }) {
          m.inspect(item)
          if CommandLine.arguments.contains("--slices") { m.center(item.anchor, jump: true) }
        } else {
          exit(7)
        }
      }
      if CommandLine.arguments.contains("--surface") { m.setLayout(.surface) }
      if CommandLine.arguments.contains("--edit") {
        m.choose(.line)
        m.edit([CGPoint(x: 60, y: 75), CGPoint(x: 83, y: 95)])
        m.choose(.brush)
        m.edit([CGPoint(x: 130, y: 68), CGPoint(x: 150, y: 90)])
      }
      try? await Task.sleep(for: .seconds(2))
      guard m.sample,
        let v = NSApp.windows.first(where: { $0.title == "OpenHealth Imaging" })?.contentView,
        let b = v.bitmapImageRepForCachingDisplay(in: v.bounds)
      else { exit(2) }
      if m.layout == .surface {
        func scene(_ a: NSView) -> SCNView? {
          if let scn = a as? SCNView { return scn }
          for child in a.subviews { if let r = scene(child) { return r } }
          return nil
        }
        guard let image = scene(v)?.snapshot(), let data = image.tiffRepresentation,
          let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
        else { exit(5) }
        do { try png.write(to: URL(fileURLWithPath: "preview.png"), options: .atomic) } catch {
          exit(6)
        }
        exit(0)
      }
      v.cacheDisplay(in: v.bounds, to: b)
      guard let png = b.representation(using: .png, properties: [:]) else { exit(3) }
      do { try png.write(to: URL(fileURLWithPath: "preview.png"), options: .atomic) } catch {
        exit(4)
      }
      exit(0)
    }
  #endif
}

struct Workspace: View {
  @Bindable var m: Studio

  var body: some View {
    VStack(spacing: 0) {
      header
      Divider()
      if let study = m.study, let s = m.series {
        tools
        Divider()
        HStack(spacing: 0) {
          if m.showLeft {
            Browser(m: m, study: study).frame(width: 186)
            Divider()
          }
          VStack(spacing: 0) {
            canvas(study, s).id("\(study.id)-\(m.seriesIndex)").background(.black)
            bottom(s)
          }.frame(maxWidth: .infinity, maxHeight: .infinity)
          if m.showRight {
            Divider()
            Inspector(m: m, s: s).frame(width: 266)
          }
        }
      } else {
        Spacer()
        if !m.loading {
          Button(tr("Open DICOM", "DICOM 열기")) { m.importPanel() }.buttonStyle(.borderedProminent)
        }
        Spacer()
      }
    }.background(Color.panel)
      .disabled(m.loading)
      .overlay {
        if m.loading {
          ZStack {
            Color.black.opacity(0.65)
            VStack(spacing: 14) {
              ProgressView()
              Text(m.status)
              Button(tr("Cancel", "취소")) { m.opening?.cancel() }
            }.padding(28).background(Color.panel, in: RoundedRectangle(cornerRadius: 14))
          }
        }
      }
      .alert(
        tr("Imaging Viewer", "영상 뷰어"),
        isPresented: Binding(get: { m.message != nil }, set: { if !$0 { m.message = nil } })
      ) {
        Button("OK") { m.message = nil }
      } message: {
        Text(m.message ?? "")
      }
      .dropDestination(for: URL.self) { urls, _ in
        guard !urls.isEmpty else { return false }
        m.open(urls)
        return true
      }

      .task(id: "\(m.playing)-\(m.fps)") {
        while m.playing && !Task.isCancelled {
          do { try await Task.sleep(for: .seconds(1 / max(m.fps, 1))) } catch { return }
          m.step(1, wrap: true)
        }
      }
  }
  private var header: some View {
    HStack(spacing: 14) {
      Image(systemName: "square.stack.3d.up.fill").foregroundStyle(Color.accent).font(
        .system(size: 21))
      Text("OpenHealth").font(.system(size: 17, weight: .semibold, design: .rounded))
      Text("IMAGING").font(.system(size: 10, weight: .bold)).tracking(1.7).foregroundStyle(
        Color.accent)
      Divider().frame(height: 20)
      Button {
        m.importPanel()
      } label: {
        Label(tr("Open", "열기"), systemImage: "folder")
      }.controlSize(.large)
      if m.sample { Text(tr("Synthetic data", "합성 데이터")).foregroundStyle(.orange).font(.caption) }
      if let n = m.study?.catalog.skipped, n > 0 {
        Text(tr("Skipped", "건너뜀") + " \(n)").foregroundStyle(.orange)
      }
      Spacer()
      ForEach(Layout.allCases, id: \.self) { l in
        Button {
          m.setLayout(l)
        } label: {
          Label(l.title, systemImage: l.icon).padding(.horizontal, 8).frame(height: 28).background(
            m.layout == l ? Color.accent.opacity(0.14) : .clear,
            in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain).foregroundStyle(m.layout == l ? Color.accent : .primary).disabled(
          l == .compare
            ? m.comparisons.isEmpty : (m.series == nil || (l != .single && m.series?.stack != true))
        )
      }
      Spacer()
      Menu {
        Button(tr("Save edits…", "편집 저장…")) { m.saveNotes() }.disabled(m.series?.portable != true)
        Button(tr("Load edits…", "편집 열기…")) { m.importNotes() }.disabled(m.series?.portable != true)
        Divider()
        Button("PNG…") { m.export("png") }.disabled(m.layout == .surface)
        Button("DICOM Secondary Capture…") { m.export("dcm") }.disabled(m.layout == .surface)
        Button("STL…") { m.export("stl") }.disabled(m.mesh == nil)
      } label: {
        Label(tr("Export", "내보내기"), systemImage: "square.and.arrow.up")
      }.fixedSize().disabled(m.study == nil)
    }.padding(.horizontal, 15).frame(height: 52).background(Color.panel)
  }
  private var tools: some View {
    HStack(spacing: 7) {
      icon("sidebar.left", tr("Series", "시리즈"), on: m.showLeft) { m.showLeft.toggle() }
      Divider().frame(height: 19)
      ForEach(Tool.allCases, id: \.self) { t in
        if t == .line || t == .brush { Divider().frame(height: 19) }
        icon(t.icon, t.title, on: m.tool == t) { m.choose(t) }.disabled(
          (t.editing && m.store == nil) || m.layout == .surface
            || (t == .probe && m.currentPlane.projection))
      }
      Divider().frame(height: 19)
      icon("arrow.uturn.backward", tr("Undo", "실행 취소")) { m.change { $0.undo() } }
        .disabled(!m.canUndo)
      icon("arrow.uturn.forward", tr("Redo", "다시 실행")) { m.change { $0.redo() } }
        .disabled(!m.canRedo)
      Spacer()
      if m.series?.stack == true {
        Button {
          m.inspector = 3
          m.showRight = true
        } label: {
          Label(tr("Find in 3D", "3D 탐색"), systemImage: "viewfinder.circle")
        }.controlSize(.small)
      }
      if m.dirty.count > 0 {
        Text("● \(m.dirty.count) " + tr("unsaved", "미저장")).font(.caption).foregroundStyle(.orange)
      }
      Text(m.tool.title).font(.caption).lineLimit(1).foregroundStyle(.secondary)
      icon("plus", tr("Crosshair", "십자선"), on: m.crosshair) { m.crosshair.toggle() }
      icon("arrow.counterclockwise", tr("Reset view", "보기 초기화")) { m.reset() }
      icon("sidebar.right", tr("Inspector", "속성"), on: m.showRight) { m.showRight.toggle() }
    }.padding(.horizontal, 11).frame(height: 43).background(Color.bar)
  }
  private func icon(
    _ name: String, _ help: String, on: Bool = false, _ action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Image(systemName: name).font(.system(size: 15)).frame(width: 31, height: 29).background(
        on ? Color.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 6))
    }.buttonStyle(.plain).foregroundStyle(on ? Color.accent : .primary).help(help)
      .accessibilityLabel(help)
  }
  @ViewBuilder private func canvas(_ study: Study, _ s: Series) -> some View {
    switch m.layout {
    case .compare:
      HStack(spacing: 2) {
        VStack {
          Text("#\(m.seriesIndex+1)   \(s.date ?? "")   \(s.label)").padding(12)
          Viewport(m: m, study: study, s: s, p: .axial)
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
  private func bottom(_ s: Series) -> some View {
    let p = m.active.projection ? Plane.axial : m.active
    let a = p.axes[2]
    let count = s.dims[a]
    return HStack(spacing: 10) {
      if m.maskUnavailable {
        Text(
          m.maskPending ? tr("Updating mask…", "마스크 갱신 중…") : tr("Mask unavailable", "마스크 표시 불가")
        ).foregroundStyle(.orange)
      }
      if let probe = m.probe {
        Text("\(fmt(probe.value)) \(s.unit ?? "")").foregroundStyle(.yellow)
        if let roi = probe.roi {
          Text("ROI   μ \(fmt(roi.mean))   σ \(fmt(roi.sd))   n \(roi.count)")
        }
        Button("×") { m.invalidateProbe() }
      }
      if m.currentPlane.projection {
        Spacer()
        Text(tr("Click for MPR · drag to rotate", "클릭하여 단면 이동 · 드래그로 회전")).foregroundStyle(
          .secondary)
        Spacer()
      } else {
        icon(m.playing ? "pause.fill" : "play.fill", "Cine") { m.playing.toggle() }.disabled(
          count < 2 || m.tool.editing || m.tool == .probe)
        Picker("", selection: $m.fps) {
          ForEach(Array(Set([5.0, 12, 24, 30, m.fps])).sorted(), id: \.self) { v in
            Text("\(fmt(v)) fps").tag(v)
          }
        }.labelsHidden().frame(width: 92)
        Text(p.title).foregroundStyle(p.tint)
        Slider(
          value: Binding(get: { Double(m.xyz[a]) }, set: { m.xyz[a] = Int($0.rounded()) }),
          in: 0...Double(max(1, count - 1))
        ).disabled(count < 2)
        Text("\(m.xyz[a]+1) / \(count)").monospacedDigit()
      }
    }.padding(.horizontal, 13).font(.caption).frame(height: 44).background(Color.panel)
  }
}
