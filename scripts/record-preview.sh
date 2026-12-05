#!/bin/zsh
# Records the App Store app preview from the screenshot scenes (Apps/iOS/ScreenshotScene.swift) in
# motion mode: each scene is recorded on its own, its launch trimmed, and the clips joined with short
# fades into screenshots/preview/{iphone,ipad}.mp4 (30 fps, silent stereo track as Apple requires).
# Run scripts/capture-screenshots.sh first: it builds and installs the app.
#
#   scripts/record-preview.sh [iphone-udid] [ipad-udid]
set -euo pipefail
cd "${0:A:h}/.."

IPHONE=${1:-$(xcrun simctl list devices available | grep -m1 "iPhone 17 Pro Max" | grep -oE '[0-9A-F-]{36}')}
IPAD=${2:-$(xcrun simctl list devices available | grep -m1 "iPad Pro 13-inch" | grep -oE '[0-9A-F-]{36}')}
BUNDLE=com.redsoft.routefm
# scene:seconds kept after the launch is trimmed
SCENES=(mac:7 files:3.5 ai:5 plan:6.5 servers:3.5)
TRIM=1.2     # launch animation
FADE=0.4
WORK=$(mktemp -d)
trap 'rm -rf $WORK' EXIT
mkdir -p screenshots/preview

record() {  # udid kind
  local udid=$1 kind=$2 i=0 inputs=() filter="" last=""
  for entry in $SCENES; do
    local scene=${entry%%:*} keep=${entry#*:}
    xcrun simctl terminate $udid $BUNDLE 2>/dev/null || true
    /bin/sleep 1
    SIMCTL_CHILD_ROUTEFM_SCREENSHOT_SCENE=$scene SIMCTL_CHILD_ROUTEFM_SCREENSHOT_MOTION=1 \
      xcrun simctl launch $udid $BUNDLE -AppleLanguages "(en-GB)" -AppleLocale en_GB >/dev/null
    xcrun simctl io $udid recordVideo --codec h264 --force $WORK/$kind-$scene.mov 2>/dev/null &
    local pid=$!
    /bin/sleep $(( TRIM + keep + 0.5 ))
    kill -INT $pid; wait $pid 2>/dev/null || true
    inputs+=(-i $WORK/$kind-$scene.mov)
    i=$((i + 1))
  done
  # The simulator records a frame only when the screen changes: fps fills the gaps and tpad holds the
  # last frame, so a still scene lasts as long as asked. Then the launch is trimmed and each clip scaled.
  # Scale each clip, then chain cross-fades: fade j starts where the clips before it end, less
  # the overlap of the fades so far.
  local size=$3 n=$i elapsed=0
  local keeps=(${SCENES#*:})
  for (( j = 0; j < n; j++ )); do
    filter+="[${j}:v]fps=30,tpad=stop_mode=clone:stop_duration=30,trim=start=${TRIM}:duration=${keeps[j+1]},setpts=PTS-STARTPTS,scale=$size:force_original_aspect_ratio=increase,crop=$size,setsar=1,format=yuv420p[v$j];"
  done
  last="v0"
  for (( j = 1; j < n; j++ )); do
    elapsed=$(( elapsed + keeps[j] - FADE ))   # keeps is 1-based: keeps[j] is clip j-1
    filter+="[$last][v$j]xfade=transition=fade:duration=$FADE:offset=${elapsed}[x$j];"
    last="x$j"
  done
  ffmpeg -y -loglevel error "${inputs[@]}" -f lavfi -i anullsrc=channel_layout=stereo:sample_rate=44100 \
    -filter_complex "${filter%;}" -map "[$last]" -map ${n}:a -shortest \
    -c:v libx264 -profile:v high -pix_fmt yuv420p -r 30 -b:v 10M -c:a aac -b:a 128k \
    screenshots/preview/$kind.mp4
  echo screenshots/preview/$kind.mp4
}

record $IPHONE iphone 886:1920
record $IPAD ipad 1200:1600
