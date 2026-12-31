import SwiftUI
import UniformTypeIdentifiers
import ViewerKit

enum MobilePanel: String, Identifiable {
  case series, settings
  var id: String { rawValue }
}

@main @MainActor struct MobileApp: App {
  var body: some Scene { WindowGroup { MobileViewer() } }
}

struct MobileViewer: View {
  @Environment(\.horizontalSizeClass) var horizontal
  @Environment(\.verticalSizeClass) var vertical
  @State private var m = Studio()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var full = false
  var compact: Bool { horizontal == .compact || vertical == .compact }
  var body: some View {
    @Bindable var files = m.mobileFiles
    NavigationStack {
      GeometryReader { geo in
        // Reserve both columns and two 280-point image panes, even in single view.
        // Switching layouts or opening the browser must not relocate the inspector.
        let wide = geo.size.width >= 192 + 320 + 560
        ZStack {
          Color.panel.ignoresSafeArea()
          if let study = m.study, let s = m.series {
            HStack(spacing: 0) {
              if !compact && m.showLeft && !full {
                Browser(m: m, study: study).frame(width: 192).transition(.move(edge: .leading))
              }
              VStack(spacing: 0) {
                StudyCanvas(m: m, study: study, s: s).id("\(study.id)-\(m.seriesIndex)").background(
                  .black)
              }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                  if !full {
                    mobileControls(s, wide: wide)
                      .padding(.horizontal, 8).padding(.vertical, 5)
                  }
                }
            }
          } else if !m.loading {
            StudyWelcome(
              actions: {
                Menu(tr("Open DICOM", "DICOM 열기")) {
                  Button(tr("DICOM files", "DICOM 파일")) { files.read("dcm") }
                  Button(tr("Anatomy atlas", "해부 도감")) { m.atlas = true }
                  Button(tr("Study folder", "검사 폴더")) { files.read("folder") }
                }
              }, sample: { m.open() })
          }
          if m.loading {
            StudyProgress(status: m.status) { m.opening?.cancel() }
          }
        }
        .inspector(
          isPresented: Binding(
            get: { !compact && wide && m.showRight && !full && files.panel != .settings },
            set: { if files.panel != .settings && !full && wide && !compact { m.showRight = $0 } })
        ) {
          if let s = m.series {
            Inspector(m: m, s: s)
              .inspectorColumnWidth(min: 274, ideal: 320, max: 320)
          }
        }
        .onChange(of: compact) { _, narrow in
          if !narrow && files.panel == .series {
            files.panel = nil
            m.showLeft = true
          }
        }
        .toolbar { navigation(wide: wide) }
        .navigationTitle(
          full ? "" : m.sample ? tr("Sample", "샘플") : m.series?.modality ?? "OpenHealth"
        )
        .navigationBarTitleDisplayMode(.inline)
      }
    }
    .task { if m.study == nil && !m.loading { m.open() } }
    .onOpenURL { url in m.open([url]) }
    .onChange(of: m.study?.id) { _, _ in
      if compact { m.setLayout(.single) }
      #if DEBUG
        if m.sample && CommandLine.arguments.contains("--find") {
          m.finder.search(in: m)
        }
      #endif
    }
    #if DEBUG
      .onChange(of: m.finder.busy) { _, busy in
        if !busy, m.sample, CommandLine.arguments.contains("--find"),
          let item = m.finder.report?.items.first(where: { $0.shape == .tubular })
        {
          m.inspect(item)
        }
      }
    #endif
    .onChange(of: m.seriesIndex) { _, _ in
      if compact {
        m.setLayout(.single)
        files.panel = nil
      }
    }
    .onChange(of: m.layout) { _, layout in
      if (layout == .surface || layout == .grid) && files.panel == .series { files.panel = nil }
    }
    .task(id: "\(m.playing)-\(m.fps)") {
      while m.playing && !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(1 / max(m.fps, 1))) } catch { return }
        m.cineStep()
      }
    }
    .onReceive(
      NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
    ) { _ in m.playing = false }
    .sheet(isPresented: Bindable(m).atlas) { AtlasPanel() }
    .sheet(item: Bindable(m).movie) { MovieLibrary(source: $0) }
    .sheet(
      item: $files.panel,
      onDismiss: {
        if let video = m.pendingVideo, video.study.id == m.study?.id { m.movie = video }
        m.pendingVideo = nil
      }
    ) { panel in
      NavigationStack {
        Group {
          if let s = m.series, let study = m.study {
            if panel == .series { SeriesGallery(m: m, study: study) } else { Inspector(m: m, s: s) }
          }
        }
        .navigationTitle(panel == .series ? tr("Series", "시리즈") : tr("Inspector", "속성"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .confirmationAction) {
            Button(tr("Done", "완료")) { files.panel = nil }
          }
        }
      }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }
    .fileImporter(
      isPresented: $files.showImport,
      allowedContentTypes: files.mode == "folder" ? [.folder] : [.data],
      allowsMultipleSelection: files.mode == "dcm"
    ) { result in
      do { files.receive(try result.get(), m: m) } catch {
        m.message = tr("Unable to open files.", "파일 열기 실패")
      }
    }
    .fileExporter(
      isPresented: $files.showExport, document: files.output, contentType: .data,
      defaultFilename: files.filename
    ) { result in
      defer { files.output = nil }
      if case .success = result, let n = files.index, let rev = files.revision,
        files.source == m.study?.id, rev == m.stores[n]?.revision
      {
        m.dirty.remove(n)
      }
      if case .failure = result { m.message = tr("Unable to export.", "내보내기 실패") }
    }
    .confirmationDialog(
      tr("Discard unsaved edits?", "저장하지 않은 편집을 버릴까요?"),
      isPresented: Binding(
        get: { m.pendingDiscard != nil }, set: { if !$0 { m.pendingDiscard = nil } }),
      titleVisibility: .visible
    ) {
      Button(tr("Discard", "버리기"), role: .destructive) {
        let action = m.pendingDiscard
        m.pendingDiscard = nil
        action?()
      }
    }
    .alert(
      "OpenHealth",
      isPresented: Binding(get: { m.message != nil }, set: { if !$0 { m.message = nil } })
    ) {
      Button("OK") { m.message = nil }
    } message: {
      Text(m.message ?? "")
    }
  }
  @ToolbarContentBuilder private func navigation(wide: Bool) -> some ToolbarContent {
    if full {
      ToolbarItem(placement: .topBarTrailing) { focusButton }.viewerPriority(true)
    } else {
      ToolbarItemGroup(placement: .topBarLeading) {
        Button {
          if compact {
            m.mobileFiles.panel = .series
          } else {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
              m.showLeft = full || !m.showLeft
              full = false
            }
          }
        } label: {
          Label(tr("Series", "시리즈"), systemImage: compact ? "square.stack.3d.up" : "sidebar.left")
        }.disabled(m.study == nil || m.loading)
      }.viewerPriority(true)
      ToolbarItem(placement: .topBarLeading) {
        Menu {
          Button(tr("DICOM files", "DICOM 파일")) { m.mobileFiles.read("dcm") }
          Button(tr("Anatomy atlas", "해부 도감")) { m.atlas = true }
          Button(tr("Study folder", "검사 폴더")) { m.mobileFiles.read("folder") }
          Button(tr("Sample studies", "샘플 검사")) { m.open() }
          Button(tr("Follow-up CT", "추적 CT")) { m.open(history: true) }
        } label: {
          Label(tr("Open", "열기"), systemImage: "folder")
        }.disabled(m.loading)
      }.viewerPriority(false)
      ToolbarItemGroup(placement: .topBarTrailing) {
        Menu {
          ForEach(Layout.allCases, id: \.self) { l in
            Button {
              m.setLayout(l)
            } label: {
              Label(l.title, systemImage: l.icon)
            }
            .disabled(
              l == .compare ? m.comparisons.isEmpty : l != .single && m.series?.stack != true)
          }
          Divider()
          Button(tr("Find in 3D", "3D 탐색")) {
            m.inspector = 3
            presentInspector(wide, ensureVisible: true)
          }
          Button(tr("Reset", "초기화")) { m.reset() }
        } label: {
          Label(m.layout.title, systemImage: m.layout.icon)
        }.disabled(m.study == nil || m.loading)
        Button {
          presentInspector(wide)
        } label: {
          Label(
            tr("Inspector", "속성"),
            systemImage: wide && !compact ? "sidebar.right" : "slider.horizontal.3")
        }.disabled(m.study == nil || m.loading)
      }.viewerPriority(true)
      if #available(iOS 26, *), !compact {
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
      }
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          Button {
            full = true
          } label: {
            Label(tr("Focus image", "영상 확대"), systemImage: "viewfinder")
          }
          Button(tr("Undo", "실행 취소")) { m.change { $0.undo() } }.disabled(!m.canUndo)
          Button(tr("Redo", "다시 실행")) { m.change { $0.redo() } }.disabled(!m.canRedo)
          Button(tr("Load edits", "편집 열기")) { m.importNotes() }.disabled(
            m.series?.portable != true || m.store == nil)
          Button(tr("Save edits", "편집 저장")) { m.saveNotes() }.disabled(
            m.series?.portable != true || m.store == nil)
          Menu(tr("Export", "내보내기")) {
            Button("PNG") { m.mobileFiles.write("png", m: m) }.disabled(m.layout == .surface)
            Button("DICOM Secondary Capture") { m.mobileFiles.write("dcm", m: m) }.disabled(
              m.layout == .surface)
            Button("STL") { m.mobileFiles.write("stl", m: m) }.disabled(m.mesh == nil)
          }
        } label: {
          Label(
            tr("More", "더 보기"), systemImage: m.dirty.isEmpty ? "ellipsis" : "ellipsis.circle.fill")
        }.disabled(m.study == nil || m.loading)
      }
    }
  }
  private func mobileControls(_ s: Series, wide: Bool) -> some View {
    controlRows(s, wide: wide)
      .environment(\.colorScheme, .dark)
      .tint(.white)
  }
  private func controlRows(_ s: Series, wide: Bool) -> some View {
    VStack(spacing: 8) {
      if !compact && m.layout != .surface {
        ViewThatFits(in: .horizontal) {
          ToolStrip(m: m).fixedSize()
          quickTools
        }
      }
      if compact && vertical != .compact && m.layout != .surface {
        HStack {
          toolMenu
          Text(m.tool.title).font(.subheadline.weight(.medium)).lineLimit(1)
          Spacer()
          if m.tool.editing {
            undoButton
          } else if !m.currentPlane.projection {
            playbackSpeed
          }
          focusButton
        }.padding(.horizontal, 6)
      }
      HStack(spacing: 6) {
        if compact && vertical == .compact && m.layout != .surface {
          toolMenu
          if m.tool.editing { undoButton }
        }
        if m.layout == .surface {
          Button(tr("Surface settings", "표면 설정")) {
            if m.inspector != 3 { m.inspector = 0 }
            presentInspector(wide, ensureVisible: true)
          }.frame(maxWidth: .infinity, minHeight: 44)
        } else {
          transport(s, wide: wide)
          if !compact && !m.currentPlane.projection && m.probe == nil { playbackSpeed }
        }
        if compact && (vertical == .compact || m.layout == .surface) { focusButton }
      }.padding(.horizontal, 10).viewerChrome(26)
    }
  }
  private var undoButton: some View {
    Button {
      m.change { $0.undo() }
    } label: {
      Label(tr("Undo", "실행 취소"), systemImage: "arrow.uturn.backward")
        .labelStyle(.iconOnly).frame(width: 44, height: 44)
    }.disabled(!m.canUndo)
  }
  private var playbackSpeed: some View {
    Menu {
      Picker(tr("Playback speed", "재생 속도"), selection: $m.fps) {
        ForEach(Array(Set([5.0, 12, 24, 30, m.fps])).sorted(), id: \.self) { fps in
          Text("\(fmt(fps)) fps").tag(fps)
        }
      }
    } label: {
      Text("\(fmt(m.fps)) fps").font(.subheadline.monospacedDigit())
        .frame(minWidth: 44, minHeight: 44)
    }.accessibilityLabel(tr("Playback speed", "재생 속도")).accessibilityValue("\(fmt(m.fps)) fps")
  }
  private var focusButton: some View {
    Button {
      full.toggle()
    } label: {
      Label(
        full ? tr("Show controls", "도구 표시") : tr("Focus image", "영상 확대"),
        systemImage: full ? "rectangle.compress.vertical" : "viewfinder"
      )
      .labelStyle(.iconOnly).frame(width: 44, height: 44)
    }.disabled(m.loading)
  }
  private var toolMenu: some View {
    Menu {
      Section(tr("Navigate", "탐색")) { toolChoices([.locate, .window, .pan, .zoom]) }
      Section(tr("Measure", "측정")) { toolChoices([.probe, .line, .angle, .box]) }
      Section(tr("Annotate", "주석")) { toolChoices([.label, .freehand, .brush, .erase]) }
    } label: {
      Label(m.tool.title, systemImage: m.tool.icon).labelStyle(.iconOnly)
        .frame(width: 44, height: 44)
    }.accessibilityLabel(tr("Tools", "도구")).accessibilityValue(m.tool.title)
  }
  private func toolChoices(_ tools: [Tool]) -> some View {
    ForEach(tools, id: \.self) { tool in
      Toggle(isOn: Binding(get: { m.tool == tool }, set: { if $0 { m.choose(tool) } })) {
        Label(tool.title, systemImage: tool.icon)
      }.disabled(m.toolUnavailable(tool))
    }
  }
  private var quickTools: some View {
    HStack {
      toolMenu
      Text(m.tool.title).font(.callout).lineLimit(1)
      Spacer()
      Button {
        m.change { $0.undo() }
      } label: {
        Label(tr("Undo", "실행 취소"), systemImage: "arrow.uturn.backward")
      }.disabled(!m.canUndo)
    }.padding(.horizontal, 12).viewerChrome(24)
  }
  func presentInspector(_ wide: Bool, ensureVisible: Bool = false) {
    full = false
    if compact || !wide {
      m.mobileFiles.panel = .settings
    } else {
      m.showRight = ensureVisible || !m.showRight
    }
  }
  @ViewBuilder private func transport(_ s: Series, wide: Bool) -> some View {
    if m.currentPlane.projection {
      HStack {
        Text(tr("Tap to locate · drag to rotate", "탭으로 단면 이동 · 드래그로 회전")).font(.caption)
        Spacer()
        Button(tr("Find", "탐색")) {
          m.inspector = 3
          presentInspector(wide, ensureVisible: true)
        }.frame(minHeight: 44)
      }
    } else {
      SliceControls(m: m, s: s).frame(maxWidth: .infinity)
    }
  }
}

private struct SeriesGallery: View {
  let m: Studio
  let study: Study
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    ScrollView {
      LazyVGrid(
        columns: [GridItem(.adaptive(minimum: size.isAccessibilitySize ? 260 : 140), spacing: 14)],
        spacing: 18
      ) {
        ForEach(study.catalog.series.indices, id: \.self) { i in
          let s = study.catalog.series[i]
          Button {
            guard i != m.seriesIndex else {
              m.mobileFiles.panel = nil
              return
            }
            m.mobileFiles.panel = nil
            if s.video {
              m.playing = false
              m.pendingVideo = MovieSource(study: study, index: i)
            } else {
              m.select(i)
              m.setLayout(.single)
            }
          } label: {
            VStack(alignment: .leading, spacing: 6) {
              Thumbnail(study: study, s: s, n: i).frame(height: 112)
              HStack {
                Text(s.modality).bold()
                if i == m.seriesIndex { Image(systemName: "checkmark").accessibilityHidden(true) }
                if m.dirty.contains(i) {
                  Image(systemName: "pencil.circle.fill").foregroundStyle(.orange)
                    .accessibilityLabel(tr("Unsaved edits", "저장하지 않은 편집"))
                }
                Spacer()
                Label(s.dims[2].formatted(), systemImage: "square.stack").font(.caption)
              }
              if s.video {
                Label(tr("Play video", "동영상 재생"), systemImage: "play.circle")
                  .font(.caption.weight(.medium)).foregroundStyle(.secondary)
              }
              Text(m.seriesTitle(i)).font(.subheadline).foregroundStyle(.secondary).lineLimit(
                2, reservesSpace: true)
            }.contentShape(Rectangle())
          }.buttonStyle(.plain).accessibilityAddTraits(
            i == m.seriesIndex ? .isSelected : [])
        }
      }.padding()
    }.id(study.id)
  }
}
