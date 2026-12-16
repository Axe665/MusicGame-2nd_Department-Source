#!/usr/bin/env bash
# Build the native hit layer for Linux and (optionally) Windows.
# Needs scons + a C++ toolchain; godot-cpp is cloned on first run and ignored by git.
set -euo pipefail
cd "$(dirname "$0")/../addons/tamaki_hitmix"

if [ ! -d godot-cpp ]; then
	git clone --depth 1 https://github.com/godotengine/godot-cpp.git godot-cpp
fi

for target in template_debug template_release; do
	scons platform=linux "target=${target}" arch=x86_64 -j"$(nproc)"
done

if command -v x86_64-w64-mingw32-g++ >/dev/null 2>&1; then
	for target in template_debug template_release; do
		scons platform=windows "target=${target}" arch=x86_64 use_mingw=yes -j"$(nproc)"
	done
else
	echo "windows: mingw-w64 not found; skipping (use the README Docker command)" >&2
fi
