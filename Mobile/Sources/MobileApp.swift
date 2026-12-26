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
  @State private var full = false
  var compact: Bool { horizontal == .compact || vertical == .compact }
  var body: some View {
    @Bindable var files = m.mobileFiles
    NavigationStack {
      GeometryReader { geo in
        ZStack {
          WorkspaceBackdrop()
          if let study = m.study, let s = m.series {
            HStack(spacing: 0) {
              if !compact && m.showLeft && !full { Browser(m: m, study: study).frame(width: 165) }
              VStack(spacing: 0) {
                if !full && vertical != .compact && m.layout != .surface { toolStrip }
                StudyCanvas(m: m, study: study, s: s).id("\(study.id)-\(m.seriesIndex)").background(
                  .black)
                if !full { transport(s) }
              }.frame(maxWidth: .infinity, maxHeight: .infinity)
              if !compact && m.showRight && !full && geo.size.width > 840 {
                Inspector(m: m, s: s).frame(width: 274)
              }
            }
          } else if !m.loading {
            ContentUnavailableView(
              tr("Open a DICOM study", "DICOM 열기"), systemImage: "square.stack.3d.up",
              description: Text(tr("Choose files or a study folder.", "파일 또는 검사 폴더를 선택하세요.")))
          }
          if m.loading {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(spacing: 16) {
              ProgressView()
              Text(m.status)
              Button(tr("Cancel", "취소")) { m.opening?.cancel() }
            }.padding(24).controlChrome()
          }
        }
        .toolbar { navigation(wide: geo.size.width > 840) }
        .navigationTitle(
          full ? "" : m.sample ? tr("Sample", "샘플") : m.series?.modality ?? "OpenHealth"
        )
        .navigationBarTitleDisplayMode(.inline)
      }
    }
    .preferredColorScheme(.dark).tint(Color.accent)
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
      if layout == .surface || layout == .grid { files.panel = nil }
    }
    .task(id: "\(m.playing)-\(m.fps)") {
      while m.playing && !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(1 / max(m.fps, 1))) } catch { return }
        m.step(1, wrap: true)
      }
    }
    .onReceive(
      NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
    ) { _ in m.playing = false }
    .sheet(item: $files.panel) { panel in
      NavigationStack {
        Group {
          if let s = m.series, let study = m.study {
            if panel == .series { Browser(m: m, study: study) } else { Inspector(m: m, s: s) }
          }
        }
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
    ToolbarItemGroup(placement: .topBarLeading) {
      Button {
        if compact {
          m.mobileFiles.panel = .series
        } else {
          m.showLeft = full || !m.showLeft
          full = false
        }
      } label: {
        Label(tr("Series", "시리즈"), systemImage: "sidebar.left")
      }.disabled(m.study == nil || m.loading)
      Menu {
        Button(tr("DICOM files", "DICOM 파일")) { m.mobileFiles.read("dcm") }
        Button(tr("Study folder", "검사 폴더")) { m.mobileFiles.read("folder") }
        Button(tr("Sample studies", "샘플 검사")) { m.open() }
        Button(tr("Follow-up CT", "추적 CT")) { m.open(history: true) }
      } label: {
        Label(tr("Open", "열기"), systemImage: "folder")
      }.disabled(m.loading)
    }
    ToolbarItemGroup(placement: .topBarTrailing) {
      Menu {
        ForEach(Layout.allCases, id: \.self) { l in
          Button {
            m.setLayout(l)
          } label: {
            Label(l.title, systemImage: l.icon)
          }
          .disabled(l == .compare ? m.comparisons.isEmpty : l != .single && m.series?.stack != true)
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
        Label(tr("Inspector", "속성"), systemImage: "slider.horizontal.3")
      }.disabled(m.study == nil || m.loading)
      Menu {
        Button(full ? tr("Show controls", "도구 표시") : tr("Focus image", "영상 확대")) { full.toggle() }
        Menu(tr("Tools", "도구")) {
          ForEach(Tool.allCases, id: \.self) { t in
            Button {
              m.choose(t)
            } label: {
              Label(t.title, systemImage: t.icon)
            }.disabled(unavailable(t))
          }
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
  func presentInspector(_ wide: Bool, ensureVisible: Bool = false) {
    full = false
    if compact || !wide {
      m.mobileFiles.panel = .settings
    } else {
      m.showRight = ensureVisible || !m.showRight
    }
  }
  private func unavailable(_ t: Tool) -> Bool {
    m.layout == .surface || (t.editing && m.store == nil)
      || (t == .probe && m.currentPlane.projection)
  }
  private var toolStrip: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 3) {
        ForEach(Tool.allCases, id: \.self) { t in
          Button {
            m.choose(t)
          } label: {
            Image(systemName: t.icon).font(.system(size: 18, weight: .medium)).frame(
              width: 44, height: 44
            )
            .background(t == m.tool ? Color.accent.opacity(0.22) : .clear, in: Circle())
          }.buttonStyle(.plain).foregroundStyle(t == m.tool ? Color.accent : .white)
            .accessibilityLabel(t.title).disabled(unavailable(t)).accessibilityAddTraits(
              t == m.tool ? .isSelected : [])
        }
      }.padding(.horizontal, 6)
    }.frame(height: 50).controlChrome(radius: 26).padding(.horizontal, 10).padding(.vertical, 6)
  }
  private func transport(_ s: Series) -> some View {
    let a = m.active.axes[2]
    let count = s.dims[a]
    return VStack(spacing: 3) {
      if let r = m.probe {
        Text(
          "\(fmt(r.value)) \(s.unit ?? "")"
            + (r.roi.map { "   μ \(fmt($0.mean))   σ \(fmt($0.sd))" } ?? "")
        ).font(.caption).foregroundStyle(.yellow)
      }
      HStack(spacing: 10) {
        if m.currentPlane.projection {
          Text(tr("Tap to locate · drag to rotate", "탭으로 단면 이동 · 드래그로 회전")).font(.caption)
          Spacer()
          Button(tr("Find", "탐색")) {
            m.inspector = 3
            m.mobileFiles.panel = .settings
          }
        } else {
          Button {
            m.playing.toggle()
          } label: {
            Image(systemName: m.playing ? "pause.fill" : "play.fill").frame(width: 36, height: 44)
          }.accessibilityLabel(m.playing ? tr("Pause", "일시 정지") : tr("Play", "재생")).disabled(
            count <= 1 || m.tool.editing || m.tool == .probe)
          Slider(
            value: Binding(
              get: { Double(m.xyz[a]) },
              set: {
                m.playing = false
                m.xyz[a] = Int($0.rounded())
              }), in: 0...Double(max(1, count - 1))
          ).accessibilityLabel(tr("Slice", "단면")).disabled(count <= 1)
          Text("\(m.xyz[a]+1) / \(count)").font(.caption.monospacedDigit())
        }
      }.padding(.horizontal, 15).frame(height: 48).controlChrome(radius: 26)
    }.padding(.horizontal, 10).padding(.vertical, 7)
  }
}
