#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# These are already converted Core ML packages; no Python model export is needed.
export HF_HUB_DISABLE_XET="${HF_HUB_DISABLE_XET:-1}"
command -v hf >/dev/null || { echo "Install the Hugging Face CLI (hf) first." >&2; exit 1; }
hf download mlboydaisuke/MobileSAM-CoreML \
  --revision 1a87f0e568226d4bb3f32c0b9d5cdda48408e4c4 \
  --include 'mobile_sam*' --local-dir "$project_dir/Resources/MobileSAM"
echo "MobileSAM downloaded (~24 MB). Open FindInFrame.xcodeproj and run on your iPhone."
