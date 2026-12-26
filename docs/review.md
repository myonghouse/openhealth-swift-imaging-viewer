# Viewer review

The baseline is the public 0.1.0 release at `fd90530`. Synthetic tests exercise the UI model directly, including calls that the interface normally prevents. Thirteen of twenty new test cases failed on that baseline. Several cases cover the same underlying problem.

| Area | Five checks | Outcome |
| --- | --- | --- |
| Geometry | Plane corners, pan and zoom inversion, anisotropic spacing, projection probe rejection, slab sampling | Projection and slab guards added |
| Editing | Empty erasure replay, branching history, wrong-series load, final voxel removal, undo without edits | Fixed replay, series binding and empty state |
| Performance and cancellation | Rapid probe requests, cancelled projections, series changes during masking, empty buffers, annotation-only undo | Released empty buffers and avoided redundant volume uploads |
| Interaction | Reset, tool switch, walking slices during angle capture, cine while probing, per-series edits | Cleared pending measurements and cancelled stale work |
| Distribution | Public download checksum, DMG acceptance, application acceptance, CPU slices, version and installation layout | All five checks passed for the published 0.1.0 DMG on a second Mac |

## Additional checks for 3D review

The synthetic CT pair contains two different sizes of a round object at the same location. Tests check localization in both scans and a connected path through an elongated component. The MR angiography fixture checks that path steps share voxel faces. Further tests cover a line, mesh offsets, rotated MIP rays, volume hits and misses, single-frame mask tinting, cancellation and navigation between series. The review uses no patient records.

Run `swift test` after building the engine. The review target tests the application state and the library target tests the source grid, editing, image and mesh code. The synthetic results cannot establish sensitivity, specificity, performance in clinical studies or suitability for diagnosis.
