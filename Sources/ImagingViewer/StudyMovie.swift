import AVKit
import SwiftUI
import UniformTypeIdentifiers
import ViewerKit

struct MovieSource: Identifiable {
  let id = UUID()
  let study: Study
  let index: Int
}

/// Serve only the in-memory encapsulated MP4. No temporary movie or remote stream.
final class MovieBytes: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
  let data: Data
  init(_ data: Data) { self.data = data }
  func asset() -> AVURLAsset {
    let asset = AVURLAsset(url: URL(string: "ohmovie://memory/clip.mp4")!)
    asset.resourceLoader.setDelegate(self, queue: DispatchQueue(label: "viewer.movie"))
    return asset
  }
  func resourceLoader(
    _ resourceLoader: AVAssetResourceLoader,
    shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest
  ) -> Bool {
    guard request.request.url?.absoluteString == "ohmovie://memory/clip.mp4" else {
      request.finishLoading(with: ViewerError.invalid)
      return true
    }
    if let info = request.contentInformationRequest {
      info.contentType = UTType.mpeg4Movie.identifier
      info.contentLength = Int64(data.count)
      info.isByteRangeAccessSupported = true
    }
    if let r = request.dataRequest {
      let start = Int(r.currentOffset)
      guard start >= 0, start <= data.count, r.requestedOffset >= 0, r.requestedOffset <= start,
        r.requestedLength >= 0
      else {
        request.finishLoading(with: ViewerError.invalid)
        return true
      }
      let length =
        r.requestsAllDataToEndOfResource
        ? data.count - start
        : min(data.count - start, max(0, r.requestedLength - (start - Int(r.requestedOffset))))
      if length > 0 { r.respond(with: data.subdata(in: start..<(start + length))) }
    }
    request.finishLoading()
    return true
  }
}

struct MovieLibrary: View {
  let source: MovieSource
  var embedded = false
  @State private var selected: Int?
  var body: some View {
    let videos = source.study.catalog.series.indices.filter {
      source.study.catalog.series[$0].video
    }
    let i = selected.flatMap { videos.contains($0) ? $0 : nil } ?? source.index
    VStack {
      if videos.count > 1 {
        Picker(tr("Video", "동영상"), selection: Binding(get: { i }, set: { selected = $0 })) {
          ForEach(videos, id: \.self) { n in
            Text("#\(n+1) · " + source.study.catalog.series[n].label).tag(n)
          }
        }.padding(.horizontal)
      }
      StudyMovie(source: MovieSource(study: source.study, index: i), embedded: embedded).id(
        "\(source.study.id)-\(i)")
    }.onChange(of: source.study.id) { _, _ in selected = nil }
  }
}
struct StudyMovie: View {
  let source: MovieSource
  var embedded = false
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var phase
  @State private var loader: MovieBytes?
  @State private var player: AVPlayer?
  @State private var failed = false
  var body: some View {
    VStack {
      HStack {
        Text(
          tr("DICOM video", "DICOM 동영상") + " · "
            + source.study.catalog.series[source.index].modality
        ).font(.headline)
        Spacer()
        if !embedded { Button(tr("Done", "완료")) { dismiss() } }
      }.padding()
      if phase != .active {
        Color.black
      } else if failed {
        ContentUnavailableView(
          tr("Unable to play this video", "동영상을 재생할 수 없습니다"), systemImage: "video.slash")
      } else if let player {
        VideoPlayer(player: player)
      } else {
        Spacer()
        ProgressView()
        Spacer()
      }
    }
    #if os(macOS)
      .frame(minWidth: 640, idealWidth: 900, minHeight: 450, idealHeight: 660)
    #endif
    .task(id: "\(source.study.id)-\(source.index)-\(phase == .background)") {
      guard phase != .background else { return }
      failed = false
      do {
        let bytes = MovieBytes(try await source.study.movie(source.index))
        try Task.checkCancellation()
        loader = bytes
        let asset = bytes.asset()
        guard try await asset.load(.isPlayable) else { throw ViewerError.invalid }
        try Task.checkCancellation()
        let item = AVPlayerItem(asset: asset)
        let p = AVPlayer(playerItem: item)
        p.allowsExternalPlayback = false
        player = p
        for await status in item.publisher(for: \.status, options: [.initial, .new]).values {
          if status == .failed {
            failed = true
            break
          }
          if status == .readyToPlay { break }
        }
      } catch { if !Task.isCancelled { failed = true } }
    }
    .onChange(of: phase) { _, next in
      if next != .active { player?.pause() }
      if next == .background {
        player?.replaceCurrentItem(with: nil)
        player = nil
        loader = nil
      }
    }
    .onDisappear {
      player?.pause()
      player?.replaceCurrentItem(with: nil)
      player = nil
      loader = nil
    }
  }
}
