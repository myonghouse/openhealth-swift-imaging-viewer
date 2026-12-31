import SceneKit
import SwiftUI
import ViewerKit

#if os(macOS)
  import AppKit
  private typealias SceneHost = NSViewRepresentable
  private typealias SceneTap = NSClickGestureRecognizer
  private typealias SceneColor = NSColor
#else
  import UIKit
  private typealias SceneHost = UIViewRepresentable
  private typealias SceneTap = UITapGestureRecognizer
  private typealias SceneColor = UIColor
#endif

struct SurfaceView: View {
  let data: Data
  let series: Series
  let selection: Structure?
  let marker: GridPoint?
  let onPick: (GridPoint, Bool) -> Void
  @State private var mesh: SurfaceMesh?
  @State private var failure: String?
  @State private var wireframe = false
  @State private var view = SurfaceOrientation.perspective
  @State private var reset = 0
  var body: some View {
    ZStack(alignment: .topLeading) {
      Color.black
      if let mesh {
        VStack(alignment: .leading, spacing: 8) {
          VStack(spacing: 8) {
            HStack(spacing: 8) {
              Label(tr("Surface", "표면"), systemImage: "cube.transparent")
                .font(.headline)
              Text(mesh.triangleCount.formatted() + tr(" triangles", " 삼각형"))
                .font(.caption).foregroundStyle(.secondary)
              Spacer()
              Button {
                reset += 1
              } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
              }
              .accessibilityLabel(tr("Fit surface", "표면 맞춤")).help(tr("Fit surface", "표면 맞춤"))
            }
            HStack(spacing: 8) {
              Picker(tr("Orientation", "방향"), selection: $view) {
                ForEach(SurfaceOrientation.allCases) { item in
                  Text(item.label).tag(item)
                }
              }
              #if os(iOS)
                .pickerStyle(.menu)
              #else
                .pickerStyle(.segmented).frame(maxWidth: 290)
              #endif
              Toggle(tr("Wireframe", "와이어프레임"), isOn: $wireframe).toggleStyle(.button)
              Spacer()
            }
          }.padding(12).viewerChrome().frame(maxWidth: 520)
          SurfaceCanvas(
            mesh: mesh, series: series, selection: selection, marker: marker, onPick: onPick,
            wireframe: wireframe, orientation: view, reset: reset)
          #if os(macOS)
            Text(
              tr(
                "Click to locate in MPR · drag to orbit · scroll to zoom",
                "클릭하여 단면 이동 · 드래그로 회전 · 스크롤로 확대")
            )
            .font(.caption).foregroundStyle(.secondary)
          #endif
        }.padding(8)
      } else if let failure {
        ContentUnavailableView(
          tr("Surface unavailable", "표면을 표시할 수 없습니다"),
          systemImage: "cube", description: Text(failure))
      } else {
        ProgressView(tr("Preparing surface…", "표면 준비 중…")).frame(
          maxWidth: .infinity, maxHeight: .infinity)
      }
    }.environment(\.colorScheme, .dark)
      .task(id: data) {
        mesh = nil
        failure = nil
        let task = Task.detached(priority: .userInitiated) { try SurfaceMesh.parseSTL(data) }
        do {
          let result = try await withTaskCancellationHandler(
            operation: { try await task.value }, onCancel: { task.cancel() })
          try Task.checkCancellation()
          mesh = result
        } catch is CancellationError {
        } catch {
          failure = tr(
            "The surface is empty, invalid or exceeds the display limit.",
            "표면이 비어 있거나 유효하지 않거나 표시 한도를 초과합니다.")
        }
      }
  }
}

private enum SurfaceOrientation: String, CaseIterable, Identifiable {
  case perspective, axial, coronal, sagittal
  var id: String { rawValue }
  var label: String {
    switch self {
    case .perspective: return tr("3D", "3D")
    case .axial: return tr("Axial", "축상")
    case .coronal: return tr("Coronal", "관상")
    case .sagittal: return tr("Sagittal", "시상")
    }
  }
}

private struct SurfaceCanvas: SceneHost {
  let mesh: SurfaceMesh
  let series: Series
  let selection: Structure?
  let marker: GridPoint?
  let onPick: (GridPoint, Bool) -> Void
  let wireframe: Bool
  let orientation: SurfaceOrientation
  let reset: Int
  func makeCoordinator() -> Coordinator { Coordinator() }
  #if os(macOS)
    func makeNSView(context: Context) -> SCNView { makeCanvas(context) }
    func updateNSView(_ view: SCNView, context: Context) { updateCanvas(view, context: context) }
  #else
    func makeUIView(context: Context) -> SCNView { makeCanvas(context) }
    func updateUIView(_ view: SCNView, context: Context) { updateCanvas(view, context: context) }
  #endif
  private func makeCanvas(_ context: Context) -> SCNView {
    let view = SCNView(frame: .zero)
    view.backgroundColor = .clear
    view.allowsCameraControl = true
    view.antialiasingMode = .multisampling4X
    view.preferredFramesPerSecond = 60
    view.isPlaying = false
    #if os(macOS)
      view.rendersContinuously = false
    #endif
    view.defaultCameraController.interactionMode = .orbitTurntable
    view.defaultCameraController.inertiaEnabled = false
    let tap = SceneTap(
      target: context.coordinator, action: #selector(Coordinator.pick(_:)))

    view.addGestureRecognizer(tap)
    return view
  }
  private func updateCanvas(_ view: SCNView, context: Context) {
    let c = context.coordinator
    c.pickAction = { [mesh, series, onPick] position in
      if let point = mesh.voxel(at: position, series: series) { onPick(point, false) }
    }
    c.pickOverlay = { [onPick] point in onPick(point, true) }
    let changed = c.meshID != mesh.id
    if changed {
      let positions = SCNGeometrySource(
        data: mesh.positions, semantic: .vertex, vectorCount: mesh.triangleCount * 3,
        usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4,
        dataOffset: 0, dataStride: 12)
      let normals = SCNGeometrySource(
        data: mesh.normals, semantic: .normal, vectorCount: mesh.triangleCount * 3,
        usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4,
        dataOffset: 0, dataStride: 12)
      let element = SCNGeometryElement(
        data: nil, primitiveType: .triangles, primitiveCount: mesh.triangleCount, bytesPerIndex: 4)
      let geometry = SCNGeometry(sources: [positions, normals], elements: [element])
      let material = SCNMaterial()
      material.diffuse.contents = SceneColor(red: 0.80, green: 0.85, blue: 0.86, alpha: 1)
      material.specular.contents = SceneColor(white: 0.25, alpha: 1)
      material.shininess = 0.35
      material.isDoubleSided = true
      geometry.materials = [material]
      let scene = SCNScene()
      let node = SCNNode(geometry: geometry)
      scene.rootNode.addChildNode(node)
      let camera = SCNNode()
      camera.camera = SCNCamera()
      camera.camera?.fieldOfView = 35
      scene.rootNode.addChildNode(camera)
      let ambient = SCNNode()
      ambient.light = SCNLight()
      ambient.light?.type = .ambient
      ambient.light?.intensity = 350
      scene.rootNode.addChildNode(ambient)
      for (position, intensity) in [
        (SIMD3<Float>(-1, 1, 2), CGFloat(850)), (SIMD3<Float>(1, -0.4, -1), CGFloat(450)),
      ] {
        let light = SCNNode()
        light.light = SCNLight()
        light.light?.type = .omni
        light.light?.intensity = intensity
        light.simdPosition = position * (mesh.radius * 3)
        scene.rootNode.addChildNode(light)
      }
      view.scene = scene
      view.pointOfView = camera
      view.defaultCameraController.target = SCNVector3Zero
      c.meshID = mesh.id
      c.surface = node
      c.camera = camera
    }
    if changed || c.selectedID != selection?.id {
      c.selectedID = selection?.id
      c.targets = ((selection?.samples ?? []) + (selection?.path ?? [])).map {
        ($0, $0.mm(series.spacing) - mesh.gridOffset)
      }
      c.overlay?.removeFromParentNode()
      c.surface?.opacity = selection == nil ? 1 : 0.22
      if let selection, let node = c.surface {
        let overlay = SCNNode()
        let color: SceneColor = selection.shape == .rounded ? .systemOrange : .systemCyan
        let samples = selection.samples.map { $0.mm(series.spacing) - mesh.gridOffset }
        let dots = Self.primitive(samples, lines: false, color: color)
        overlay.addChildNode(dots)
        if selection.path.count > 1 {
          let path = selection.path.map { $0.mm(series.spacing) - mesh.gridOffset }
          overlay.addChildNode(Self.primitive(path, lines: true, color: .yellow))
        }
        node.parent?.addChildNode(overlay)
        c.overlay = overlay
      }
    }
    if changed || c.location != marker {
      c.location = marker
      c.pin?.removeFromParentNode()
      if let marker {
        let pin = SCNNode(geometry: SCNSphere(radius: CGFloat(mesh.radius) * 0.012))
        pin.geometry?.firstMaterial = Self.material(.systemPink)
        pin.simdPosition = marker.mm(series.spacing) - mesh.gridOffset
        pin.renderingOrder = 102
        view.scene?.rootNode.addChildNode(pin)
        c.pin = pin
      }
    }
    c.surface?.geometry?.firstMaterial?.fillMode = wireframe ? .lines : .fill
    if changed || c.orientation != orientation || c.reset != reset {
      view.defaultCameraController.stopInertia()
      let distance = mesh.radius / tan(Float.pi * 35 / 360) * 1.15
      let unit: SIMD3<Float>
      switch orientation {
      case .perspective: unit = simd_normalize(SIMD3<Float>(0.9, -1.3, 0.75))
      case .axial: unit = SIMD3<Float>(0, 0, 1)
      case .coronal: unit = SIMD3<Float>(0, -1, 0)
      case .sagittal: unit = SIMD3<Float>(1, 0, 0)
      }
      c.camera?.simdPosition = unit * distance
      c.camera?.camera?.zNear = Double(max(mesh.radius * 0.001, 0.0001))
      c.camera?.camera?.zFar = Double(distance + mesh.radius * 100)
      if let camera = c.camera {
        let up = orientation == .axial ? SCNVector3(0, -1, 0) : SCNVector3(0, 0, 1)
        camera.look(at: SCNVector3Zero, up: up, localFront: SCNVector3(0, 0, -1))
      }
      view.defaultCameraController.pointOfView = c.camera
      c.orientation = orientation
      c.reset = reset
    }
  }
  private static func material(_ color: SceneColor) -> SCNMaterial {
    let material = SCNMaterial()
    material.lightingModel = .constant
    material.diffuse.contents = color
    material.readsFromDepthBuffer = false
    material.writesToDepthBuffer = false
    return material
  }
  private static func primitive(_ points: [SIMD3<Float>], lines: Bool, color: SceneColor) -> SCNNode
  {
    let vertices = points.map { SCNVector3($0.x, $0.y, $0.z) }
    let source = SCNGeometrySource(vertices: vertices)
    let ids: [Int32] =
      lines
      ? (1..<vertices.count).flatMap { [Int32($0 - 1), Int32($0)] }
      : vertices.indices.map { Int32($0) }
    let elements = SCNGeometryElement(indices: ids, primitiveType: lines ? .line : .point)
    if !lines {
      elements.pointSize = 2.2
      elements.minimumPointScreenSpaceRadius = 1.6
      elements.maximumPointScreenSpaceRadius = 4
    }
    let shape = SCNGeometry(sources: [source], elements: [elements])
    shape.materials = [material(color)]
    let node = SCNNode(geometry: shape)
    node.renderingOrder = lines ? 101 : 100
    return node
  }
  @MainActor final class Coordinator: NSObject {
    var pickAction: ((SIMD3<Float>) -> Void)?
    var pickOverlay: ((GridPoint) -> Void)?
    var targets: [(GridPoint, SIMD3<Float>)] = []
    var selectedID: Int?
    var location: GridPoint?
    weak var pin: SCNNode?
    weak var overlay: SCNNode?
    @objc func pick(_ sender: SceneTap) {
      guard let scene = sender.view as? SCNView else { return }
      let click = sender.location(in: scene)
      // The highlighted points draw through the contextual surface. Pick visible
      // overlays first, breaking equal screen distances by depth.
      var closest: GridPoint?
      var best: CGFloat = 36
      var depth: CGFloat = 1
      for (point, v) in targets {
        let screen = scene.projectPoint(SCNVector3(v.x, v.y, v.z))
        let dx = CGFloat(screen.x) - click.x
        let dy = CGFloat(screen.y) - click.y
        let distance = dx * dx + dy * dy
        if screen.z >= 0 && screen.z <= 1
          && (distance < best || (distance == best && CGFloat(screen.z) < depth))
        {
          closest = point
          best = distance
          depth = CGFloat(screen.z)
        }
      }
      if let closest {
        pickOverlay?(closest)
        return
      }
      guard
        let hit = scene.hitTest(
          sender.location(in: scene), options: [.searchMode: SCNHitTestSearchMode.all.rawValue]
        ).first(where: { $0.node === surface })
      else { return }
      let v = hit.localCoordinates
      pickAction?(SIMD3(Float(v.x), Float(v.y), Float(v.z)))
    }
    var meshID: UUID?
    var surface: SCNNode?
    var camera: SCNNode?
    var orientation: SurfaceOrientation?
    var reset = -1
  }
}
