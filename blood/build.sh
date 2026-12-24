#!/usr/bin/env bash
# Builds the app and the command line into out/spectrum, ready to run: `bash blood/build.sh`.
# Needs `blood` and its LLVM on PATH, and FFMPEG_DIR at a shared FFmpeg 9 build.
set -euo pipefail
cd "$(dirname "$0")"
out=out/spectrum
mkdir -p "$out"
case "$(uname -s)" in
MINGW* | MSYS* | CYGWIN*)
  ext=.exe
  cp "$FFMPEG_DIR"/bin/*.dll "$out/"
  libraries="/LIBPATH:$(cygpath -w "$FFMPEG_DIR/lib")"
  # A windowed program, so opening it brings no console along.
  windowed="/SUBSYSTEM:WINDOWS /ENTRY:mainCRTStartup"
  ;;
*)
  ext=
  libraries=
  windowed=
  ;;
esac
LINK="$libraries" blood build sp.cli.main --release -o "$out/spectrum$ext" --db .blood/cli
LINK="$libraries $windowed" blood build sp.desktop.main --release -o "$out/spectrum-desktop$ext" --db .blood/desktop
