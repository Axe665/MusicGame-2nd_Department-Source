#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
F="${FFMPEG_BUILD_DIR:-/tmp/opencode/ffmpeg-build/linux64}"
g++ -std=c++17 -O2 -Wall -Wextra \
	-I "$ROOT/addons/tamaki_media/src" -I "$F/include" \
	"$ROOT/tools/tamaki_media/tamaki_media.cpp" \
	-L "$F/lib" -lavformat -lavcodec -lswresample -lavutil -lswscale \
	-Wl,--disable-new-dtags -Wl,-rpath,'$ORIGIN' -Wl,-rpath-link,"$F/lib" \
	-pthread -ldl -o "$ROOT/addons/tamaki_media/bin/linux64/tamaki_media"
