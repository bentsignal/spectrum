#!/usr/bin/env bash
# Builds the FFmpeg a Mac app carries inside its program, into out/ffmpeg: `bash blood/ffmpeg.sh`.
# It is what the Rust app's `static-ffmpeg` feature builds: the LGPL parts only, with Apple's own
# encoders and decoders, zlib, and nothing else it might find on this computer. Prints the folder
# to name in FFMPEG_DIR; build.sh finds it by itself.
#
# Homebrew's FFmpeg does for development too (FFMPEG_DIR="$(brew --prefix ffmpeg)"), but a program
# built with it runs only where Homebrew has it, and it is under the GPL.
set -euo pipefail
cd "$(dirname "$0")"
version=n9.0.2
to="$PWD/out/ffmpeg"
[ "$(uname -s)" = Darwin ] || { echo "Windows takes a shared build: see build.sh" >&2; exit 1; }
if [ "$(cat "$to/VERSION" 2>/dev/null || true)" = "$version" ]; then echo "$to"; exit 0; fi

# The oldest macOS Blood's own programs run on.
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-15.0}"
from="$PWD/out/ffmpeg-source"
rm -rf -- "$from" "$to"
mkdir -p "$to"
git clone --quiet --depth 1 --branch "$version" -c advice.detachedHead=false https://github.com/FFmpeg/FFmpeg "$from" >&2
(
  cd "$from"
  ./configure --prefix="$to" --enable-static --disable-shared --enable-pthreads --enable-pic \
    --disable-autodetect --disable-programs --disable-doc --disable-debug --enable-stripping \
    --disable-avdevice --disable-avfilter \
    --enable-zlib --enable-videotoolbox --enable-audiotoolbox --extra-cflags=-w
  make -j"$(sysctl -n hw.ncpu)"
  make install
) >&2
cp "$from/COPYING.LGPLv2.1" "$to/LICENSE.txt"
rm -rf -- "$from"
# Last, so that a build that stopped half way is made again.
echo "$version" > "$to/VERSION"
echo "$to"
