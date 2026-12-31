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

@MainActor public struct ImagingApp: App {
  public init() {}
  @NSApplicationDelegateAdaptor(Delegate.self) var delegate
  public var body: some Scene {
    let m = delegate.model
    Window("OpenHealth Imaging", id: "viewer") {
      Workspace(m: m).frame(minWidth: 1050, minHeight: 685)
        .task {
          if m.study == nil && !m.loading {
            m.open(history: CommandLine.arguments.contains("--history"))
          }
          #if DEBUG
            if CommandLine.arguments.contains("--preview") { await preview(m) }
          #endif
        }
    }.defaultSize(width: 1420, height: 885).windowToolbarStyle(.unified)
      .commands {
        CommandGroup(replacing: .newItem) {
          Button(tr("Open DICOM…", "DICOM 열기…")) { m.importPanel() }.keyboardShortcut("o")
          Button(tr("Add prior study…", "이전 검사 추가…")) { m.importHistory() }.disabled(
            m.sample || m.study == nil || m.loading)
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
          Button(tr("Anatomy atlas…", "해부 도감…")) { m.atlas = true }
          Button(tr("Viewer shortcuts…", "뷰어 단축키…")) { m.editKeys = true }
          Button(tr("DICOM file tools…", "DICOM 파일 도구…")) { m.fileTools = true }
          Button(tr("Browse folder…", "폴더 탐색…")) { m.browseFolder = true }.disabled(m.loading)
          Menu(tr("Layout", "배치")) {
            ForEach(Layout.allCases.indices, id: \.self) { i in
              let layout = Layout.allCases[i]
              Button {
                if m.layout != layout { m.setLayout(layout) }
              } label: {
                Label(layout.title, systemImage: m.layout == layout ? "checkmark" : layout.icon)
              }.keyboardShortcut(
                KeyEquivalent(Character(String(i + 1))), modifiers: [.command, .option]
              )
              .disabled(!m.offers(layout) || m.study == nil || m.showLightbox || m.loading)
            }
          }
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
      if CommandLine.arguments.contains("--wide") {
        NSApp.windows.first(where: { $0.title == "OpenHealth Imaging" })?
          .setContentSize(NSSize(width: 1420, height: 840))
      } else if CommandLine.arguments.contains("--narrow") {
        NSApp.windows.first(where: { $0.title == "OpenHealth Imaging" })?
          .setContentSize(NSSize(width: 1050, height: 685))
      }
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
      if m.sample && CommandLine.arguments.contains("--analysis") {
        m.inspector = 4
        m.display.mesh = true
        m.display.size = 256
      }
      if CommandLine.arguments.contains("--surface") { m.setLayout(.surface) }
      if CommandLine.arguments.contains("--edit") {
        m.choose(.line)
        m.edit([CGPoint(x: 60, y: 75), CGPoint(x: 83, y: 95)])
        m.choose(.brush)
        m.edit([CGPoint(x: 130, y: 68), CGPoint(x: 150, y: 90)])
      }
      if CommandLine.arguments.contains("--slow-preview"), m.layout == .grid, !m.showLightbox {
        let deadline = ContinuousClock.now.advanced(by: .seconds(240))
        while m.rendered[.volume] == nil && ContinuousClock.now < deadline {
          guard m.sample, !Task.isCancelled else { exit(2) }
          try? await Task.sleep(for: .milliseconds(250))
        }
        guard m.rendered[.volume] != nil else { exit(8) }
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

extension Studio {
  func offers(_ layout: Layout) -> Bool {
    guard let series else { return layout == .grid }
    if layout == .compare { return !comparisons.isEmpty }
    return layout == .single || series.stack
  }
}
struct Workspace: View {
  @Environment(\.scenePhase) private var scenePhase
  @Bindable var m: Studio

  var body: some View {
    NavigationSplitView(
      columnVisibility: Binding(
        get: { m.showLeft ? .all : .detailOnly },
        set: { m.showLeft = $0 != .detailOnly })
    ) {
      if let study = m.study {
        MacLibrary(m: m, study: study)
          .navigationSplitViewColumnWidth(min: 206, ideal: 242, max: 340)
      }
    } detail: {
      Group {
        if let study = m.study, let s = m.series {
          if m.showLightbox {
            Lightbox(m: m) { m.showLightbox = false }
          } else {
            VStack(spacing: 0) {
              HStack(spacing: 0) {
                if !m.focusMode && m.layout != .surface {
                  MacPalette(m: m).environment(\.colorScheme, .dark)
                }
                StudyCanvas(m: m, study: study, s: s)
                  .id("\(study.id)-\(m.seriesIndex)")
                  .background(.black)
              }
              bottom(s)
                .padding(.vertical, 5)
                .background(.bar)
            }
            .background(Color(white: 0.055))
          }
        } else {
          if !m.loading {
            StudyWelcome(
              actions: {
                Button(tr("Open DICOM…", "DICOM 열기…")) { m.importPanel() }
              }, sample: { m.open() })
          }
        }
      }
      .inspector(
        isPresented: Binding(
          get: { m.showRight && !m.showLightbox },
          set: { m.showRight = $0 })
      ) {
        if let s = m.series {
          Inspector(m: m, s: s)
            .inspectorColumnWidth(min: 272, ideal: 300, max: 380)
        }
      }
    }
    .background { ViewerKeys(m: m) }
    .sheet(isPresented: $m.atlas) { AtlasPanel() }
    .sheet(item: $m.movie) { MovieLibrary(source: $0) }
    .sheet(isPresented: $m.fileTools) { FileTools(m: m) }
    .sheet(isPresented: $m.editKeys) { ViewerKeys(m: m, editing: true) }
    .sheet(isPresented: $m.browseFolder) { FolderBrowser(m: m) }
    .toolbar {
      ToolbarItemGroup(placement: .navigation) {
        Button {
          m.importPanel()
        } label: {
          Label(tr("Open", "열기"), systemImage: "folder")
        }.help(tr("Open DICOM", "DICOM 열기")).disabled(m.boundToChart)
      }
      ToolbarItem(placement: .navigation) {
        if !m.boundToChart {
          Button {
            m.browseFolder = true
          } label: {
            Label(tr("Browse folder", "폴더 탐색"), systemImage: "folder.badge.gearshape")
          }
        }
      }
      ToolbarItem(placement: .navigation) {
        Button {
          m.atlas = true
        } label: {
          Label(tr("Anatomy atlas", "해부 도감"), systemImage: "figure.stand")
        }.help(tr("Anatomy atlas", "해부 도감"))
      }
      ToolbarItem(placement: .principal) {
        Picker(
          tr("Layout", "배치"),
          selection: Binding(
            get: { m.layout },
            set: { if m.layout != $0 { m.setLayout($0) } }
          )
        ) {
          ForEach(Layout.allCases.filter(m.offers), id: \.self) { layout in
            Text(layout.title).tag(layout)
          }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .disabled(m.showLightbox || m.study == nil)
      }.viewerPriority(true)
      ToolbarItemGroup(placement: .primaryAction) {
        Menu {
          tools
        } label: {
          Label(m.tool.title, systemImage: m.focusMode ? m.tool.icon : "ellipsis.circle")
        }.help(tr("Tools", "도구") + " · " + m.tool.title).disabled(m.study == nil || m.showLightbox)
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
          Label(
            tr("Focus", "영상 집중"),
            systemImage: m.focusMode ? "rectangle.compress.vertical" : "viewfinder")
        }.help(tr("Focus images", "영상 집중")).disabled(m.showLightbox)
      }
      if #available(macOS 26, *) {
        ToolbarSpacer(.fixed, placement: .primaryAction)
      }
      ToolbarItem(placement: .primaryAction) {
        exportMenu.disabled(m.showLightbox)
      }.viewerPriority(false)
      ToolbarItem(placement: .primaryAction) {
        Button {
          m.showRight.toggle()
        } label: {
          Label(tr("Inspector", "속성"), systemImage: "sidebar.right")
        }.help(tr("Inspector", "속성")).disabled(m.showLightbox)
      }.viewerPriority(true)
    }
    .disabled(m.loading)
    .overlay {
      if m.loading {
        StudyProgress(status: m.status) { m.opening?.cancel() }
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
      guard !m.boundToChart, !urls.isEmpty else { return false }
      m.open(urls)
      return true
    }

    .onChange(of: scenePhase) { _, phase in
      if phase == .background { m.playing = false }
    }
    .task(id: "\(m.playing)-\(m.fps)") {
      while m.playing && !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(1 / max(m.fps, 1))) } catch { return }
        m.cineStep()
      }
    }
  }
  var exportMenu: some View {
    Menu {
      Button(tr("Save edits…", "편집 저장…")) { m.saveNotes() }.disabled(m.series?.portable != true)
      Button(tr("Load edits…", "편집 열기…")) { m.importNotes() }.disabled(m.series?.portable != true)
      Divider()
      if !m.boundToChart { Button(tr("DICOM file tools…", "DICOM 파일 도구…")) { m.fileTools = true } }
      Menu(tr("Axial source pixels", "축상 원본 픽셀") + " #\(m.xyz[2]+1)") {
        if m.series?.color != true {
          Button("PGM · 8-bit…") { m.export("pgm") }
          Button("TXT · " + tr("Values", "픽셀 값") + "…") { m.export("txt") }
        }
        Button(m.series?.color == true ? "RAW · RGB8…" : "RAW · Float32 LE…") { m.export("raw") }
      }
      Button("PNG…") { m.export("png") }.disabled(m.layout == .surface)
      Button("DICOM Secondary Capture…") { m.export("dcm") }.disabled(m.layout == .surface)
      Button("STL…") { m.export("stl") }.disabled(m.mesh == nil)
    } label: {
      Label(tr("Export", "내보내기"), systemImage: "square.and.arrow.up")
    }.fixedSize().disabled(m.study == nil)
  }
  private var tools: some View {
    Group {
      Button(tr("Viewer shortcuts…", "뷰어 단축키…")) { m.editKeys = true }
      Button(tr("Analyze", "분석")) {
        m.inspector = 4
        m.showRight = true
      }
      Section(tr("Navigate", "탐색")) { toolItems([.locate, .window, .pan, .zoom]) }
      Section(tr("Measure", "측정")) { toolItems([.probe, .line, .angle, .box]) }
      Section(tr("Annotate", "주석")) { toolItems([.label, .freehand, .brush, .erase]) }
      Divider()
      Button(tr("Undo", "실행 취소")) { m.change { $0.undo() } }.disabled(!m.canUndo)
      Button(tr("Redo", "다시 실행")) { m.change { $0.redo() } }.disabled(!m.canRedo)
      Toggle(tr("Crosshair", "십자선"), isOn: $m.crosshair)
      Button(tr("Reset view", "초기화")) { m.reset() }
      if m.series?.stack == true {
        Button(tr("Find in 3D", "3D 탐색")) {
          m.inspector = 3
          m.showRight = true
        }
      }
      if m.sample { Text(tr("Synthetic", "합성")) }
      if let skipped = m.study?.catalog.skipped, skipped > 0 {
        Text(tr("Skipped", "건너뜀") + " \(skipped)")
      }
      if !m.dirty.isEmpty { Text(tr("Unsaved edits", "저장하지 않은 편집")) }
    }
  }
  private func toolItems(_ items: [Tool]) -> some View {
    ForEach(items, id: \.self) { t in
      Toggle(
        isOn: Binding(get: { m.tool == t }, set: { if $0 { m.choose(t) } })
      ) {
        Label(t.title, systemImage: t.icon)
      }.disabled(m.toolUnavailable(t))
    }
  }
  private func bottom(_ s: Series) -> some View {
    return HStack(spacing: 10) {
      if m.focusMode && m.layout != .surface {
        Label(m.tool.title, systemImage: m.tool.icon)
          .foregroundStyle(m.tool.editing ? Color.orange : Color.primary).lineLimit(1)
      }
      if m.sample {
        Label(tr("Synthetic", "합성"), systemImage: "testtube.2")
          .font(.caption.weight(.medium)).foregroundStyle(.orange).fixedSize()
      }
      if let skipped = m.study?.catalog.skipped, skipped > 0 {
        Text(tr("Skipped", "건너뜀") + " \(skipped)").foregroundStyle(.orange)
      }
      if !m.dirty.isEmpty {
        Image(systemName: "circle.fill").foregroundStyle(.orange)
          .accessibilityLabel(tr("Unsaved edits", "저장하지 않은 편집"))
          .help(tr("Unsaved edits", "저장하지 않은 편집"))
      }
      if m.maskUnavailable {
        Text(
          m.maskPending ? tr("Updating mask…", "마스크 갱신 중…") : tr("Mask unavailable", "마스크 표시 불가")
        ).foregroundStyle(.orange)
      }
      if let probe = m.probe {
        ProbeDetails(m: m, probe: probe, unit: s.unit ?? "")
        Spacer()
      } else if m.layout == .surface {
        Spacer()
        Text(tr("Surface", "표면")).foregroundStyle(.secondary)
        Spacer()
      } else if m.currentPlane.projection {
        Spacer()
        Text(tr("Click for MPR · drag to rotate", "클릭하여 단면 이동 · 드래그로 회전")).foregroundStyle(
          .secondary)
        Spacer()
      } else {
        SliceControls(m: m, s: s)
      }
    }.padding(.horizontal, 13).font(.callout).frame(minHeight: 44)
  }
}

private struct MacLibrary: View {
  @Bindable var m: Studio
  let study: Study
  @State private var search = ""
  private var matches: [Int] {
    study.catalog.series.indices.filter { index in
      let s = study.catalog.series[index]
      return search.isEmpty
        || "\(s.modality) \(m.seriesTitle(index))".localizedCaseInsensitiveContains(search)
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .firstTextBaseline) {
        Text(tr("Series", "시리즈")).font(.title2.bold())
        Spacer()
        Text(study.catalog.series.count.formatted()).font(.caption.bold()).monospacedDigit()
          .padding(.horizontal, 7).padding(.vertical, 3).background(.quaternary, in: Capsule())
      }.padding(.horizontal, 18).padding(.top, 14)
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField(tr("Filter series", "시리즈 필터"), text: $search).textFieldStyle(.plain)
        if !search.isEmpty {
          Button {
            search = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
          }
          .buttonStyle(.plain).accessibilityLabel(tr("Clear", "지우기"))
        }
      }.padding(8).background(.quaternary, in: Capsule()).padding(12)
      ScrollViewReader { scroll in
        let results = matches
        List {
          ForEach(results, id: \.self) { i in
            let s = study.catalog.series[i]
            Button {
              if i != m.seriesIndex { m.select(i) }
            } label: {
              HStack(spacing: 10) {
                Thumbnail(study: study, s: s, n: i).frame(width: 60, height: 60)
                VStack(alignment: .leading, spacing: 4) {
                  HStack {
                    Text(s.modality).font(.caption.bold()).foregroundStyle(.primary)
                      .padding(.horizontal, 6).padding(.vertical, 2)
                      .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
                    if m.dirty.contains(i) {
                      Image(systemName: "pencil.circle.fill").foregroundStyle(.orange)
                        .accessibilityLabel(tr("Unsaved edits", "저장하지 않은 편집"))
                    }
                  }
                  Text(m.seriesTitle(i)).font(.body.weight(.medium)).lineLimit(2)
                  Text(s.dims[2].formatted() + tr(s.dims[2] == 1 ? " slice" : " slices", " 단면"))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if i == m.seriesIndex {
                  Image(systemName: "checkmark").font(.caption.bold()).accessibilityHidden(true)
                }
              }.padding(.vertical, 6).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(i == m.seriesIndex ? .isSelected : [])
            .listRowBackground(Color.clear)
            .id(i)
            .onMoveCommand { direction in
              guard direction == .up || direction == .down,
                let current = results.firstIndex(of: m.seriesIndex)
              else { return }
              let next = current + (direction == .up ? -1 : 1)
              if results.indices.contains(next) { m.select(results[next]) }
            }
          }
        }.listStyle(.sidebar).id(study.id)
          .overlay { if results.isEmpty { ContentUnavailableView.search(text: search) } }
          .onChange(of: m.seriesIndex) { _, index in scroll.scrollTo(index) }
      }
      if !m.boundToChart {
        Divider()
        Menu {
          Button(tr("Add prior study…", "이전 검사 추가…")) { m.importHistory() }.disabled(m.sample)
          Button(tr("Multimodality", "다중 영상")) { m.open() }
          Button(tr("Follow-up CT", "추적 CT")) { m.open(history: true) }
        } label: {
          Label(tr("Studies", "검사"), systemImage: "square.stack.3d.up")
        }.menuStyle(.borderlessButton).padding(16)
      }
    }.onChange(of: study.id) { _, _ in search = "" }
  }
}

private struct MacPalette: View {
  @AppStorage("viewer.keymap.v1") private var keys = "cwpzrlabtfdeihsv"
  @AppStorage("viewer.keyModifiers.v1") private var controlOption = false
  private func hint(_ tool: Tool) -> String {
    guard let i = Tool.allCases.firstIndex(of: tool), keys.count == 16, Set(keys).count == 16 else {
      return tool.title
    }
    return tool.title + "   " + (controlOption ? "⌃⌥" : "⌃⇧⌘") + String(Array(keys)[i]).uppercased()
  }
  let m: Studio
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Namespace private var activeTool
  @State private var hover: Tool?
  var body: some View {
    VStack(spacing: 3) {
      ForEach(Tool.allCases, id: \.self) { tool in
        if tool == .probe || tool == .label {
          Divider().frame(width: 22).padding(.vertical, 5)
        }
        Button {
          if m.tool != tool { m.choose(tool) }
        } label: {
          Image(systemName: tool == .label ? "textformat" : tool.icon)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(tool == m.tool ? Color.black : Color.white)
            .frame(width: 32, height: 32)
            .background {
              if tool == m.tool {
                Circle().fill(Color.white).matchedGeometryEffect(id: "tool", in: activeTool)
              } else if hover == tool {
                Circle().fill(.quaternary)
              }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help(hint(tool)).accessibilityLabel(tool.title)
          .accessibilityAddTraits(tool == m.tool ? .isSelected : [])
          .disabled(m.toolUnavailable(tool))
          .onHover { inside in
            if inside { hover = tool } else if hover == tool { hover = nil }
          }
      }
    }.animation(reduceMotion ? nil : .snappy(duration: 0.18), value: m.tool)
      .padding(5).viewerChrome(24)

      .padding(.horizontal, 7)
  }
}
