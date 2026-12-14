#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Models/Compiled
xcrun coremlcompiler compile Models/Detection/YOLOv3FP16.mlmodel Models/Compiled
xcrun coremlcompiler compile Models/Depth/DepthAnythingV2SmallF16.mlpackage Models/Compiled
xcrun coremlcompiler compile Models/PiperSR/PiperSR_2x_256.mlpackage Models/Compiled
xcrun coremlcompiler compile Models/Segmentation/DETRResnet50SemanticSegmentationF16.mlpackage Models/Compiled
xcrun coremlcompiler compile Models/CLIP/CLIPImage.mlpackage Models/Compiled
xcrun coremlcompiler compile Models/CLIP/CLIPText.mlpackage Models/Compiled
