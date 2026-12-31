import SceneKit
import SwiftUI
import ViewerKit

struct AtlasPanel: View {
  @Environment(\.dismiss) private var dismiss
  @State private var model: AtlasGeometry?
  @State private var layers: Set<Int> = [0, 2]
  @State private var selection: Int?
  @State private var query = ""
  @State private var failed = false
  @State private var credits = false
  @State private var reset = 0
  static var folder: URL {
    let bundled = Bundle.main.resourceURL!.appendingPathComponent("atlas")
    #if os(macOS)
      if !FileManager.default.fileExists(atPath: bundled.path) {
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent()
          .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(
            "imaging/public/atlas")
      }
    #endif
    return bundled
  }
  private let names = [
    tr("Bones", "뼈"), tr("Muscles", "근육"), tr("Cartilage", "연골"), tr("Connective tissue", "결합 조직"),
    tr("Other", "기타"), tr("Fascia", "근막"),
  ]
  var body: some View {
    VStack(spacing: 10) {
      HStack {
        Text(tr("Anatomy reference", "해부학 참고 모델")).font(.headline)
        Spacer()
        Button {
          credits.toggle()
        } label: {
          Image(systemName: "info.circle")
        }
        .popover(isPresented: $credits) {
          ScrollView {
            Text(
              (try? String(
                contentsOf: Self.folder.appendingPathComponent("NOTICE.txt"), encoding: .utf8))
                ?? "Z-Anatomy · CC BY-SA 4.0"
            ).font(.caption).textSelection(.enabled).padding()
          }.frame(idealWidth: 320, idealHeight: 350)
        }
        Button(tr("Done", "완료")) { dismiss() }
      }
      if let model {
        HStack {
          Menu(tr("Layers", "레이어")) {
            ForEach(names.indices, id: \.self) { i in
              Toggle(
                names[i],
                isOn: Binding(
                  get: { layers.contains(i) },
                  set: { enabled in
                    if enabled { layers.insert(i) } else { layers.remove(i) }
                    selection = nil
                  })
              ).disabled(layers.count == 1 && layers.contains(i))
            }
          }
          TextField(tr("Find structure", "구조 검색"), text: $query).textFieldStyle(.roundedBorder)
          Button {
            selection = nil
            query = ""
            reset += 1
          } label: {
            Image(systemName: "arrow.counterclockwise")
          }.accessibilityLabel(tr("Reset", "초기화"))
        }
        if !query.isEmpty {
          ScrollView(.horizontal) {
            HStack {
              ForEach(
                model.structures(visibleLayers: Set(0...5)).lazy.filter {
                  $0.name.localizedCaseInsensitiveContains(query)
                }.prefix(50), id: \.node
              ) { item in
                Button(item.name) {
                  selection = item.node
                  layers.formUnion(item.layers)
                  query = ""
                }.buttonStyle(.bordered)
              }
            }
          }
        }
        if let selection {
          Button((model.parts.first { $0.node == selection }?.name ?? "") + "  ×") {
            self.selection = nil
          }
        }
        AtlasScene(model: model, layers: layers, selection: selection).id(reset)
          .clipShape(RoundedRectangle(cornerRadius: 18))
        Text(
          tr(
            "Z-Anatomy · Reference only, independent of patient anatomy",
            "Z-Anatomy · 환자 영상과 별개인 참고 모델")
        ).font(.caption).foregroundStyle(.secondary)
      } else if failed {
        ContentUnavailableView(tr("Atlas unavailable", "해부 모델을 열 수 없습니다"), systemImage: "cube")
      } else {
        Spacer()
        ProgressView()
        Spacer()
      }
    }.padding()
      #if os(macOS)
        .frame(minWidth: 720, idealWidth: 920, minHeight: 580, idealHeight: 740)
      #endif
      .task {
        do {
          model = try await AnatomyAtlas.load(
            Self.folder.appendingPathComponent("z-anatomy-musculoskeletal.glb"))
        } catch { if !Task.isCancelled { failed = true } }
      }
  }
}

struct AtlasScene: View {
  let model: AtlasGeometry
  let layers: Set<Int>
  let selection: Int?
  @State private var scene: SCNScene?
  var body: some View {
    ZStack {
      Color.black
      if let scene {
        SceneView(scene: scene, options: [.allowsCameraControl, .autoenablesDefaultLighting]).id(
          ObjectIdentifier(scene))
      } else {
        ProgressView()
      }
    }.task(id: "\(layers.sorted())-\(selection ?? -1)") {
      scene = nil
      let active = layers
      let node = selection
      let geometry = model
      let built = await Task.detached(priority: .userInitiated) {
        Self.make(geometry, active, node)
      }.value
      if !Task.isCancelled { scene = built }
    }
  }
  nonisolated static func make(_ model: AtlasGeometry, _ layers: Set<Int>, _ selected: Int?)
    -> SCNScene
  {
    let scene = SCNScene()
    scene.background.contents = CGColor(gray: 0, alpha: 1)
    let count = model.vertices.count / 20
    let positions = SCNGeometrySource(
      data: model.vertices, semantic: .vertex, vectorCount: count, usesFloatComponents: true,
      componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 20)
    var normals = [SCNVector3]()
    normals.reserveCapacity(count)
    model.vertices.withUnsafeBytes { raw in
      let bytes = raw.bindMemory(to: Int8.self)
      for i in stride(from: 12, to: raw.count, by: 20) {
        normals.append(
          SCNVector3(Float(bytes[i]) / 127, Float(bytes[i + 1]) / 127, Float(bytes[i + 2]) / 127))
      }
    }
    let normal = SCNGeometrySource(normals: normals)
    let palette: [[CGFloat]] = [
      [0.96, 0.88, 0.73], [0.76, 0.23, 0.20], [0.43, 0.79, 0.84], [0.93, 0.70, 0.46],
      [0.72, 0.68, 0.82], [0.89, 0.61, 0.63],
    ]
    var lo = SIMD3<Float>(repeating: .infinity)
    var hi = SIMD3<Float>(repeating: -.infinity)
    var buffers = [Data](repeating: Data(), count: 6)
    for part in model.parts
    where layers.contains(part.layer) && (selected == nil || selected == part.node) {
      buffers[part.layer].append(model.indices[part.first * 4..<(part.first + part.count) * 4])
      for i in 0..<3 {
        lo[i] = min(lo[i], part.min[i])
        hi[i] = max(hi[i], part.max[i])
      }
    }
    guard lo.x.isFinite else { return scene }
    let center = (lo + hi) * 0.5
    let scale = 2 / max(0.000001, (hi - lo).max())
    for i in buffers.indices where !buffers[i].isEmpty {
      let element = SCNGeometryElement(
        data: buffers[i], primitiveType: .triangles, primitiveCount: buffers[i].count / 12,
        bytesPerIndex: 4)
      let geometry = SCNGeometry(sources: [positions, normal], elements: [element])
      let material = SCNMaterial()
      material.diffuse.contents = CGColor(
        colorSpace: CGColorSpaceCreateDeviceRGB(), components: palette[i] + [1])
      material.isDoubleSided = true
      geometry.materials = [material]
      let node = SCNNode(geometry: geometry)
      node.simdScale = SIMD3(repeating: scale)
      node.simdPosition = -center * scale
      scene.rootNode.addChildNode(node)
    }
    let camera = SCNNode()
    camera.camera = SCNCamera()
    camera.camera?.zNear = 0.01
    camera.simdPosition = SIMD3(0, 0, 2.6)
    scene.rootNode.addChildNode(camera)
    return scene
  }
}
