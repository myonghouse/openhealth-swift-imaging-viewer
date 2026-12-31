#if os(macOS)
  import SwiftUI
  import ViewerKit

  struct FileTools: View {
    let m: Studio
    @Environment(\.dismiss) private var dismiss
    @State private var file: URL?
    @State private var original = Data()
    @State private var fields: [DICOMFiles.Field] = []
    @State private var selected = 0
    @State private var value = ""
    @State private var busy = false
    @State private var status = ""
    var body: some View {
      VStack(alignment: .leading, spacing: 16) {
        Text(tr("DICOM file tools", "DICOM 파일 도구")).font(.title2)
        Text(
          tr(
            "Select files independently of the open study. Copies retain identifiers and may contain sensitive information.",
            "열린 검사와 별도로 파일을 선택합니다. 사본에는 식별 정보와 민감한 내용이 남을 수 있습니다.")
        ).foregroundStyle(.secondary)
        HStack {
          Button(tr("Create ZIP…", "ZIP 만들기…")) { select("zip") }
          Button("MP4…") { select("mp4") }
          Button(tr("Extract PDF…", "PDF 추출…")) { select("pdf") }
          Button(tr("Edit tag in copy…", "사본 태그 편집…")) { select("dcm") }
        }
        if fields.indices.contains(selected), let file {
          Divider()
          Text(file.lastPathComponent).lineLimit(1)
          Picker(tr("Field", "필드"), selection: $selected) {
            ForEach(fields.indices, id: \.self) { i in
              Text(fields[i].keyword ?? String(describing: fields[i].tag)).tag(i)
            }
          }.onChange(of: selected) { _, i in
            if fields.indices.contains(i) { value = fields[i].value ?? "" }
          }
          TextField(tr("Value", "값"), text: $value)
          Button(tr("Save new DICOM…", "새 DICOM 저장…")) {
            guard let url = target("dcm", [file]) else { return }
            let field = fields[selected]
            run {
              let copy = try await DICOMFiles.editedCopy(original, field: field, value: value)
              try await Task.detached { try copy.write(to: url, options: .withoutOverwriting) }
                .value
            }
          }.disabled(value == fields[selected].value)
        }
        HStack {
          if busy { ProgressView().controlSize(.small) }
          Text(status).font(.caption)
          Spacer()
          Button(tr("Done", "완료")) { dismiss() }.keyboardShortcut(.cancelAction)
        }
      }.padding(24).frame(width: 520).disabled(busy).interactiveDismissDisabled(busy)
    }
    private func run(_ body: @escaping @MainActor () async throws -> Void) {
      busy = true
      status = ""
      Task { @MainActor in
        defer { busy = false }
        do {
          try await body()
          status = tr("Complete", "완료")
        } catch {
          status = tr("Check the input format and use a new filename.", "파일 형식과 새 파일명을 확인하세요.")
        }
      }
    }
    private func target(_ ext: String, _ inputs: [URL]) -> URL? {
      guard let url = m.destination(ext) else { return nil }
      guard !inputs.contains(url), !FileManager.default.fileExists(atPath: url.path) else {
        status = tr("Choose a new filename.", "새 파일명을 선택하세요.")
        return nil
      }
      return url
    }
    private func select(_ ext: String) {
      let p = NSOpenPanel()
      p.allowsMultipleSelection = ext == "zip"
      guard p.runModal() == .OK, let first = p.urls.first else { return }
      let inputs = p.urls
      file = nil
      fields = []
      original = Data()
      selected = 0
      if ext == "dcm" {
        run {
          let bytes = try await Task.detached { try DICOMFiles.read(first) }.value
          let rows = try await DICOMFiles.metadata(bytes).filter {
            $0.editable && ($0.value?.count ?? 0) < 512
          }
          guard let row = rows.first else { throw ViewerError.empty }
          original = bytes
          file = first
          fields = rows
          value = row.value ?? ""
        }
      } else if let url = target(ext, inputs) {
        run {
          let data: Data
          switch ext {
          case "zip": data = try await DICOMFiles.archive(inputs)
          case "mp4": data = try await DICOMFiles.movie(first)
          default: data = try await DICOMFiles.pdf(first)
          }
          try await Task.detached { try data.write(to: url, options: .withoutOverwriting) }.value
        }
      }
    }
  }
#endif
