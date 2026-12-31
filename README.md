# OpenHealth Imaging

[![Build](https://github.com/openhealth-fhir/openhealth-swift-imaging-viewer/actions/workflows/build.yml/badge.svg)](https://github.com/openhealth-fhir/openhealth-swift-imaging-viewer/actions/workflows/build.yml)

A local DICOM viewer and annotation editor for macOS 14+ on Apple silicon and Intel, iOS 17+ and iPadOS 17+. SwiftUI and SceneKit share the [Rust imaging engine](https://github.com/openhealth-fhir/openhealth-lib-imaging) with [OpenHealth Web](https://github.com/openhealth-fhir/openhealth-web).

[Download a macOS build](https://github.com/openhealth-fhir/openhealth-swift-imaging-viewer/releases) · [한국어 편집 화면](docs/annotations.png)

![Linked MPR and rendered volume from a synthetic chest phantom](docs/workspace.png)

## iPhone and iPad

Open the folder menu to import DICOM files or a study folder from Files. On iPhone, start with one slice, use the lower slider to navigate and pinch to zoom. Tap the layout control to switch to MPR, a volume or a surface. Tap the sliders icon to adjust the display or find shapes. On iPad, expand the window to keep the series and inspector beside the images. The More menu includes tools, focus mode, undo, edits and exports.

Native Liquid Glass is applied to controls on iOS, iPadOS and macOS 26 and later. Earlier systems use standard materials. The image canvas stays opaque.

## Review a study

Open files or a folder with **⌘O**, or drag them into the window. The viewer starts with synthetic CT, PET, X-ray, MR and angiography examples. Use **Studies** for the follow-up CT pair. The interface follows the system language in English and Korean.

- Choose a series, then scroll or use the arrow keys to step through slices. Click or drag the crosshair to navigate linked planes. Use the play button for frame playback.
- Drag with the window tool to change width and level. Choose a CT preset or automatic window. Compatible series offer a fusion control. MPR, slab projections, MIP and 3D require suitable stack geometry.
- Use **Compare** for matching subjects and modalities. The right pane has independent scrolling, zoom and a series window option. **Link %** maps the relative slice index across stacks. It does not register anatomy or establish a physical correspondence.
- Select the slice counter to jump to a numbered slice (starting at 1). On iPhone and iPad this also opens previous/next controls and playback speed. Manual jumps and scrubbing pause playback.
- Select the measured pixel value for the full ROI statistics, including minimum and maximum, or to clear the measurement.
- Use the probe for a pixel value or drag a circular ROI for mean, standard deviation and count. Distance and area use pixel units when calibration is unavailable.
- Choose **Surface** to orbit a threshold or mask surface, inspect its wireframe and export a binary STL. The surface uses the local volume grid.

## Atlas, 3D editing and video

- Open **Anatomy atlas** from the Mac toolbar or the mobile Open menu. Toggle anatomical layers, search for a structure, isolate it and orbit or zoom. The bundled [Z-Anatomy reference](imaging/public/atlas/NOTICE.txt) is separate from patient data. The GLB adaptation and its rendered illustrations are CC BY-SA 4.0 with upstream BodyParts3D attribution. See the atlas info button for credits.
- For a spatial stack choose the mask brush or eraser, then **3D sphere**. Adjust the radius in millimeters. Release on the axial image or apply at the crosshair. A single undo reverses the whole sphere. Saving a volume stroke uses version 2 of the edits format. This viewer also reads version 1.
- Open an encapsulated MP4 DICOM file or select a video in a mixed study. Native playback controls use an in-memory stream. Supported codecs depend on AVFoundation. Video does not expose spatial editing or cited-frame navigation.

## Workstation tools on Mac

- **File → Add prior study** appends local studies without replacing existing edits. Check the patient and modality before using Compare.
- **Viewer → Browse folder** indexes up to 100,000 files and opens one group at a time. Check the unclassified count. Select a DICOMDIR file directly to follow its local references. The 4,096-file load limit still applies per open.
- **Viewer → Viewer shortcuts** assigns Control–Shift–Command or Control–Option letters to tools, analysis, playback, crosshairs and volume. Picking a used key swaps assignments. Pinch or Option-scroll over a slice to zoom around the pointer.
- **Display** offers VOI functions, color adjustments, range-limited MIP and a ray-cast or mesh volume. Mesh lighting, smoothing and wireframe affect the viewport. The separate Surface workspace controls its own STL.
- **Edits** lets you revise point coordinates and translate a mark in one undo step. **Stats** summarizes source pixels across an axial interval. A box, inscribed ellipse or closed freehand polygon (3–256 points) uses the same pixel coordinates on each slice. ROI means include the entire region. Counts in range use inclusive thresholds initialized from the volume. Preview the first slice, export CSV, or use two or more spatial slices for local ROI volume and STL. STL coordinates are local to the cropped grid.
- Export the source axial frame as scalar Float32 little-endian or RGB8 RAW, grayscale value text, or PGM using the series window. **DICOM file tools** uses a separate file selection for ZIP, MP4 or PDF extraction and editing a top-level text tag in a new copy. It preserves other identifiers. Never treat this as anonymization.

## Embed on macOS

Link the SwiftPM product `ImagingViewerUI` and import `ImagingViewer`. Present `EmbeddedImagingViewer()` for independent local files. For a chart, call `WorkstationStudy.load(study:series:instances:frame:fetch:)` with verified UIDs and an authenticated byte provider, then present `EmbeddedImagingViewer(source:)` using a sheet keyed by the result ID. A frame is one-based and requires one SOP instance. Cancel pending work and dismiss on patient or session change. The host owns access control.

## Desktop reading tools

On macOS choose the grid icon or **⌘G** for a 2 × 2 or 3 × 3 contact sheet of adjacent axial slices. Page through the stack and select a tile to return to its source. **⇧⌘F** toggles focus mode. The displayed frame controls the window and rotation labels. Playback waits for the selected plane to render.

![Adjacent slices in a synthetic series](docs/contact-sheet.png)

[Comparison of synthetic follow-up studies](docs/compare.png)

In **Edits**, mark a key image at the crosshair, search labels or filter to the current axial slice. Select an annotation to return to it. The pencil changes a note and shifts the original points by a pixel offset. Undo restores both changes in one step. Changes belong to the sidecar and never overwrite DICOM pixels.

## Inspect CT and MR structures in 3D

Select a grayscale CT or MR stack with spatial geometry. Open **Find in 3D**, set the intensity range and choose **Find shapes**. Only the sample stacks have preset search ranges. Other studies start from the display window. MR intensities are sequence dependent.

Choose a result to see its source voxels on a translucent 3D surface. Cyan highlights an elongated component and orange highlights a rounded component. The yellow line follows adjacent voxels through an elongated object. It is an approximate route, not a vessel centerline or a full branch tree. Scrub along the path or click the overlay to locate a point in all three MPR planes. **Add axial marker** saves a reference in the current editing session. Use **Save edits** to keep it.

With the crosshair tool, click a volume projection to select its first threshold hit, or a MIP to select the peak sample. Surface picking maps the displayed triangle back to the nearest source voxel. All coordinates use the source grid. The interface counts from one. The library uses zero-based coordinates.

![Linked planes on the synthetic CT sample](docs/structure-review.png)

[View a synthetic MR angiography example](docs/mra-review.png)

The search uses six-connected regions and physical-coordinate moments. It examines components of 12 to 200,000 voxels and lists up to 24 shape matches by volume. The displayed spans are axis-aligned bounds. The volume measures thresholded voxels. Nearby structures can merge, and an object can split across the threshold. The search is a geometric review aid. It cannot identify anatomy, diagnose nodules, exclude disease or replace clinical assessment. See the [review checks](docs/review.md).

## Edit without replacing source images

Draw axial lines, three-point angles, boxes, labels, freehand paths or mask strokes. Undo and redo are per series. **⌘S** saves a separate `.ohmarks` JSON file. Reopen the original series and use **Load edits** to restore it. The importer checks the ordered series fingerprint and grid geometry. Series without stable identifiers support session-only editing.

For a reconstructed stack, brush changes on one axial slice transfer only that slice to the engine. Changes spanning multiple slices and replacement of an existing mask use a full refresh. The engine still allocates a volume for reconstruction. Switching series releases the previous reconstruction and retains its sparse edits. Opening another study resets the annotation text and waits for its own frames before allowing playback.

PNG and DICOM Secondary Capture exports contain rendered pixels, including any active mask overlay. Vector notes stay in the edits file. Secondary Capture creates a new RGB instance without source patient fields, original intensity values or calibration. Pixel content and notes can still identify a person. Review exports before sharing.

## Build from source

Use Xcode, Rust stable and a recursive checkout.

```sh
git clone --recurse-submodules https://github.com/openhealth-fhir/openhealth-swift-imaging-viewer.git
cd openhealth-swift-imaging-viewer
rustup target add aarch64-apple-darwin x86_64-apple-darwin
bash scripts/engine.sh
swift test
swift run ImagingViewer
```

For the iOS app, use Xcode 26+ on Apple silicon. From the same checkout, build the combined framework before opening the checked-in project. The macOS-only engine command above replaces the framework, so repeat the combined build if switching back to iOS.

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
bash scripts/engine.sh --apple
open Mobile/OpenHealthMobile.xcodeproj
```

Choose **OpenHealthMobile** and an Apple silicon simulator. For a physical device, select a signing team and a unique bundle identifier in Xcode. Run `bash scripts/mobile.sh` to compile both unsigned Release targets. No App Store or TestFlight build is included. Developer ID distribution also uses the combined framework and needs all four Rust targets.

The Build workflow creates an ad hoc signed universal ZIP with `bash scripts/package.sh`. For a Developer ID release, set `SIGN_ID` and `NOTARY_PROFILE` in a local signing environment and run `bash scripts/distribute.sh`. It notarizes and staples both the app and disk image.

## Scope

This preview is for evaluation with synthetic or appropriately authorized data. It has no clinical validation or diagnostic clearance. Check skipped files and calibration before interpreting measurements. Imports are limited to 4,096 files and 128 MiB per file, with additional decoder and editing memory limits. Standalone PACS networking and DICOM SEG/SR export are outside this release. No server or remote analysis service is required.
