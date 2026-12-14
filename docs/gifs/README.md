# GIF sources

The RF-DETR Nano preview on the repository home page comes from the same 5.5-second Mac render as slide 7. The Swift model processor ran on [the street clip](../../CoreMLDemoSuite/Media/README.md), and the renderer drew the boxes and confidence labels. The GIF is 260 px wide and plays at 8 fps. See the [separate iPhone measurements](../../CoreMLDemoSuite/README.md#rf-detr-nano-on-iphone-17-pro) for device performance.

The detector comparison pairs results from the Swift model processors on an Apple M2 Mac. Both models analyzed the same frames of [the street clip](../../CoreMLDemoSuite/Media/README.md). The comparison renderer adds colored boxes and labels to distinguish the two models. Playback speed reflects the source video. The GIF covers 0.5–4.5 seconds of the clip at 576 px wide.

The other GIFs come from recordings embedded in `NickArner-VisionSummit.key`. Each was converted on October 22, 2026 to 260 px wide at 6–10 fps with a 96-color palette, then optimized with gifsicle (`-O3 --lossy=60`).

| File | Demo | Frame rate |
| --- | --- | --- |
| vision-ocr.gif | Vision text recognition | 10 fps |
| vision-body-pose.gif | Vision body pose | 10 fps |
| vision-person-segmentation.gif | Vision person segmentation | 10 fps |
| coreml-rfdetr-nano.gif | Roboflow RF-DETR Nano on the street clip | 8 fps |
| coreml-detection-comparison.gif | YOLOv3 and RF-DETR Nano on matching frames | 6 fps |
| coreml-object-detection.gif | YOLOv3 object detection | 10 fps |
| coreml-scene-segmentation.gif | DETR scene segmentation with ResNet-50 | 10 fps |
| coreml-depth.gif | Core ML relative depth | 10 fps |
| coreml-image-text-matching.gif | Core ML image–text matching (CLIP) | 10 fps |
| find-in-frame.gif | Find in Frame (MobileSAM on Core ML) | 8 fps |
| mlx-ask-the-camera.gif | Ask the Camera (SmolVLM2 on MLX) | 6 fps |
| coreai-find-by-name.gif | Find by Name (SAM 3 on Core AI) | 10 fps |

Underlying footage retains its own terms; the code's MIT license does not relicense
third-party imagery. The Vision and Core ML recordings use footage credited in the
[Vision media sources](../../VisionDemoSuite/Media/SOURCES.md) and
[Core ML media guide](../../CoreMLDemoSuite/Media/README.md). The Find in Frame, Ask the
Camera and Find by Name recordings show Nick Arner's own desk and office from the live camera.
Find by Name was screen-recorded on an iPhone on October 22, 2026, trimmed to its first 7.9
seconds of live results, and cropped to remove the status bar.
