# Find in Frame

Tap an object in the live iPhone camera or draw around it, highlight it with **MobileSAM running in Core ML**, then **Cut Out → Copy / Share**. The cutout contains the captured pixels on a transparent background.

| Select an object | Preview the cutout |
| :---: | :---: |
| <img src="../docs/screenshots/find-in-frame-selection.png" width="280" alt="Find in Frame highlights a drinking glass on a desk with MobileSAM"> | <img src="../docs/screenshots/find-in-frame-cutout.png" width="280" alt="The selected glass isolated in the cutout preview with Copy and Share controls"> |

The two converted model packages and prompt-encoder weights total approximately **24 MB**. The current unsigned Debug iPhone app, including the compiled models, is approximately **25 MiB**. No large source-model download or Python conversion is required.

## Run

1. Install the Hugging Face CLI (`hf`), then run `./Scripts/prepare-model.sh` from this directory. It downloads only the pinned MobileSAM Core ML assets; no gated-model approval is required.
2. Open `FindInFrame.xcodeproj`, select your signing team and a physical iPhone running iOS 18 or later, and run `FindInFrame`.
3. Allow camera access. Tap the object you want, wait for its highlight, then tap **Cut Out**. Use **Copy** to paste a PNG into another app, or **Share** to open the system share sheet.

The model is bundled at build time. Once installed, the app requires no network connection for inference. If regenerating the project with XcodeGen, download the model assets first.

## Interaction

- The camera stays live until you tap. That tap captures a high-resolution still photo (preferring a supported resolution up to 13 MP), applies its orientation, and crops it to match the preview. The original photo pixels are retained for the cutout; MobileSAM receives a copy with its longest side limited to 1024 pixels.
- Tap elsewhere on the frozen frame to change the selection. The image encoder result is reused, so subsequent selections only need the prompt encoder and mask decoder.
- Choose **Draw outline** to freeze a high-resolution photo, then trace around the object. Lifting your finger closes the drawing and asks MobileSAM to refine the selection. The enclosing rectangle of the outline is used as a box prompt; the cutout follows the predicted object edges, not the hand-drawn polygon. Redraw to change the selection, or switch back to **Tap**.
- **Live camera** clears the selection and returns to the camera feed.
- Core ML predictions are serialized off the main actor. Canceled or superseded results cannot replace a new selection.
- Masks stay at model resolution. Hit-testing maps into the original photo, and cutting out allocates only the selected bounds at original resolution. The highlight uses a smaller display buffer; cutouts retain transparency.
- This is point- and box-prompted segmentation. It does not accept text prompts and does not continuously track the selected object.
- Camera frames are not uploaded or saved to Photos. Copy/share happen only when the user taps those actions.

## Models and runtime

- Model conversion: [mlboydaisuke/MobileSAM-CoreML](https://huggingface.co/mlboydaisuke/MobileSAM-CoreML/tree/1a87f0e568226d4bb3f32c0b9d5cdda48408e4c4), pinned to revision `1a87f0e568226d4bb3f32c0b9d5cdda48408e4c4`.
- Runtime: [john-rocky/SamKit](https://github.com/john-rocky/SamKit/tree/e6e154cb86eafa56641a2997e806fedbc489dbf5), pinned to revision `e6e154cb86eafa56641a2997e806fedbc489dbf5`; only the `SAMKit` product is linked.
- Upstream model: [MobileSAM](https://github.com/ChaoningZhang/MobileSAM).

The model packages are compiled by Xcode. The app uses the conversion's `.all` compute-unit configuration. The model files are ignored by Git and can be restored with the download script.

## Validation

- Run `swift test` for portable geometry and gesture-state regressions, including interrupted drawings, bounded long strokes, mask scaling, orientation, and transparent cutouts.
- Run the `FindInFrame` test scheme in Xcode for real MobileSAM fixture inference, camera lifecycle and cancellation regressions, PNG export, and the repeated high-resolution image-processing diagnostic.
- Run the separate `CameraRehearsal` test scheme on an unlocked physical iPhone. It repeats high-resolution capture and background/resume three times. It requires camera permission and deliberately does not assert which objects are visible.
- `repeatedHighResolutionCutoutsReportFootprint` logs process footprint over 12 synthetic 12MP cutout cycles. Run it alone on the phone when measuring memory; it excludes live camera capture and Core ML and is not a total-app peak-memory benchmark.
- The screenshots above demonstrate selection and the cutout preview on an iPhone. Extended camera alignment, thermal behavior, and actual Messages paste/share still require hands-on rehearsal. Simulator results do not establish phone performance.

## Credits and licenses

Original app code follows the root repository MIT license. MobileSAM and the Core ML conversion are published under Apache-2.0; SAMKit is Apache-2.0. Their respective model/software terms apply. The desk test fixture is the existing `docs/screenshots/mlx-camera.png` presentation screenshot.
