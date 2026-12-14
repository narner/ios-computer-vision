#!/bin/bash
set -euo pipefail
device_id="${1:?Supply a booted Simulator UUID}"
destination="${2:?Supply an output directory}"

# Validate the whole set before publishing anything, and never replace reviewed exports.
demos=(ocr codes pose segmentation)
recordings=()
shopt -s nullglob
for demo in "${demos[@]}"; do
    if [[ -e "$destination/$demo.mp4" || -L "$destination/$demo.mp4" ]]; then
        printf 'Refusing to overwrite %s\n' "$destination/$demo.mp4" >&2
        exit 1
    fi
    container=$(xcrun simctl get_app_container "$device_id" "com.nicholasarner.visiondemo.$demo" data)
    newest=""
    newest_time=-1
    for file in "$container/Documents/$demo"-live-verified-*.mp4; do
        [[ -f "$file" && -s "$file" ]] || continue
        modified=$(stat -f '%m' "$file")
        if (( modified > newest_time )); then
            newest="$file"
            newest_time=$modified
        fi
    done
    if [[ -z "$newest" ]]; then
        printf 'No recording for %s\n' "$demo" >&2
        exit 1
    fi
    ffprobe -v error "$newest" >/dev/null
    recordings+=("$newest")
done
mkdir -p "$destination"
for index in "${!demos[@]}"; do
    cp -n "${recordings[$index]}" "$destination/${demos[$index]}.mp4"
done
