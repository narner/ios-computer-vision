#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
command -v hf >/dev/null || { echo 'Install the Hugging Face hf CLI first.' >&2; exit 1; }
hf download apple/coreml-YOLOv3 YOLOv3FP16.mlmodel \
  --revision d9f596181a1eb1de924d07e1b47429391f30d80d --local-dir Models/Detection
hf download apple/coreml-depth-anything-v2-small \
  --include 'DepthAnythingV2SmallF16.mlpackage/*' \
  --revision cfef6f6f2a70783dedc0bfae40cecbc2052285d3 --local-dir Models/Depth
hf download eugenesiow/edsr-base pytorch_model_2x.pt config.json \
  --revision d622f68a86f11af7c1c6add1a8fa3790a1173d97 --local-dir Models/Checkpoints
hf download ModelPiper/PiperSR-2x --include 'PiperSR_2x_256.mlpackage/*' \
  --revision 8daecfccbbe023de6580e7eecbff3d44a51d0b13 --local-dir Models/PiperSR
hf download apple/coreml-detr-semantic-segmentation --include 'DETRResnet50SemanticSegmentationF16.mlpackage/*' \
  --revision 7c771f8867a479d1441ac5fb0a8de31feea76bb6 --local-dir Models/Segmentation
hf download ddtfzco/decluttr-clip-vit-b32-coreml --include 'CLIP*.mlpackage/*' \
  --revision 72c1bab1d3b8b01cf00590efed71110649b1be50 --local-dir Models/CLIP
echo 'Optional Mac model downloads complete. iPhone apps download their models themselves.'
