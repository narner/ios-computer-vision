# Scene Segmentation and Image–Text Matching

Two separate app targets in the existing Xcode project. Portrait, automatic video playback, no player controls; all results computed during playback on-device. Videos are prototype inputs, not final conference recordings.

## Models and licenses

- **SceneSegmentation:** Apple's [DETR ResNet50 semantic segmentation FP16](https://huggingface.co/apple/coreml-detr-semantic-segmentation/tree/7c771f8867a479d1441ac5fb0a8de31feea76bb6), pinned revision `7c771f8867a479d1441ac5fb0a8de31feea76bb6`. Apache-2.0; original model by Nicolas Carion et al. License included in Models/APACHE-2.0.txt and bundled with this app. Approximately 86 MB.
- **ImageTextMatching:** regular **OpenAI CLIP ViT-B/32**, not MobileCLIP. [ddtfzco's FP16 Core ML conversion](https://huggingface.co/ddtfzco/decluttr-clip-vit-b32-coreml/tree/72c1bab1d3b8b01cf00590efed71110649b1be50), pinned revision `72c1bab1d3b8b01cf00590efed71110649b1be50`. Model card identifies the original OpenAI weights and MIT license. OpenAI copyright/license is preserved in Models/CLIP/LICENSE.txt and bundled with the app. Approximately 303 MB across image and text encoders. Conversion is third-party, not an official OpenAI Core ML distribution.
- Public, unauthenticated model URLs and SHA-256 checksums are in ModelStore.swift. First launch downloads and compiles on the phone. Both encoders must be ready before matching starts; later launches use the compiled caches. No GitHub credentials or bundled model weights.
- Model binaries are covered by repository Git LFS rules. The prepared stock inputs in Media/ are included via Git LFS; backups and previews stay local. Earlier MobileCLIP downloads are unused and ignored, not part of either app.

## Processing and interpretation

DETR letterboxes 9:16 video to a 448-square input (252×448 content, 98-pixel side padding), then strips padding from the integer class map. Class names come from the model's metadata. Masks represent semantic classes, not tracked object instances; no confidence scores are invented for this integer output. Up to six classes covering at least 2.5% each receive labels. All known-class pixels are colored.

CLIP center-crops the portrait video to a square and resizes to 224×224. The conversion embeds pixel normalization. The fixed English prompts are tokenized using scripts/prompt-tokens.py; only token IDs are stored, not precomputed embeddings. The downloaded text encoder embeds the prompts on-device at launch. Image embeddings are computed for each processed frame, normalized, and compared using cosine similarity. Highlighting is based on the computed scores, never the video timestamp. These are supplied descriptions, not generated captions, probabilities, or temporal action recognition. The app has no arbitrary-prompt editor.

Both models use the same analyzed frame for their presentation, with one request in flight and no queued backlog. Inference speed can reduce displayed frame rate. No simulated masks or precomputed model overlays.

## Prototype media provenance

- `segmentation.mp4`: same prepared jumping-jacks clip as VisionDemoSuite/Media/pose.mp4, [Polina Tankilevitch / Pexels 7746545](https://www.pexels.com/video/a-woman-doing-jumping-jacks-7746545/). SHA-256 `cd9e1e8365637f14a3d5d328c1854c4529f890c9248e466da3b2683c1a21b63f`.
- `matching.mp4`: concatenate the first four seconds of the prepared flower, forest and jumping-jacks inputs, in that order, at 720×1280, 30 fps, silent. Flower: [Md Misbah / Pexels 5590004](https://www.pexels.com/video/close-up-view-of-pink-flower-and-green-leaves-5590004/). Forest: [KATRIN BOLOVTSOVA / Pexels 5838469](https://www.pexels.com/video/vertical-video-of-a-woman-walking-through-the-woods-5838469/). Exercise: same Polina Tankilevitch clip above. SHA-256 `1e1bb4cd5225793037c985363f2caad10fb3594ae9727e84f305a2fb27c47b81`.

These retain their Pexels terms, not the code's MIT license. No additional people/property releases were independently obtained. Prototype reuse does not constitute blanket rights clearance.

## Verification

- Twelve unit tests passed on iPhone 17 Pro on September 6, 2026: geometry, depth, finite/normalized CLIP embeddings, fixed-prompt structure, semantic mask dimensions/void pixels, pinned model URLs, missing-cache offline failures.
- Shared-processor macOS checks downloaded/compiled both new models and successfully reloaded their caches with networking disabled. DETR returned multiple classes at 1, 3 and 5 seconds. Regular CLIP selected the expected description at 1, 5 and 9 seconds in the montage. These are sampled checks, not a general accuracy benchmark.
- Both Release apps are installed on iPhone 17 Pro with distinct app icons. DETR's first on-device run downloaded its model and produced 270 frames with multiple labeled classes; its rendered overlay was inspected. Regular CLIP's compiled image/text caches are present, and the final build produced 300 frames with `modelNetworkAllowed=false`, including the exercise description winning. CLIP's rendered flower screen and the user's flower-to-forest recording were visually inspected. A sampled CLIP processing/presentation time was 18.9 ms; this is not an end-to-end FPS benchmark.
- Final DETR cache-only relaunch also produced 270 frames with `modelNetworkAllowed=false`, reporting fence, playingfield, person, net and sky. Sampled processing/presentation time was 45.8 ms. Both apps therefore have actual phone evidence for live inference from saved models, not only Mac checks or successful builds.
