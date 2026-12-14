# Core ML Demo Suite

Six iPhone apps share one Swift 6 project for iOS 18 and later. Each app runs its model locally as the video plays.

| Scheme | Model | What you’ll see |
|---|---|---|
| RFDETRNano | Roboflow RF-DETR Nano FP16 | Detect people, bags and umbrellas offline from the first launch |
| ObjectDetection | YOLOv3 FP16 | The same street video with YOLOv3 labels, confidence scores and boxes |
| DepthEstimation | Depth Anything V2 Small FP16 | Translucent full-frame depth overlay, blue far to yellow near |
| SuperResolution | PiperSR 2x | Matching low-resolution/model-enhanced halves, 144×256 input → 288×512 output |
| SceneSegmentation | Original DETR with a ResNet-50 backbone (FP16) | Full-frame colored semantic masks and class labels |
| ImageTextMatching | OpenAI CLIP ViT-B/32 FP16 | Three descriptions, with the closest image–text match highlighted |

## Setup

1. Install Git LFS and run `git lfs pull` from the repository root. This fetches the [input videos](Media/README.md) and the RF-DETR Nano model.
2. Open [CoreMLDemoSuite.xcodeproj](CoreMLDemoSuite.xcodeproj) in Xcode. Select a scheme from the table above. For a physical iPhone, choose your signing team.
3. Run the app. **`RFDETRNano` works offline immediately.** The other five apps need internet access on first launch to download their models.

### RF-DETR Nano on iPhone 17 Pro

During playback of the bundled street video, the median prediction took **14.1 ms**. Processing the frame and drawing the overlay took **19.6 ms** in total. The rows below measure overlapping parts of the same work.

| Measurement during playback | Median | 95th percentile |
| --- | ---: | ---: |
| Core ML prediction alone | 14.1 ms | 18.7 ms |
| Frame processing, including prediction and box decoding | 17.1 ms | 22.4 ms |
| Frame processing and overlay rendering | 19.6 ms | 25.9 ms |

These measurements come from an instrumented Release build on a physical iPhone 17 Pro running iOS 27.2.1. The run skipped 30 warm-up frames and measured the next 900. The full processing timer started after the video frame was available as a `CGImage` and stopped when the renderer returned. It excludes video decoding and display latency.

A separate test cycled through 20 prepared inputs, calling `MLModel.prediction(from:)` back to back. After 40 warm-up predictions, the next 900 took **7.8 ms** at the median and **8.4 ms** at the 95th percentile. This measures sustained prediction with inputs ready in memory. Use the playback numbers above when estimating work per video frame.

### Compare RF-DETR Nano and YOLOv3

<img src="../docs/gifs/coreml-detection-comparison.gif" width="576" alt="YOLOv3 and RF-DETR Nano detections on identical frames from the street video">

Both apps use `Media/detection.mp4` and the same portrait crop. The comparison above pairs their predictions frame by frame on a Mac. The two schemes have separate bundle IDs, so you can install both on the same phone.

- **`RFDETRNano`** bundles the 53 MiB FP16 model and COCO labels. Xcode compiles it during the build. No Python setup or manual conversion is needed. [Model source and export instructions](Models/README.md#rf-detr-nano)
- **`ObjectDetection`** downloads YOLOv3 FP16 on first launch. [View the original demo recording](../docs/gifs/coreml-object-detection.gif)

The comparison uses thresholds of 0.60 for RF-DETR Nano and 0.40 for YOLOv3. The models score detections differently, so the GIF is useful for comparing box placement and labels. It cannot establish relative accuracy or speed.

The RF-DETR Nano Release build ran offline in the iPhone 17 Pro Simulator with iOS 26.5. All 16 tests passed, including checks for COCO label IDs, box placement, clipping and incompatible output shapes.

### Model downloads

Approximate first-launch downloads are 124 MB for YOLOv3, 50 MB for depth, 1 MB for super-resolution, 86 MB for segmentation and 303 MB for CLIP’s two encoders. Each app verifies the files against the SHA-256 checksums in [ModelStore.swift](Sources/ModelStore.swift), compiles the model and saves it in Application Support for offline use. A failed download can be retried. Video frames stay on the device.

See [segmentation and matching details](NEW-DEMOS.md) for model sources and validation. The optional `scripts/download-models.sh` and `scripts/compile-models.sh` scripts prepare assets for Mac smoke tests.

The checked-in project is generated from `project.yml`. Run `xcodegen generate` after changing file membership, with local media setup completed first.

## Historical EDSR experiment (not used by the apps)

Use a local Python environment; do not install into the system Python:

```sh
uv venv --python 3.11 .venv
uv pip install --python .venv/bin/python torch==2.7.0 coremltools==8.3.0 numpy==1.26.4 pillow==12.3.0
.venv/bin/python scripts/convert-edsr.py
```

The script loads the checkpoint with `weights_only=True` and strict parameter matching. It wraps the upstream 0–1 RGB input and output in Core ML image features, validates shape, and compares a saved-model prediction with PyTorch. The tested conversion's mean absolute difference was 0.202/255 on the deterministic validation input. This checks conversion consistency, not image quality. Coremltools warns that this Torch version is newer than its tested range; the numerical check is therefore important.

## Playback and interpretation

- Video is center-cropped to 9:16 before inference. Outputs and labels are composited onto the exact frame that produced them, with one request in flight and no queued backlog. Slow inference reduces displayed frame rate; it does not generate interpolated results.
- Portrait compositing is 720×1280. The iPhone screen fills via aspect-fill, matching the earlier Vision demo style.
- `RFDETRNano` resizes the portrait crop to 384×384 RGB, normalizes each channel and passes a float32 NCHW tensor to Core ML. It applies a sigmoid to the class logits, keeps scores above 0.60, maps sparse COCO IDs from the export metadata and converts normalized center boxes to the overlay coordinate system. The detector needs no non-maximum suppression. Compare visually with YOLOv3 at its original 0.40 cutoff. These confidence scales differ and the clip has no accuracy annotations.
- `ObjectDetection` uses Vision to run the YOLOv3 Core ML model and return labeled boxes for COCO classes.
- Depth uses the model's fixed 518×392 input with a stretch from the portrait crop, then restores the map to the display aspect. This can affect quality. Depth is normalized independently per frame: colors express relative near/far, **not meters**, and may change between frames.
- PiperSR receives a deliberately reduced 144×256 frame padded sideways to its 256×256 input. The padding is removed from the 512×512 result, producing a 288×512 portrait image without stretching. Both comparison halves originate from that same reduced image. The left is ordinary display upscaling; the right is model-enhanced, not the untouched high-resolution original. Super-resolution cannot guarantee recovery of true missing details. The required ModelPiper credit is rendered in the comparison view.
- Inference and model loading run on an actor, off the UI thread. Device compute units are `.all`; Simulator uses `.cpuOnly`. Scene inactivity pauses playback and invalidates pending results.

## Earlier validation record (September 6, 2026)

This records the original three apps. Current DETR/CLIP verification is in [NEW-DEMOS.md](NEW-DEMOS.md). The subsequent twelve-test iPhone run supersedes the earlier locked-phone test attempt below.

- All three iOS Simulator targets build successfully.
- The same model-processing implementation ran on macOS against three real video frames per model. Detection returned objects; depth produced non-flat finite maps; PiperSR produced the expected image dimensions. The public download/compile/cache-only path succeeded, and output images were visually inspected.
- XCTest cases cover portrait cropping, coordinate conversion, depth-map validity/color mapping, pinned URLs, and offline cache behavior. Compilation and execution are separate checks; do not infer test execution from an app build.
- Release builds of all three targets are installed on the iPhone 17 Pro (iOS 26.6.1). PiperSR downloaded on the phone and produced 180+ processed frames; its rendered comparison was visually reviewed. Depth produced a processed frame with `--offline-models`, confirming use of its saved model without downloads. Full review of the new forest overlay and cache-only relaunches of the other targets still require the phone to remain unlocked.
- Eight XCTest cases passed before the PiperSR/overlay update. The latest rerun is waiting for the locked phone; do not treat it as a new passing run. macOS inference times are not phone performance measurements.
- Depth now uses a portrait forest-walk clip. Street footage remains a temporary local input for detection and super-resolution. No final presentation recordings have been made for this suite.

For a repeatable macOS model smoke check:

```sh
xcrun swiftc -swift-version 6 -parse-as-library Sources/DemoKind.swift Sources/ModelProcessor.swift Sources/RFDETR.swift Sources/ModelStore.swift Sources/SemanticMask.swift Sources/TextMatching.swift scripts/SmokeCheck.swift -o /tmp/coreml-smoke
/tmp/coreml-smoke "$PWD" /tmp/coreml-smoke-images --download
```

The smoke script covers the five download-based demos. The `--download` check exercises the app's downloader/compiler and verifies a subsequent cache-only load with networking disabled in the store, including CLIP's text encoder. Omitting that flag uses locally compiled models. `runtime-status.txt` in each app's Documents directory records a periodic frame count, processing measurement, semantic class names and text-match scores for device verification; it contains no frames.

Launch with `--offline-models` to prohibit model downloads and test the saved cache. `--capture-preview` saves one rendered frame after 30 successful frames for visual QA; it is off by default.

See [model sources and licenses](Models/README.md). Source code is MIT except where third-party notices apply; model weights and media retain their own terms.

## Earlier validation record (September 7, 2026)

Before RF-DETR Nano was added, all five download-based targets built and all 14 tests passed on the iOS 26.5 Simulator. Their model processors also passed native macOS smoke checks on three real video frames each.
