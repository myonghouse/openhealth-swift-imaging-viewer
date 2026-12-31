// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "OpenHealthViewer",
  platforms: [.macOS(.v14), .iOS(.v17)],
  products: [
    .executable(name: "ImagingViewer", targets: ["ImagingViewerApp"]),
    .library(name: "ImagingViewerUI", targets: ["ImagingViewer"]),
    .library(name: "ViewerKit", targets: ["ViewerKit"]),
  ],
  dependencies: [.package(name: "OpenHealthImaging", path: "imaging/apple")],
  targets: [
    .target(
      name: "ViewerKit",
      dependencies: [.product(name: "OpenHealthImaging", package: "OpenHealthImaging")]),
    .target(name: "ImagingViewer", dependencies: ["ViewerKit"]),
    .executableTarget(name: "ImagingViewerApp", dependencies: ["ImagingViewer"]),
    .testTarget(name: "ViewerKitTests", dependencies: ["ViewerKit"]),
    .testTarget(name: "ViewerReviewTests", dependencies: ["ViewerKit", "ImagingViewer"]),
  ])
