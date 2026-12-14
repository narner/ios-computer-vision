# Model provenance and Git LFS

DETR scene segmentation and OpenAI CLIP ViT-B/32 are documented with pinned revisions, licenses and processing contracts in [NEW-DEMOS.md](../NEW-DEMOS.md). CLIP is a third-party Core ML conversion of the original OpenAI weights, not MobileCLIP.

Binary model data (`*.mlmodel`, `*.bin`, `*.pt`) is configured for Git LFS. JSON manifests remain in ordinary Git. Compiled `.mlmodelc` directories, caches, and the optional original checkpoint are not published.

| Model | Pinned upstream | Terms |
|---|---|---|
| RF-DETR Nano FP16 | [Roboflow COCO checkpoint and Core ML export](#rf-detr-nano) | [Apache 2.0](APACHE-2.0.txt) |
| YOLOv3FP16 | [Apple model repo](https://huggingface.co/apple/coreml-YOLOv3/tree/d9f596181a1eb1de924d07e1b47429391f30d80d) | Apple card labels MIT; embedded metadata refers to Darknet's public-domain license. Original author notice: Joseph Redmon, Ali Farhadi. [Included Darknet license](DARKNET-LICENSE.txt). |
| DepthAnythingV2SmallF16 | [Apple model repo](https://huggingface.co/apple/coreml-depth-anything-v2-small/tree/cfef6f6f2a70783dedc0bfae40cecbc2052285d3) | Apache-2.0; original work by Lihe Yang et al. The **Small** model is selected; do not assume other model sizes have identical terms. |
| EDSR2x | [Eugene Siow's EDSR-base checkpoint](https://huggingface.co/eugenesiow/edsr-base/tree/d622f68a86f11af7c1c6add1a8fa3790a1173d97) | Apache-2.0 per upstream model card. EDSR architecture by Lim et al.; super-image implementation by Eugene Siow. Locally converted to Core ML FP16, fixed portrait dimensions, image input/output normalization, output clamping. |
| PiperSR_2x_256 (active SR model) | [ModelPiper's public repo](https://huggingface.co/ModelPiper/PiperSR-2x/tree/8daecfccbbe023de6580e7eecbff3d44a51d0b13) | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Credit: Powered by PiperSR from ModelPiper — https://modelpiper.com. Model files are unmodified; the demo pads/crops frames around inference and renders this credit. |

The `SuperResolution` app downloads PiperSR from ModelPiper on first launch. The repository keeps EDSR for the historical conversion experiment. Preserve ModelPiper attribution when sharing recordings of this demo.

The Apache license text is included in [APACHE-2.0.txt](APACHE-2.0.txt). Preserve these notices when redistributing model files. The repository's MIT code license does not relicense model weights.

The conversion architecture follows [super-image EDSR](https://github.com/eugenesiow/super-image/blob/main/src/super_image/models/edsr/modeling_edsr.py) and its [image loader](https://github.com/eugenesiow/super-image/blob/main/src/super_image/data/loader.py). Those sources use 0–1 inputs and do not call the saved mean-shift layers in EDSR's forward path. The conversion intentionally preserves that behavior. `scripts/convert-edsr.py` is an adaptation under Apache-2.0, not covered solely by the root MIT license.

Run `git lfs pull` before building to fetch the demo footage and RF-DETR Nano package. Xcode compiles the bundled model automatically. The other five apps download their models on first launch, verify checksums and cache the compiled models for offline use.

## RF-DETR Nano

The RFDETRNano target bundles a native FP16 Core ML export of [Roboflow RF-DETR Nano](https://github.com/roboflow/rf-detr) with its label metadata. The [COCO checkpoint](https://repo.roboflow.com/rfdetr/nano_coco/checkpoint_best_regular.pth) has SHA-256 `d8d6b9ee57d4d0ed2b1f305163624712a0532cb7bce0c747317984fc5457440d`. Roboflow distributes Nano under [Apache 2.0](APACHE-2.0.txt). The app includes the license. The conversion changes the graph for Neural Engine scheduling and stores FP16 weights. Core ML chooses the compute units on hardware.

The exported files live in `Models/Detection`. Xcode compiles the package for the target platform and copies the JSON sidecar. To reproduce the [experimental export](https://rfdetr.roboflow.com/latest/exports/coreml/) in a scratch directory on Apple silicon, use:

```sh
uv run --python 3.11 --with 'rfdetr[coreml]==1.13.2' --with 'coremltools==9.0' --with 'torch==2.9.1' --with 'torchvision==0.24.1' python - <<'PY'
from rfdetr import RFDETRNano
model = RFDETRNano(device="cpu")
model.export(format="coreml", coreml_precision="float16", coreml_neural_engine=True, output_dir="output")
PY
```

Rename the `rfdetr-nano_fp16-ane` stem to `RFDETRNano` for both the .mlpackage directory and its .mlpackage.rfdetr.json file. Keep the pair together. The model uses a single 1×3×384×384 input and two outputs of shapes 1×300×4 and 1×300×91. Check these after re-exporting, then run the RFDETRNano scheme with `--offline-models --capture-preview` to save a frame in the app's Documents directory. The ObjectDetection scheme runs the decoder tests.
