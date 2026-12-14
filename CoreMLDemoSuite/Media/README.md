# Input videos

Run `git lfs pull` from the repository root to fetch five videos for the six Core ML apps. Both object detectors use the same clip and portrait crop.

| File | Xcode scheme | Footage |
| --- | --- | --- |
| `detection.mp4` | `RFDETRNano` and `ObjectDetection` | [CityXcape’s street scene](https://www.pexels.com/video/pedestrian-signs-in-the-corner-of-a-street-3847791/) with people, signs and umbrellas |
| `segmentation.mp4` | `SceneSegmentation` | [Polina Tankilevitch’s jumping jacks](https://www.pexels.com/video/a-woman-doing-jumping-jacks-7746545/), also used by the Vision body pose demo |
| `depth.mp4` | `DepthEstimation` | [KATRIN BOLOVTSOVA’s forest walk](https://www.pexels.com/video/vertical-video-of-a-woman-walking-through-the-woods-5838469/), seconds 1–13, center-cropped to 720×1280 at 30 fps |
| `matching.mp4` | `ImageTextMatching` | [Three scenes and their credits](../NEW-DEMOS.md) for matching a frame to one of three descriptions |
| `superResolution.mp4` | `SuperResolution` | [Md Misbah’s pink flower](https://www.pexels.com/video/close-up-view-of-pink-flower-and-green-leaves-5590004/), first 12 seconds, 720×1280 at 30 fps |

The source clips retain their [Pexels license](https://www.pexels.com/license/). See [segmentation and matching notes](../NEW-DEMOS.md) for the original sources, preparation steps and checksums.

To try your own footage, replace a video with an upright H.264 file of the same name. Aim for 10–12 seconds of silent 9:16 video with no overlays. Keep the subject near the center so it stays visible on different iPhone screens. Changing `detection.mp4` affects both detectors.
