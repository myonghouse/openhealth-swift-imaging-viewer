#if os(macOS)
  import SwiftUI
  import ViewerKit

  struct FolderBrowser: View {
    @Bindable var m: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var root: URL?
    @State private var index: DirectoryIndex?
    @State private var failed = false
    var body: some View {
      VStack(alignment: .leading, spacing: 14) {
        HStack {
          Text(tr("Browse folder", "폴더 탐색")).font(.title2)
          Spacer()
          Button(tr("Close", "닫기")) { dismiss() }.keyboardShortcut(.cancelAction)
        }
        if let index {
          Text(
            tr("Series", "시리즈") + " \(index.groups.count) · " + tr("Unclassified", "미분류")
              + " \(index.unclassified.count)")
          List(Array(index.groups.enumerated()), id: \.element.id) { i, group in
            HStack {
              Text("#\(i+1)  " + group.modality).bold()
              Text(group.dimensions.prefix(2).map(String.init).joined(separator: " × "))
              Spacer()
              Text("\(group.files.count) " + tr("files", "파일")).foregroundStyle(.secondary)
              Button(tr("Open", "열기")) {
                dismiss()
                m.open(group.files)
              }
            }.padding(.vertical, 4)
          }
        } else if failed {
          Text(tr("Unable to index folder.", "폴더를 읽을 수 없습니다."))
        } else if root != nil {
          ProgressView(tr("Grouping series…", "시리즈 분류 중…"))
        } else {
          Text(tr("Scan subfolders and open one series at a time.", "하위 폴더를 스캔하고 시리즈별로 엽니다."))
        }
        Spacer()
        Button(tr("Choose folder…", "폴더 선택…")) {
          let panel = NSOpenPanel()
          panel.canChooseFiles = false
          panel.canChooseDirectories = true
          if panel.runModal() == .OK { root = panel.url }
        }
      }.padding(22).frame(width: 540, height: 430)
        .onAppear {
          root = m.suggestedFolder
          m.suggestedFolder = nil
        }
        .task(id: root) {
          guard let root else { return }
          index = nil
          failed = false
          do {
            let found = try await DirectoryIndex.scan(root)
            try Task.checkCancellation()
            index = found
          } catch { if !Task.isCancelled { failed = true } }
        }
    }
  }

  struct ViewerKeys: View {
    @Bindable var m: Studio
    var editing = false
    @AppStorage("viewer.keymap.v1") private var keys = "cwpzrlabtfdeihsv"
    @AppStorage("viewer.keyModifiers.v1") private var controlOption = false
    private let defaults = "cwpzrlabtfdeihsv"
    private var actions: [String] {
      Tool.allCases.map(\.title) + [
        tr("Analyze", "분석"), tr("Crosshair visibility", "십자선 표시"), tr("Play / pause", "재생·일시 정지"),
        tr("3D volume", "3D 볼륨"),
      ]
    }
    private var letters: [Character] {
      let valid =
        keys.count == defaults.count && Set(keys).count == keys.count
        && keys.allSatisfy { "abcdefghijklmnopqrstuvwxyz".contains($0) }
      return Array(valid ? keys : defaults)
    }
    private func perform(_ i: Int) {
      if i < Tool.allCases.count {
        m.choose(Tool.allCases[i])
        return
      }
      switch i - Tool.allCases.count {
      case 0:
        m.showRight = true
        m.inspector = 4
      case 1: m.crosshair.toggle()
      case 2: if !m.currentPlane.projection { m.playing.toggle() }
      default: m.setLayout(.volume)
      }
    }
    var body: some View {
      if editing {
        VStack(alignment: .leading) {
          Text(tr("Viewer shortcuts", "뷰어 단축키")).font(.title2)
          Text(
            tr(
              "Picking an assigned key swaps the two commands. Option-scroll zooms at the pointer.",
              "할당된 키를 선택하면 두 명령의 키가 교환됩니다. Option 스크롤로 포인터 위치를 확대합니다.")
          ).font(.caption)
          Form {
            Picker(tr("Modifiers", "조합 키"), selection: $controlOption) {
              Text("⌃⇧⌘").tag(false)
              Text("⌃⌥").tag(true)
            }
            ForEach(actions.indices, id: \.self) { i in
              Picker(
                actions[i],
                selection: Binding(
                  get: { String(letters[i]) },
                  set: { value in
                    guard let letter = value.first else { return }
                    var copy = letters
                    if let other = copy.firstIndex(of: letter) {
                      copy.swapAt(i, other)
                    } else {
                      copy[i] = letter
                    }
                    keys = String(copy)
                  })
              ) {
                ForEach(Array("abcdefghijklmnopqrstuvwxyz"), id: \.self) { letter in
                  Text((controlOption ? "⌃⌥ " : "⌃⇧⌘ ") + String(letter).uppercased()).tag(
                    String(letter))
                }
              }
            }
          }.formStyle(.grouped)
          HStack {
            Button(tr("Restore defaults", "기본값 복원")) {
              keys = defaults
              controlOption = false
            }
            Spacer()
            Button(tr("Done", "완료")) { m.editKeys = false }.keyboardShortcut(.defaultAction)
          }
        }.frame(width: 440, height: 520).padding()
      } else {
        ZStack {
          ForEach(actions.indices, id: \.self) { i in
            Button(actions[i]) { perform(i) }
              .keyboardShortcut(
                KeyEquivalent(letters[i]),
                modifiers: controlOption ? [.control, .option] : [.control, .shift, .command]
              )
              .disabled(
                i < Tool.allCases.count
                  ? m.toolUnavailable(Tool.allCases[i])
                  : (i == 15 && !m.offers(.volume))
                    || (i == 14 && (m.currentPlane.projection || (m.series?.dims[2] ?? 0) < 2)))
          }
        }.frame(width: 0, height: 0).clipped().allowsHitTesting(false).accessibilityHidden(true)
          .disabled(
            m.loading || m.study == nil || m.showLightbox || m.editKeys || m.browseFolder
              || m.fileTools)
      }
    }
  }
#endif
