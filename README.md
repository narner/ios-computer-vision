# Mobile Computer Vision Tour

Swift examples for running computer vision on an iPhone. Run the models on the footage from the talk, or use the camera to cut out an object, ask a question or find objects by name.

## Run the object detector from slide 7

Install [Git LFS](https://git-lfs.com/) before cloning. If you already have the repository, run `git lfs pull` from its root.

```sh
git lfs install
git clone https://github.com/narner/ios-computer-vision.git
cd ios-computer-vision
git lfs pull
open CoreMLDemoSuite/CoreMLDemoSuite.xcodeproj
```

Select **`RFDETRNano`** in Xcode and run on an iPhone or Simulator with iOS 18 or later. Choose your signing team for a physical device. Xcode bundles the FP16 model, COCO labels and street video, so the app can run offline on first launch.

## Follow along with the talk

| Slide | Demo | Xcode scheme or target | Project and setup |
| --- | --- | --- | --- |
| 5 | Text recognition, body pose and person segmentation | `OCR`, `BodyPose`, `Segmentation` | [Vision](VisionDemoSuite/README.md) |
| 7 | Object detection with Roboflow RF-DETR Nano | `RFDETRNano` | [Core ML](CoreMLDemoSuite/README.md) |
| 8 | Scene segmentation with DETR and ResNet-50 | `SceneSegmentation` | [Core ML](CoreMLDemoSuite/NEW-DEMOS.md) |
| 9 | Relative depth with Depth Anything V2 Small | `DepthEstimation` | [Core ML](CoreMLDemoSuite/README.md) |
| 10 | Image–text matching with OpenAI CLIP ViT-B/32 | `ImageTextMatching` | [Core ML](CoreMLDemoSuite/NEW-DEMOS.md) |
| 11 | Tap or outline an object with MobileSAM | `FindInFrame` | [Find in Frame](FindInFrame/README.md) |
| 23 | Ask about the camera view with SmolVLM2 500M | `AskTheCamera` | [MLX](MLXCameraDemo/README.md) |
| 26 | Find objects by name with SAM 3 | `FindByNameCoreAI` | [Core AI](CoreAISegmentDemo/README.md) |

The following demos live in separate repositories.

- **Slides 13–17** cover the [Roboflow Swift SDK](https://github.com/roboflow/roboflow-swift), [ASL letter recognition](https://github.com/narner/ASL-Classifier-Demo) and [Rock, Paper, Scissors](https://github.com/roboflow/roboflow-swift-examples).
- **Slides 18–20** show object detection and QR code tracking in [Stitch](https://github.com/StitchDesign/Stitch).

## Vision

Apple’s built-in Vision requests recognize text, estimate body pose and segment people as the bundled videos play. The [Vision suite](VisionDemoSuite/README.md) also includes `Codes`, which tracks QR codes and displays their decoded contents.

| Text recognition | Body pose | Person segmentation |
| :---: | :---: | :---: |
| <img src="docs/gifs/vision-ocr.gif" width="230" alt="Vision OCR outlines and transcribes street signs as the video plays"> | <img src="docs/gifs/vision-body-pose.gif" width="230" alt="Vision body pose tracks a skeleton over a person doing jumping jacks"> | <img src="docs/gifs/vision-person-segmentation.gif" width="230" alt="Vision person segmentation follows a moving person with a purple mask"> |

## Core ML

### Object detection with RF-DETR Nano

[Roboflow’s RF-DETR Nano](https://github.com/roboflow/rf-detr) detects objects in the street scene. The app draws boxes around pedestrians, bags and umbrellas. Each label includes the model’s confidence score.

<img src="docs/gifs/coreml-rfdetr-nano.gif" width="260" alt="RF-DETR Nano labels people and umbrellas on a crowded street">

The preview was rendered on a Mac using Core ML. On an iPhone 17 Pro, the median Core ML prediction took **14.1 ms** during video playback. [See the timing breakdown](CoreMLDemoSuite/README.md#rf-detr-nano-on-iphone-17-pro) and [model export instructions](CoreMLDemoSuite/Models/README.md#rf-detr-nano).

To compare detectors on the same footage, run `ObjectDetection` for YOLOv3. [View the side-by-side comparison](CoreMLDemoSuite/README.md#compare-rf-detr-nano-and-yolov3).

### Scene segmentation, depth and image–text matching

| Scene segmentation | Relative depth | Image–text matching |
| :---: | :---: | :---: |
| <img src="docs/gifs/coreml-scene-segmentation.gif" width="230" alt="Core ML segments a person, a fence and a playing field"> | <img src="docs/gifs/coreml-depth.gif" width="230" alt="Relative depth overlay on a walk through a forest"> | <img src="docs/gifs/coreml-image-text-matching.gif" width="230" alt="CLIP selects A pink flower from three supplied descriptions"> |

- **Scene segmentation** uses Apple’s Core ML conversion of the original DETR with a ResNet-50 backbone. It colors pixels by class, including person, fence and playing field.
- **Relative depth** maps nearby objects to yellow and distant ones to blue. The scale changes with each frame.
- **CLIP** picks the closest match from three descriptions supplied by the app.

The [Core ML suite](CoreMLDemoSuite/README.md) also includes `SuperResolution`, which compares ordinary upscaling with PiperSR 2× on the same frame.

### Find in Frame with MobileSAM

Tap a glass in the live camera view or draw around it. MobileSAM refines the outline, and **Cut Out** creates a transparent image at the original photo resolution. Copy it or open the share sheet.

| Select an object | Preview the cutout |
| :---: | :---: |
| <img src="docs/gifs/find-in-frame.gif" width="260" alt="Find in Frame: tapping a drinking glass on a desk highlights it with MobileSAM"> | <img src="docs/screenshots/find-in-frame-cutout.png" width="260" alt="The selected glass isolated in the cutout preview with Copy and Share controls"> |

## Ask the Camera with MLX

Enter a prompt such as “Describe the scene” and press play. SmolVLM2 500M answers locally using MLX Swift. After each answer, the app samples the latest camera frame and starts the next response.

<img src="docs/gifs/mlx-ask-the-camera.gif" width="260" alt="Ask the Camera streams a description of a live desk scene">

## Find by Name with Core AI

Enter up to four names separated by commas, such as `mug, potted plant, glass of water`. SAM 3 outlines matching objects in the live camera view and shows a count for each name. The model uses Apple’s [Core AI export recipe](https://github.com/apple/coreai-models).

<img src="docs/gifs/coreai-find-by-name.gif" width="260" alt="Find by Name outlines a mug in teal, a plant in yellow and a glass of water in pink on a windowsill, with a live count for each">

## Project setup

Open the checked-in Xcode project directly. XcodeGen is optional. The camera examples require a physical iPhone.

| Project | Minimum iOS | Model and media setup |
| --- | --- | --- |
| [VisionDemoSuite](VisionDemoSuite/VisionDemoSuite.xcodeproj) | 18 | Fetch the [input videos](VisionDemoSuite/Media/README.md) with Git LFS. Vision runs offline. |
| [CoreMLDemoSuite](CoreMLDemoSuite/CoreMLDemoSuite.xcodeproj) | 18 | Git LFS supplies the [videos](CoreMLDemoSuite/Media/README.md) and RF-DETR Nano. The other five apps download their models on first launch. |
| [FindInFrame](FindInFrame/FindInFrame.xcodeproj) | 18 | [Prepare MobileSAM](FindInFrame/README.md#run) before building. Xcode bundles the downloaded assets. |
| [MLXCameraDemo](MLXCameraDemo/MLXCameraDemo.xcodeproj) | 18 | [Ask the Camera](MLXCameraDemo/README.md#run) downloads SmolVLM2 on first launch and caches it for offline use. |
| [CoreAISegmentDemo](CoreAISegmentDemo/CoreAISegmentDemo.xcodeproj) | 27 | Use Xcode 27. [Request SAM 3 access and prepare the model](CoreAISegmentDemo/README.md#run) before building. First launch prepares it for your device. |

## Recordings and credits

[Demo GIFs and sources](docs/gifs/README.md) include the RF-DETR Nano preview and synchronized detector comparison. [Screenshots and sources](docs/screenshots/README.md) include still frames and the Find in Frame cutout.

## License

The [MIT license](LICENSE) covers the original demo code. The EDSR conversion, model weights and third-party footage retain their own terms. See the [model notices](CoreMLDemoSuite/Models/README.md), [Vision footage credits](VisionDemoSuite/Media/SOURCES.md) and [Core ML footage credits](CoreMLDemoSuite/Media/README.md).
