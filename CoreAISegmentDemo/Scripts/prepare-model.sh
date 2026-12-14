#!/bin/zsh
# Exports SAM 3 to Apple's iOS "lite" Core AI segmenter bundle (336 px,
# palettized encoders) with the apple/coreai-models recipe, and places it where
# the Xcode project expects it.
#
# Requires: Xcode 27, uv (`brew install uv`), the Hugging Face CLI logged in
# (`hf auth login`), and accepted access to the gated facebook/sam3 model.
# Usage (from CoreAISegmentDemo/): ./Scripts/prepare-model.sh
set -euo pipefail

REVISION=52dbd93cb913c4327539ae0b80749e3ba9649538
HERE="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${TMPDIR:-/tmp}/coreai-models"
OUT="${TMPDIR:-/tmp}/sam3-export"
DEST="$HERE/Resources/SAM3CoreAI"

if [[ ! -d "$WORK/.git" ]]; then
  git clone https://github.com/apple/coreai-models.git "$WORK"
fi
git -C "$WORK" fetch --depth 1 origin "$REVISION"
git -C "$WORK" checkout --quiet "$REVISION"

cd "$WORK"
uv run models/sam3/export.py --output-dir "$OUT" --overwrite

METADATA="$(find "$OUT" -maxdepth 2 -name metadata.json -print -quit)"
if [[ -z "$METADATA" ]]; then
  echo "error: no metadata.json under $OUT, so the export didn't produce a bundle." >&2
  exit 1
fi
BUNDLE="$(dirname "$METADATA")"
rm -rf "$DEST"
cp -R "$BUNDLE" "$DEST"
echo "SAM 3 Core AI bundle ready at $DEST ($(du -sh "$DEST" | cut -f1))"
