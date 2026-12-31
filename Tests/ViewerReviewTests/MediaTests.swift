import AVFoundation
import ViewerKit
import XCTest

@testable import ImagingViewer

final class MediaTests: XCTestCase {
  @MainActor func testAtlas() async throws {
    let geometry = try await AnatomyAtlas.load(
      AtlasPanel.folder.appendingPathComponent("z-anatomy-musculoskeletal.glb"))
    XCTAssertGreaterThan(geometry.parts.count, 100)
    XCTAssertFalse(geometry.structures(visibleLayers: [0]).isEmpty)
    XCTAssertFalse(geometry.structures(visibleLayers: [1]).isEmpty)
    let node = try XCTUnwrap(geometry.parts.first?.node)
    let scene = AtlasScene.make(geometry, Set(0...5), node)
    XCTAssertTrue(scene.rootNode.childNodes.contains { $0.geometry != nil })
    XCTAssertTrue(scene.rootNode.childNodes.contains { $0.camera != nil })
  }

  @MainActor func testSphericalBrushRoundTrip() async throws {
    let m = Studio()
    m.study = try await Study.samples()
    m.select(0)
    await m.maskTask?.value
    let store = try XCTUnwrap(m.store)
    let p = GridPoint(110, 80, m.xyz[2])
    let stale = store.maskSnapshot()
    m.choose(.brush)
    m.spherical = true
    m.sphereRadius = 6
    m.edit([CGPoint(x: 110, y: 80)])
    await m.stampTask?.value
    await m.maskTask?.value
    let z = p.z
    XCTAssertTrue(m.display.segment)
    XCTAssertEqual(store.maskSlice(z - 1)?[80 * 224 + 110], 1)
    XCTAssertEqual(store.maskSlice(z + 1)?[80 * 224 + 110], 1)
    XCTAssertEqual(store.document.version, 2)
    let saved = try store.encoded()
    let expected = store.maskData()
    do {
      _ = try await m.study?.sphere(0, center: p, radiusMM: 6, erase: true, snapshot: stale)
      XCTFail("Stale snapshot accepted")
    } catch ViewerError.invalid {}
    let plane = try await m.study?.axialMask(series: 0, index: z + 1)
    XCTAssertEqual(plane, store.maskSlice(z + 1))
    m.choose(.erase)
    m.stamp(GridPoint(p.x, p.y, z))
    await m.stampTask?.value
    await m.maskTask?.value
    XCTAssertFalse(store.hasPaint)
    store.undo()
    XCTAssertEqual(store.maskData(), expected)
    store.undo()
    XCTAssertFalse(store.hasPaint)
    store.redo()
    XCTAssertEqual(store.maskData(), expected)
    store.redo()
    XCTAssertFalse(store.hasPaint)
    try store.load(saved, expectedSeriesUID: store.document.seriesUID)
    XCTAssertEqual(store.maskData(), expected)
  }

  func testMovieDecode() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("synthetic.mp4")
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64,
      ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
      ])
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? ViewerError.invalid }
    writer.startSession(atSourceTime: .zero)
    for i in 0..<4 {
      var buffer: CVPixelBuffer?
      CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
      let pixels = try XCTUnwrap(buffer)
      CVPixelBufferLockBaseAddress(pixels, [])
      memset(CVPixelBufferGetBaseAddress(pixels)!, Int32(40 * i), CVPixelBufferGetDataSize(pixels))
      CVPixelBufferUnlockBaseAddress(pixels, [])
      for _ in 0..<200 where !input.isReadyForMoreMediaData {
        try await Task.sleep(for: .milliseconds(5))
      }
      guard adaptor.append(pixels, withPresentationTime: CMTime(value: Int64(i), timescale: 4))
      else { throw ViewerError.invalid }
    }
    input.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else { throw writer.error ?? ViewerError.invalid }
    var movie = try Data(contentsOf: url)
    if movie.count % 2 != 0 { movie.append(0) }
    var d = try SecondaryCapture.encode(
      rgba: Data(repeating: 255, count: 64 * 64 * 4), width: 64, height: 64)
    let old = try XCTUnwrap(d.range(of: Data("1.2.840.10008.1.2.1\0".utf8)))
    let syntax = Data("1.2.840.10008.1.2.4.102\0".utf8)
    d[old.lowerBound - 2] = UInt8(syntax.count)
    let length = d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 140, as: UInt32.self) }
    d.replaceSubrange(140..<144, with: withUnsafeBytes(of: (length + 4).littleEndian, Array.init))
    d.replaceSubrange(old, with: syntax)
    let rows = try XCTUnwrap(d.range(of: Data([40, 0, 16, 0, 85, 83])))
    d.insert(contentsOf: [40, 0, 8, 0, 73, 83, 2, 0, 52, 32], at: rows.lowerBound)
    let tag = try XCTUnwrap(d.range(of: Data([224, 127, 16, 0, 79, 66])))
    d.removeSubrange(tag.lowerBound...)
    d.append(contentsOf: [
      224, 127, 16, 0, 79, 66, 0, 0, 255, 255, 255, 255, 254, 255, 0, 224, 0, 0, 0, 0, 254, 255, 0,
      224,
    ])
    d.append(contentsOf: withUnsafeBytes(of: UInt32(movie.count).littleEndian, Array.init))
    d.append(movie)
    d.append(contentsOf: [254, 255, 221, 224, 0, 0, 0, 0])
    let file = folder.appendingPathComponent("synthetic.dcm")
    try d.write(to: file)
    let study = try await Study.open([file])
    XCTAssertTrue(study.catalog.series[0].video)
    let payload = try await study.movie(0)
    XCTAssertEqual(payload, movie)
    let loader = MovieBytes(payload)
    defer { withExtendedLifetime(loader) {} }
    let asset = loader.asset()
    let playable = try await asset.load(.isPlayable)
    XCTAssertTrue(playable)
    let generator = AVAssetImageGenerator(asset: asset)
    let frame = try await generator.image(at: CMTime(value: 1, timescale: 4))
    XCTAssertEqual(frame.image.width, 64)
  }
}
