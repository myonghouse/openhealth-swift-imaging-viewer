import SwiftUI
import ViewerKit

#if DEBUG
  import SceneKit
#endif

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
          if m.study == nil && !m.loading {
            m.open(history: CommandLine.arguments.contains("--history"))
          }
          #if DEBUG
            if CommandLine.arguments.contains("--preview") { await preview(m) }
          #endif
        }
    }.defaultSize(width: 1420, height: 885).windowToolbarStyle(.unifiedCompact)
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
          Button(tr("Contact sheet", "연속 단면")) {
            m.playing = false
            m.showLightbox.toggle()
          }.keyboardShortcut("g").disabled(m.study == nil)
          Button(tr("Focus images", "영상 집중")) { m.toggleFocus() }.keyboardShortcut(
            "f", modifiers: [.command, .shift])
          Button(tr("Reset", "초기화")) { m.reset() }.keyboardShortcut("0")
          Button(tr("Undo edit", "편집 취소")) { m.change { $0.undo() } }.keyboardShortcut(
            "z", modifiers: [.command, .option])
        }
      }
  }
  #if DEBUG
    func preview(_ m: Studio) async {
      for _ in 0..<220 where m.study == nil { try? await Task.sleep(for: .milliseconds(50)) }
      if CommandLine.arguments.contains("--history") { m.setLayout(.compare) }
      if CommandLine.arguments.contains("--lightbox") { m.showLightbox = true }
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
        let v = NSApp.windows.first(where: { $0.title == "OpenHealth Imaging" })?.contentView?
          .superview,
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
      if let study = m.study, let s = m.series {
        if !m.showLightbox {
          tools.padding(.horizontal, 10).padding(.vertical, 6)
        }
        HStack(spacing: 0) {
          if m.showLeft {
            Browser(m: m, study: study).frame(width: 186)
            Divider()
          }
          if m.showLightbox {
            Lightbox(m: m) { m.showLightbox = false }
          } else {
            VStack(spacing: 0) {
              StudyCanvas(m: m, study: study, s: s).id("\(study.id)-\(m.seriesIndex)").background(
                .black)
              bottom(s).controlChrome().padding(.horizontal, 9).padding(.vertical, 7)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
          }
          if m.showRight && !m.showLightbox {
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
    }.background(WorkspaceBackdrop())
      .toolbar {
        ToolbarItemGroup(placement: .navigation) {
          Button {
            m.showLeft.toggle()
          } label: {
            Label(tr("Series", "시리즈"), systemImage: "sidebar.left")
          }.help(tr("Show series", "시리즈 보기"))
          Button {
            m.importPanel()
          } label: {
            Label(tr("Open", "열기"), systemImage: "folder")
          }.help(tr("Open DICOM", "DICOM 열기"))
        }
        ToolbarItem(placement: .principal) {
          Picker(
            tr("Layout", "배치"), selection: Binding(get: { m.layout }, set: { m.setLayout($0) })
          ) {
            ForEach(Layout.allCases.filter(available), id: \.self) { l in Text(l.title).tag(l) }
          }.labelsHidden().pickerStyle(.segmented).fixedSize().disabled(m.showLightbox)
        }
        ToolbarItemGroup(placement: .primaryAction) {
          Button {
            m.playing = false
            m.showLightbox.toggle()
          } label: {
            Label(
              tr("Contact sheet", "연속 단면"),
              systemImage: m.showLightbox ? "square.grid.3x3.fill" : "square.grid.3x3")
          }.help(tr("Adjacent slices · ⌘G", "연속 단면 · ⌘G")).disabled(m.study == nil)
          Button {
            m.toggleFocus()
          } label: {
            Label(tr("Focus", "영상 집중"), systemImage: "viewfinder")
          }.help(tr("Focus images", "영상 집중")).disabled(m.showLightbox)
          exportMenu.disabled(m.showLightbox)
          Button {
            m.showRight.toggle()
          } label: {
            Label(tr("Inspector", "속성"), systemImage: "sidebar.right")
          }.help(tr("Inspector", "속성")).disabled(m.showLightbox)
        }
      }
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
          m.cineStep()
        }
      }
  }
  private func available(_ layout: Layout) -> Bool {
    guard let series = m.series else { return layout == .grid }
    if layout == .compare { return !m.comparisons.isEmpty }
    return layout == .single || series.stack
  }
  private var exportMenu: some View {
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
  }
  private func group(_ label: String, _ tools: [Tool]) -> some View {
    HStack(spacing: 2) {
      Text(label).font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.leading, 6)
      ForEach(tools, id: \.self) { t in
        icon(t.icon, t.title, on: m.tool == t) { m.choose(t) }.disabled(
          (t.editing && m.store == nil) || m.layout == .surface
            || (t == .probe && m.currentPlane.projection))
      }
    }.padding(3).controlChrome(radius: 16)
  }
  private var tools: some View {
    HStack(spacing: 9) {
      group(tr("View", "보기"), [.locate, .window, .pan, .zoom])
      group(tr("Measure", "측정"), [.probe, .line, .angle, .box])
      group(tr("Edit", "편집"), [.label, .freehand, .brush, .erase])
      HStack(spacing: 1) {
        icon("arrow.uturn.backward", tr("Undo", "실행 취소")) { m.change { $0.undo() } }.disabled(
          !m.canUndo)
        icon("arrow.uturn.forward", tr("Redo", "다시 실행")) { m.change { $0.redo() } }.disabled(
          !m.canRedo)
      }.padding(3).controlChrome(radius: 16)
      Spacer(minLength: 0)
      if m.sample { Text(tr("Synthetic", "합성")).font(.caption).foregroundStyle(.orange) }
      if let skipped = m.study?.catalog.skipped, skipped > 0 {
        Text(tr("Skipped", "건너뜀") + " \(skipped)").font(.caption).foregroundStyle(.orange)
      }
      if !m.dirty.isEmpty {
        Image(systemName: "circle.fill").font(.caption2).foregroundStyle(.orange).help(
          tr("Unsaved edits", "저장하지 않은 편집"))
      }
      ViewThatFits(in: .horizontal) {
        Text(m.tool.title).font(.callout.weight(.medium)).foregroundStyle(Color.accent).fixedSize()
        EmptyView()
      }
      if m.series?.stack == true {
        Button {
          m.inspector = 3
          m.showRight = true
        } label: {
          Label(tr("Find in 3D", "3D 탐색"), systemImage: "viewfinder.circle")
        }.buttonStyle(.bordered)
      }
      icon("plus", tr("Crosshair", "십자선"), on: m.crosshair) { m.crosshair.toggle() }
      icon("arrow.counterclockwise", tr("Reset view", "초기화")) { m.reset() }
    }.frame(height: 38)
  }
  private func icon(
    _ name: String, _ help: String, on: Bool = false, _ action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Image(systemName: name).font(.system(size: 15)).frame(width: 31, height: 30).background(
        on ? Color.accent.opacity(0.26) : .clear, in: Capsule())
    }.buttonStyle(.plain).foregroundStyle(on ? Color.accent : .primary).help(help)
      .accessibilityLabel(help).accessibilityAddTraits(on ? .isSelected : [])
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
          Text("ROI   μ \(fmt(roi.mean))   σ \(fmt(roi.sd))   n \(roi.count)").help(
            "Min \(fmt(roi.min)) · Max \(fmt(roi.max))")
        }
        Button("×") { m.invalidateProbe() }
      }
      if m.probe != nil {
        Spacer()
      } else if m.currentPlane.projection {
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
    }.padding(.horizontal, 13).font(.caption).frame(height: 40)
  }
}
