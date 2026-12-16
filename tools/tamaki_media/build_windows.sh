#!/usr/bin/env bash
# Cross-compiles tamaki_media.exe with the runtime libs built by build_ffmpeg.sh.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
F="${FFMPEG_BUILD_DIR:-/tmp/opencode/ffmpeg-build/win64}"
docker run --rm --network host -v "$ROOT":/work -v "$F":/ffmpeg -w /work "${WIN_IMAGE:-node:22-bookworm-slim}" bash -lc '
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq g++-mingw-w64-x86-64-posix >/dev/null
update-alternatives --set x86_64-w64-mingw32-g++ /usr/bin/x86_64-w64-mingw32-g++-posix
x86_64-w64-mingw32-g++ -std=c++17 -O2 -Wall -Wextra -I addons/tamaki_media/src -I /ffmpeg/include tools/tamaki_media/tamaki_media.cpp \
  /ffmpeg/lib/libavformat.dll.a /ffmpeg/lib/libavcodec.dll.a /ffmpeg/lib/libswresample.dll.a /ffmpeg/lib/libavutil.dll.a /ffmpeg/lib/libswscale.dll.a \
  -static -o addons/tamaki_media/bin/win64/tamaki_media.exe'
