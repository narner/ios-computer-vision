#!/bin/bash
# Combines already-reviewed live recordings; never adds or fabricates Vision results.
set -euo pipefail
source_dir="${1:?Supply the directory containing reviewed ocr/codes/pose/segmentation.mp4}"
destination="${2:?Supply an output directory}"
for demo in ocr codes pose segmentation; do
    test -s "$source_dir/$demo.mp4"
    ffprobe -v error "$source_dir/$demo.mp4" >/dev/null
done
mkdir -p "$destination"
inputs=(-i "$source_dir/ocr.mp4" -i "$source_dir/codes.mp4" -i "$source_dir/pose.mp4" -i "$source_dir/segmentation.mp4")
ffmpeg -hide_banner -loglevel warning -n "${inputs[@]}" \
    -filter_complex '[0:v]scale=540:960,setsar=1,setpts=PTS-STARTPTS[a];[1:v]scale=540:960,setsar=1,setpts=PTS-STARTPTS[b];[2:v]scale=540:960,setsar=1,setpts=PTS-STARTPTS[c];[3:v]scale=540:960,setsar=1,setpts=PTS-STARTPTS[d];[a][b][c][d]xstack=inputs=4:layout=0_0|540_0|0_960|540_960:shortest=1[out]' \
    -map '[out]' -an -r 30 -c:v libx264 -crf 18 -pix_fmt yuv420p -movflags +faststart \
    "$destination/vision-grid-portrait.mp4"
ffmpeg -hide_banner -loglevel warning -n "${inputs[@]}" \
    -filter_complex '[0:v]scale=432:768,setsar=1,setpts=PTS-STARTPTS[a];[1:v]scale=432:768,setsar=1,setpts=PTS-STARTPTS[b];[2:v]scale=432:768,setsar=1,setpts=PTS-STARTPTS[c];[3:v]scale=432:768,setsar=1,setpts=PTS-STARTPTS[d];[a][b][c][d]xstack=inputs=4:layout=0_0|432_0|864_0|1296_0:shortest=1,pad=1920:1080:96:156:black[out]' \
    -map '[out]' -an -r 30 -c:v libx264 -crf 18 -pix_fmt yuv420p -movflags +faststart \
    "$destination/vision-row-keynote.mp4"
