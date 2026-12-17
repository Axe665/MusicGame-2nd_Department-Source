#!/usr/bin/env bash
# Builds the minimal FFmpeg 6.1 shared libraries used by tamaki_media.
# Outputs are copied next to the helper binaries in addons/tamaki_media/bin.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DL="${FFMPEG_DOWNLOAD_DIR:-/tmp/opencode}"
SRC="$DL/ffmpeg-src/ffmpeg-6.1"
LINUX_OUT="$DL/ffmpeg-build/linux64"
WIN_OUT="$DL/ffmpeg-build/win64"
if [ ! -x "$SRC/configure" ]; then
	mkdir -p "$DL/ffmpeg-src"
	[ -f "$DL/ffmpeg-6.1.tar.xz" ] || curl -fsSL https://ffmpeg.org/releases/ffmpeg-6.1.tar.xz -o "$DL/ffmpeg-6.1.tar.xz"
	tar -xf "$DL/ffmpeg-6.1.tar.xz" -C "$DL/ffmpeg-src"
fi
mkdir -p "$LINUX_OUT" "$WIN_OUT"
# Linux (Ubuntu 22.04 / glibc 2.35; needs libva-dev + libdrm-dev for VAAPI).
docker run --rm --network host \
	-v "$DL/ffmpeg-src":/src -v "$LINUX_OUT":/out "${UBUNTU_IMAGE:-ubuntu:22.04}" bash -lc '
	set -e
	export DEBIAN_FRONTEND=noninteractive
	apt-get update -qq
	apt-get install -y -qq gcc g++ make pkg-config nasm yasm libva-dev libdrm-dev >/dev/null
	cd /src/ffmpeg-6.1
	make distclean >/dev/null 2>&1 || true
	./configure --prefix=/out --disable-everything --enable-shared --disable-static --disable-doc --disable-programs --disable-network --disable-autodetect \
	 --enable-avformat --enable-avcodec --enable-avutil --enable-swscale --enable-swresample \
	 --enable-protocol=file --enable-demuxer=mov,matroska,avi,flv,ogg \
	 --enable-decoder=h264,hevc,vp8,vp9,av1,mpeg4,theora \
	 --enable-parser=h264,hevc,vp8,vp9,av1,mpeg4video,vp3 \
	 --enable-vaapi --enable-hwaccel=h264_vaapi,hevc_vaapi,vp9_vaapi,av1_vaapi --enable-libdrm \
	 --extra-ldflags="-Wl,--disable-new-dtags,-rpath,\$ORIGIN"
	make -j"$(nproc)"
	make install'
# Windows (MinGW-w64 posix; D3D11VA; no external libs).
docker run --rm --network host \
	-v "$DL/ffmpeg-src":/src -v "$WIN_OUT":/out "${WIN_IMAGE:-node:22-bookworm-slim}" bash -lc '
	set -e
	export DEBIAN_FRONTEND=noninteractive
	apt-get update -qq
	apt-get install -y -qq g++-mingw-w64-x86-64-posix make >/dev/null
	update-alternatives --set x86_64-w64-mingw32-g++ /usr/bin/x86_64-w64-mingw32-g++-posix
	update-alternatives --set x86_64-w64-mingw32-gcc /usr/bin/x86_64-w64-mingw32-gcc-posix
	cd /src/ffmpeg-6.1
	make distclean >/dev/null 2>&1 || true
	./configure --prefix=/out --arch=x86_64 --target-os=mingw32 --cross-prefix=x86_64-w64-mingw32- --enable-cross-compile --disable-x86asm \
	 --disable-everything --enable-shared --disable-static --disable-doc --disable-programs --disable-network --disable-autodetect \
	 --enable-avformat --enable-avcodec --enable-avutil --enable-swscale --enable-swresample \
	 --enable-protocol=file --enable-demuxer=mov,matroska,avi,flv,ogg \
	 --enable-decoder=h264,hevc,vp8,vp9,av1,mpeg4,theora \
	 --enable-parser=h264,hevc,vp8,vp9,av1,mpeg4video,vp3 \
	 --enable-d3d11va --enable-hwaccel=h264_d3d11va,hevc_d3d11va,vp9_d3d11va,av1_d3d11va \
	 --extra-ldflags="-static-libgcc -static-libstdc++"
	make -j"$(nproc)"
	make install'
cp -a "$LINUX_OUT/lib/"libavcodec.so.60* "$LINUX_OUT/lib/"libavformat.so.60* \
	"$LINUX_OUT/lib/"libavutil.so.58* "$LINUX_OUT/lib/"libswscale.so.7* \
	"$LINUX_OUT/lib/"libswresample.so.4* "$ROOT/addons/tamaki_media/bin/linux64/"
cp -a "$WIN_OUT/bin/"avcodec-60.dll "$WIN_OUT/bin/"avformat-60.dll \
	"$WIN_OUT/bin/"avutil-58.dll "$WIN_OUT/bin/"swscale-7.dll \
	"$WIN_OUT/bin/"swresample-4.dll "$ROOT/addons/tamaki_media/bin/win64/"
echo "runtime libraries copied"
