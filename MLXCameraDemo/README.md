# Ask the Camera — MLX live vision demo

A native iPhone camera app for the mobile computer vision tour. Ask a question about the scene, or turn on **Live answers** to repeatedly answer that question as the camera view changes. Images are processed locally using SmolVLM2 500M with MLX Swift.

## Run

1. Open `MLXCameraDemo.xcodeproj`, choose the **AskTheCamera** scheme, and select your signing team.
2. Build and run on a physical iPhone (iOS 18+). Use a recent device with sufficient memory; an iPhone 17 Pro is the initial validation target. The Simulator can exercise the UI/coordinator tests but cannot demonstrate the rear camera or establish device MLX performance.
3. Allow camera access. Keep the app open for the first model download and load. The model weights are downloaded from Hugging Face; no API key is needed.
4. Point the rear camera at a few recognizable objects. Use the default “Describe the scene” question, or tap it in the bottom bar to edit it. The play button starts live answers and becomes a stop button while running.
5. After a successful first load, the app opens the saved model directly on later launches. Rehearse after relaunching in airplane mode before presenting offline.

The Xcode project is checked in. To regenerate it with XcodeGen:

```sh
xcodegen generate --spec MLXCameraDemo/project.yml
```

Run that command from the repository root. `Package.resolved` pins the dependency graph; `project.yml` pins MLX Swift LM 2.29.3 and MLX Swift 0.29.1. This example deliberately uses the 2.x APIs rather than tracking breaking changes on `main`.

## Presentation sequence

- Start with a mug, laptop, notebook, and bottle in good light.
- Enter your own question, then tap **Live answers**.
- Edit the question to ask about an object’s position, then move that object while keeping it clearly visible.
- Type a question supplied by the audience.
- Tap Details to reveal the full answer and timing. The camera fills the main screen; questions and diagnostics live in sheets.
- Show answer latency and time to first token, measured from the start of image preparation. These include model processing, but exclude model loading and camera-frame copying.

The model can misidentify objects, miss relationships, and hallucinate. Use real outputs to discuss those limitations. This app does not claim temporal understanding or tracking: each request has one fresh image and a fresh language-model cache.

## How it works

```text
Rear camera → live preview
            → latest frame only → MLXVLM image preparation
                                → SmolVLM2 → answer + thumbnail + timing
```

- `CameraService.swift` configures AVFoundation on a serial queue, retains only the latest pixel buffer, and copies it to an immutable image when requested. Capture and preview both use portrait orientation. The preview fills the screen. Inference receives the matching centered crop, using the actual preview aspect ratio.
- `VLMEngine.swift` loads the model once. Each request uses one image, deterministic decoding, and at most 256 generated tokens. Token iteration stays inside `ModelContainer`; cancellation synchronizes outstanding GPU work before the next request starts.
- `CameraDemoModel.swift` schedules one request at a time. Live mode samples the newest frame immediately after the previous answer finishes, with no added delay. Answers appear progressively as text is generated. Intermediate frames are discarded. Question changes invalidate old answers immediately and wait for the previous operation to finish cancelling before starting another.
- `DemoApp.swift` shows a full-screen live preview with a compact question/control bar and answer overlay. Question editing and diagnostics appear in sheets. The answer overlay has a fixed-height scrollable text area, and no captured-frame thumbnail is displayed. The editable question defaults to “Describe the scene” and is sent with an instruction to answer in one short sentence of no more than 20 words, without explanations or lists. Backgrounding stops live mode and capture; returning to the app restarts the preview, leaving live answers off until explicitly resumed.

No images or answers are saved or uploaded. Only model artifacts and a successful-load marker are persisted. MLX executes on the Apple GPU; this is not a Core ML/Neural Engine demo.

## Tests and validation

`CameraDemoTests` exercises the real coordinator with controlled camera/model substitutes:

- Changing the question during inference discards the old result and never overlaps requests.
- Backgrounding disables live answers and rejects an in-flight result.
- Blank questions cannot start inference.

Validation on September 7, 2026, using Xcode 26.6:

- iPhone build: passed, including a signed device build and compilation of the device UI test.
- Coordinator, streaming, and cache-policy tests: all 11 passed on the iOS 26.5 iPhone 17 Pro Simulator.
- Simulator launch and visual inspection: passed; camera-unavailable state, question controls, and layout inspected.
- Physical model loading: verified on the iPhone after fixing a cache-directory mismatch. The complete downloaded weights remained unchanged, and successful model loading created the completion marker alongside them in `Library/Caches/models/...`.
- Physical camera inference: **not yet verified by an automated test**. The device UI runner stalled before test execution and was stopped; the app was installed/launched directly to verify model loading. Passing builds and coordinator tests does not establish model accuracy, camera orientation, sustained thermal behavior, or airplane-mode readiness.

The loader explicitly uses the same `defaultHubApi` for model directory resolution and model loading. `ModelConfiguration.modelDirectory()` alone defaults to a different Hub instance (Documents/huggingface), which previously caused the completion-marker write to fail after the model had already downloaded and loaded.

For the device check, select **CameraDeviceSmoke**, point an unlocked iPhone at a well-lit scene, and run Test. It permits camera access, waits for the actual model download/load, requests an answer from a real camera frame, saves a screenshot to the test result, then relaunches to check loading from saved artifacts. This is a smoke check of the real pipeline, not an accuracy benchmark. The initial download can take several minutes. Rehearse **Live answers** manually, change the scene and question, background/foreground the app, and separately check an airplane-mode relaunch before presenting.

## Model and licenses

Model: [HuggingFaceTB/SmolVLM2-500M-Video-Instruct-mlx](https://huggingface.co/HuggingFaceTB/SmolVLM2-500M-Video-Instruct-mlx), pinned to revision `fa57db46815177fbdfd65cc85a2b3416a8332268`.

The model card declares Apache 2.0. Weights are downloaded at runtime and are not redistributed in this repository. Review the model card and upstream notices before redistributing weights. Original application code uses the repository MIT license. [MLX Swift](https://github.com/ml-explore/mlx-swift) and [MLX Swift LM](https://github.com/ml-explore/mlx-swift-lm) retain their upstream licenses.

## Axiom cleanup

The loader now recovers when a successful-load marker survives missing cache files: it removes only the marker, retries through the existing Hub, and restores the marker after successful loading. Cancellation preserves the marker and does not trigger a retry. The updated iPhone target builds and Simulator tests pass; the physical-device observations above predate this cleanup.
