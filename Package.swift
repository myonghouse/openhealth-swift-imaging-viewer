// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "OpenHealthViewer",
  platforms: [.macOS(.v14), .iOS(.v17)],
  products: [
    .executable(name: "ImagingViewer", targets: ["ImagingViewer"]),
    .library(name: "ViewerKit", targets: ["ViewerKit"]),
  ],
  dependencies: [.package(name: "OpenHealthImaging", path: "imaging/apple")],
  targets: [
    .target(
      name: "ViewerKit",
      dependencies: [.product(name: "OpenHealthImaging", package: "OpenHealthImaging")]),
    .executableTarget(name: "ImagingViewer", dependencies: ["ViewerKit"]),
    .testTarget(name: "ViewerKitTests", dependencies: ["ViewerKit"]),
    .testTarget(name: "ViewerReviewTests", dependencies: ["ViewerKit", "ImagingViewer"]),
  ])
