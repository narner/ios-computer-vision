# Find by Name — Core AI text-prompted segmentation

Type up to four object names separated by commas, like "lamp, chair, table". The iPhone outlines every match in the live camera view, gives each name its own color, and keeps a live count for each. Segmentation runs on device with **Meta's SAM 3 through Apple's Core AI framework** (iOS 27).

This is the Core AI demo in the tour. [Find in Frame](../FindInFrame/README.md) (MobileSAM on Core ML) needs a tap or an outline to know what to select. SAM 3 finds objects from a text prompt alone, and returns all matching instances.

## Run

1. Install Xcode 27 and `uv` (`brew install uv`). Log in to Hugging Face with `hf auth login`, and accept the license for [facebook/sam3](https://huggingface.co/facebook/sam3), which is a gated model.
2. From this directory, run `./Scripts/prepare-model.sh`. It uses Apple's [coreai-models](https://github.com/apple/coreai-models) SAM 3 recipe to produce the iOS "lite" bundle (336 px input; 4-bit image encoder, 6-bit text encoder) in `Resources/SAM3CoreAI` (not checked in).
3. Open `CoreAISegmentDemo.xcodeproj`, choose the **FindByNameCoreAI** scheme, and select your signing team.
4. Run on a physical iPhone running iOS 27. The first launch prepares the model for that iPhone and warms it up.
5. Allow camera access. Tap the prompt to change the list of objects, then press play. Live mode keeps searching the newest frame until you press stop; ✕ clears the result.

To regenerate the Xcode project with XcodeGen, run this from the repository root:

```sh
xcodegen generate --spec CoreAISegmentDemo/project.yml
```

## How it works

```text
Rear camera → live preview
            → latest frame only → ImageSegmenter (CoreAISegmentation)
                                    image_encode  → backbone features
                                    text_encode   → prompt features
                                    detect        → masks, boxes, scores
                                → colored masks + labeled boxes over the analyzed frame
```

- `SegmentEngine.swift` calls the model's three Core AI functions directly instead of going through `ImageSegmenter`, which runs all three for every prompt and decodes every mask at full frame size on the CPU. Here `image_encode` runs once per frame however many objects you name, `text_encode` runs once per name and is cached, and `detect` runs once per name. Queries are scored first and only the matches kept (score at least 0.25, up to five per name) are decoded. Their masks are drawn, with soft edges, into one small overlay that the GPU stretches over the preview, and each box is taken from its mask. The status line shows where each update's time goes (image, match, draw).
- `SegmentDemoModel.swift` splits the prompt on commas, trims and de-duplicates the names, and keeps up to four. It runs one search at a time. Live mode samples the newest frame immediately after the previous result. Changing the prompt invalidates stale results.
- `DemoApp.swift` draws the masks and boxes over the live camera preview, so the camera keeps moving while SAM 3 works on the next frame; the masks update with each result. On a still scene the outlines line up; when the camera moves they trail by one update. A legend shows each prompt with its color and current count.
- `CameraService.swift` is shared with the Ask the Camera apps.

No frames are saved or uploaded.

## Presentation sequence

Set up a corner of the room with a lamp, a chair and a table. Search for "lamp, chair, table" and let the colored counts update live. Then add or swap a word to show it picking out a new object with no tapping, and include a word that matches several objects, like "picture frame", to show it returns every instance.

Specific nouns score higher than vague ones with the 336 px model: "potted plant" beats "plant", "computer monitor" beats "screen", and "cup" or "mug" works well. Test your exact words on the real desk before the talk.

## Licenses

App code: repository MIT license. SAM 3: Meta's SAM License (see the facebook/sam3 model card). apple/coreai-models: BSD-3-Clause.
