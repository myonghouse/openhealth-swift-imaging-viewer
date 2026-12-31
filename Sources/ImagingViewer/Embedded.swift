#if os(macOS)
  import SwiftUI
  import ViewerKit

  public struct WorkstationStudy: Identifiable, Sendable {
    public let id = UUID()
    public let studyUID: String
    let study: Study
    let frame: Int?

    @MainActor public static func load(
      study: String, series: String, instances: [String], frame: Int? = nil,
      fetch: @MainActor (String) async throws -> Data
    ) async throws -> Self {
      let source = try await Study.verifiedSeries(
        study: study, series: series, instances: instances, fetch: fetch)
      if let frame {
        guard instances.count == 1, source.catalog.series.count == 1,
          !source.catalog.series[0].video,
          (1...source.catalog.series[0].dims[2]).contains(frame)
        else { throw ViewerError.invalid }
      }
      return Self(studyUID: study, study: source, frame: frame)
    }
  }

  /// Present one instance per sheet. A chart-bound viewer never accepts unrelated files or samples.
  @MainActor public struct EmbeddedImagingViewer: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model = Studio()
    @State private var started = false
    private let source: WorkstationStudy?

    public init(source: WorkstationStudy? = nil) { self.source = source }

    public var body: some View {
      VStack(spacing: 0) {
        HStack {
          Label(
            source == nil ? tr("Local · unlinked", "로컬 · 차트 미연결") : tr("Chart imaging", "차트 영상"),
            systemImage: source == nil ? "folder" : "person.crop.rectangle")
          Spacer()
          if source == nil {
            Button(tr("Open DICOM…", "DICOM 열기…")) { model.importPanel() }
          }
          Button {
            model.editKeys = true
          } label: {
            Label(tr("Shortcuts", "단축키"), systemImage: "keyboard")
          }.labelStyle(.iconOnly)
          if model.study != nil {
            Button {
              model.atlas = true
            } label: {
              Label(tr("Anatomy atlas", "해부 도감"), systemImage: "figure.stand")
            }.labelStyle(.iconOnly)
            Picker(
              tr("Layout", "배치"),
              selection: Binding(get: { model.layout }, set: { model.setLayout($0) })
            ) {
              ForEach(Layout.allCases.filter(model.offers), id: \.self) { Text($0.title).tag($0) }
            }.labelsHidden().pickerStyle(.segmented).fixedSize().disabled(model.showLightbox)
            Button(tr("Focus", "집중")) { model.toggleFocus() }
            Button(tr("Inspector", "속성")) { model.showRight.toggle() }
            Workspace(m: model).exportMenu
          }
          Button(tr("Done", "완료")) {
            if model.dirty.isEmpty || model.confirm(tr("Close viewer?", "뷰어를 닫을까요?")) { dismiss() }
          }.keyboardShortcut(.cancelAction)
        }.padding(12)
        if let source, source.study.catalog.series.allSatisfy({ $0.video }) {
          MovieLibrary(source: MovieSource(study: source.study, index: 0), embedded: true)
        } else {
          Workspace(m: model)
        }
      }
      .frame(minWidth: 960, idealWidth: 1200, minHeight: 620, idealHeight: 780)
      .interactiveDismissDisabled(!model.dirty.isEmpty)
      .onAppear {
        guard !started else { return }
        started = true
        guard let source else { return }
        model.boundToChart = true
        guard let i = source.study.catalog.series.firstIndex(where: { !$0.video }) else { return }
        model.study = source.study
        model.select(i)
        if let frame = source.frame {
          model.setLayout(.single)
          model.goToSlice(frame)
        }
      }
      .onDisappear {
        model.playing = false
        model.openingID = UUID()
        model.opening?.cancel()
        model.stampTask?.cancel()
        model.maskTask?.cancel()
        model.invalidateProbe()
        model.finder.invalidate()
      }
    }
  }
#endif
