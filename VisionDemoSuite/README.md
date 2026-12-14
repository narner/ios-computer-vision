# Vision Demo Suite

Four iPhone targets: OCR, Codes, BodyPose, and Segmentation. Swift 6 strict concurrency; iOS 18+.

## Presentation behavior

The apps autoplay and loop bundled, real video. The screen contains only the video and Vision results: no titles, buttons, status bar, timing display, or navigation. Portrait output is 1080×1920, except Codes uses its source's native 720×1280 to avoid unnecessary upscaling during live capture. Segmentation draws a translucent purple mask over the person in the original footage. It does not replace the background or use a split view.

Vision runs on a dedicated actor. Playback reads the current video frame at display time and never queues analysis frames. Stale results expire after 500 ms. Only one analysis request runs at a time. A replay resets state and invalidates old results. Detection is performed during playback, not precomputed.

## Build

The four input videos are included in [Media](Media/README.md) via Git LFS; run `git lfs pull` after cloning. Open `VisionDemoSuite.xcodeproj` and select a scheme. Choose a signing team to run on a physical iPhone. No signing is necessary for Simulator.

The project is reproducible with `xcodegen generate` from `project.yml` (XcodeGen 2.46). Regenerate after adding source/media files. The project itself is included, so XcodeGen is not necessary merely to open/build it.

## Record without visible UI

Add `--record` to the scheme's launch arguments. A silent H.264 portrait movie is saved in the app's Documents directory. The first loop warms up Vision; recording starts on the next loop and finishes after ten seconds or the end of that loop. Output timestamps use wall-clock time, preserving actual playback and inference responsiveness.

Codes displays each analyzed video frame together with its own QR results, never a new frame with older geometry. Four-corner outlines follow perspective; numbered results show complete decoded payloads. Processing can limit the displayed frame rate in Simulator. There are no precomputed or interpolated detections.

New recordings remain under a hidden pending filename until encoding completes. Export requires at least three nonempty analysis results younger than 500 ms and no Vision errors during the recording. This is a basic validity check, not a substitute for visual review. Canceled recordings are discarded.

Retrieve Simulator recordings with `scripts/collect-recordings.sh DEVICE_ID DESTINATION`. Run each target separately to avoid competing for compute resources. Older recordings made before the validity guard was introduced must not be treated as verified output.

The collector selects only `*-live-verified-*.mp4` files created by the guarded export path. After reviewing all four recordings, run `bash scripts/assemble-grid.sh RECORDINGS OUTPUT` to make a portrait 2×2 grid and a 1920×1080 four-across Keynote movie. Assembly does not perform analysis or add overlays, and refuses to overwrite existing outputs.

## Simulator compatibility

The Codes target uses Vision barcode request revision 1 only in Simulator. On the tested iOS 26.0 runtime, revisions 2–4 cannot create their default inference context; explicitly selecting CPU returns no detections even for a known-valid QR fixture. Revision 1 decodes that fixture. Physical devices retain Vision's current default revision. This Simulator path is intended for QR codes, not as a compatibility claim for every modern barcode symbology.

## Current validation status

All four targets have been installed on an iPhone 17 Pro running iOS 26.6.1. OCR, body pose, and segmentation were visually reviewed in device screen recordings. The current parcel QR footage decodes on that device, but its framing is not the final presentation choice. These are manual observations, not automated device-test results.

Ten tests cover crop geometry, coordinate conversion, mask transparency, recording validity, known QR decoding, real QR footage, QR corner geometry, scene pause/resume, overlapping loads, and stop/reload lifecycle behavior. The real-footage test depends on the supplied `codes.mp4`: the current parcel clip does not decode with the Simulator's legacy barcode request and is a known failing case there.

iOS 26.5 Simulator reports `Missing weights path cnn_human_pose.espresso.weights` when initializing body pose. Explicit CPU configuration does not supply missing model files. Use a physical iPhone for this demonstration. Do not mistake raw playback without a skeleton for a successful pose demonstration.

On the tested iOS 26.0 Simulator, person segmentation with CPU selection and balanced quality fails with `Foundation._GenericObjCError`. Fast quality returns an all-zero mask for the bundled person footage; a non-nil mask is therefore not proof of successful segmentation. The app retains balanced quality for device validation.

Balanced segmentation still fails in the tested Simulator configuration after the faster frame-conversion change. Use a physical iPhone for the segmentation demonstration.

Diagnostics are in the unified log under subsystem `VisionDemoSuite`; errors are deliberately kept out of presentation footage. A recording alone is not proof that Vision succeeded—verify the results and logs.

## Media credits

See [Media/SOURCES.md](Media/SOURCES.md). The prepared stock clips are included under their Pexels license; presentation recordings are not. The repository's MIT license covers code, not third-party media.

## September 7 validation

All four iPhone targets build. Nine of ten tests pass on the iOS 26.5 Simulator; the parcel QR test remains failing (0/12 sampled frames decoded). A native macOS check decoded 9/12 frames from the same clip. The test requires a decoded payload across the clip, allowing unreadable individual frames.
