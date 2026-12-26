# OpenHealth Imaging

[![Build](https://github.com/myonghouse/openhealth-swift-imaging-viewer/actions/workflows/build.yml/badge.svg)](https://github.com/myonghouse/openhealth-swift-imaging-viewer/actions/workflows/build.yml)

A local DICOM viewer and annotation editor for macOS 14 or later on Apple silicon and Intel. SwiftUI and SceneKit share the [Rust imaging engine](https://github.com/myonghouse/openhealth-lib-imaging) with [OpenHealth Web](https://github.com/myonghouse/openhealth-web).

[Download a macOS build](https://github.com/myonghouse/openhealth-swift-imaging-viewer/releases) · [한국어 편집 화면](docs/annotations.png)

![Linked MPR and rendered volume from a synthetic chest phantom](docs/workspace.png)

## Review a study

Open files or a folder with **⌘O**, or drag them into the window. The viewer starts with synthetic CT, PET, X-ray, MR and angiography examples. Use **Sample studies** for the follow-up CT pair. The interface follows the system language in English and Korean.

- Choose a series, then scroll or use the arrow keys to step through slices. Click or drag the crosshair to navigate linked planes. Use the play button for frame playback.
- Drag with the window tool to change width and level. Choose a CT preset or automatic window. Compatible series offer a fusion control. MPR, slab projections, MIP and 3D require suitable stack geometry.
- Use **Compare** for series grouped by subject and modality. Each side has independent slice selection. The comparison does not register or align anatomy.
- Use the probe for a pixel value or drag a circular ROI for mean, standard deviation and count. Distance and area use pixel units when calibration is unavailable.
- Choose **Surface** to orbit a threshold or mask surface, inspect its wireframe and export a binary STL. The surface uses the local volume grid.

## Edit without replacing source images

Draw axial lines, three-point angles, boxes, labels, freehand paths or mask strokes. Undo and redo are per series. **⌘S** saves a separate `.ohmarks` JSON file. Reopen the original series and use **Load edits** to restore it. The importer checks the ordered series fingerprint and grid geometry. Series without stable identifiers support session-only editing.

PNG and DICOM Secondary Capture exports contain rendered pixels, including any active mask overlay. Vector notes stay in the edits file. Secondary Capture creates a new RGB instance without source patient fields, original intensity values or calibration. Pixel content and notes can still identify a person. Review exports before sharing.

## Build from source

Use Xcode, Rust stable and a recursive checkout.

```sh
git clone --recurse-submodules https://github.com/myonghouse/openhealth-swift-imaging-viewer.git
cd openhealth-swift-imaging-viewer
rustup target add aarch64-apple-darwin x86_64-apple-darwin
bash scripts/engine.sh
swift test
swift run ImagingViewer
```

The Build workflow creates an ad hoc signed universal ZIP with `bash scripts/package.sh`. For a Developer ID release, set `SIGN_ID` and `NOTARY_PROFILE` in a local signing environment and run `bash scripts/distribute.sh`. It notarizes and staples both the app and disk image.

## Scope

This preview is for evaluation with synthetic or appropriately authorized data. It has no clinical validation or diagnostic clearance. Check skipped files and calibration before interpreting measurements. Imports are limited to 4,096 files and 128 MiB per file, with additional decoder and editing memory limits. Encapsulated video playback, PACS networking and DICOM SEG/SR export are outside this release. No server or remote analysis service is required.
