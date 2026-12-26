import AppKit
import SceneKit
import SwiftUI
import ViewerKit

struct SurfaceView: View {
  let data: Data
  @State private var mesh: SurfaceMesh?
  @State private var failure: String?
  @State private var wireframe = false
  @State private var view = SurfaceOrientation.perspective
  @State private var reset = 0
  var body: some View {
    ZStack(alignment: .topLeading) {
      Color(red: 0.035, green: 0.05, blue: 0.075)
      if let mesh {
        SurfaceCanvas(mesh: mesh, wireframe: wireframe, orientation: view, reset: reset)
        VStack(alignment: .leading, spacing: 8) {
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
            .help(tr("Fit surface", "표면 맞춤"))
          }
          HStack(spacing: 8) {
            Picker(tr("Orientation", "방향"), selection: $view) {
              ForEach(SurfaceOrientation.allCases) { item in
                Text(item.label).tag(item)
              }
            }.pickerStyle(.segmented).frame(maxWidth: 290)
            Toggle(tr("Wireframe", "와이어프레임"), isOn: $wireframe).toggleStyle(.button)
            Spacer()
          }
          Spacer()
          Text(
            tr(
              "Drag to orbit · two-finger drag to pan · scroll to zoom",
              "드래그로 회전 · 두 손가락 드래그로 이동 · 스크롤로 확대")
          )
          .font(.caption).foregroundStyle(.secondary)
        }.padding(14)
      } else if let failure {
        ContentUnavailableView(
          tr("Surface unavailable", "표면을 표시할 수 없습니다"),
          systemImage: "cube", description: Text(failure))
      } else {
        ProgressView(tr("Preparing surface…", "표면 준비 중…")).frame(
          maxWidth: .infinity, maxHeight: .infinity)
      }
    }.preferredColorScheme(.dark)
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

private struct SurfaceCanvas: NSViewRepresentable {
  let mesh: SurfaceMesh
  let wireframe: Bool
  let orientation: SurfaceOrientation
  let reset: Int
  func makeCoordinator() -> Coordinator { Coordinator() }
  func makeNSView(context: Context) -> SCNView {
    let view = SCNView(frame: .zero)
    view.backgroundColor = .clear
    view.allowsCameraControl = true
    view.antialiasingMode = .multisampling4X
    view.preferredFramesPerSecond = 60
    view.isPlaying = false
    view.rendersContinuously = false
    view.defaultCameraController.interactionMode = .orbitTurntable
    view.defaultCameraController.inertiaEnabled = false
    return view
  }
  func updateNSView(_ view: SCNView, context: Context) {
    let c = context.coordinator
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
      material.diffuse.contents = NSColor(srgbRed: 0.80, green: 0.85, blue: 0.86, alpha: 1)
      material.specular.contents = NSColor(white: 0.25, alpha: 1)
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
  final class Coordinator {
    var meshID: UUID?
    var surface: SCNNode?
    var camera: SCNNode?
    var orientation: SurfaceOrientation?
    var reset = -1
  }
}
