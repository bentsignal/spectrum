#!/usr/bin/env bash
# Builds the app and the command line into out/spectrum, ready to run: `bash blood/build.sh`.
# Needs `blood` and its LLVM on PATH, and FFMPEG_DIR at a shared FFmpeg 9 build.
# SPECTRUM_FLAVOR=dev builds Spectrum Dev: its icon, name, library, and releases are its own.
set -euo pipefail
cd "$(dirname "$0")"
out=out/spectrum
mkdir -p "$out"

# The program's icon, and the name and version Windows shows for it, as a file the linker takes.
resource() {
  local name=Spectrum title=Spectrum version
  if [ "${SPECTRUM_FLAVOR:-}" = dev ]; then name=SpectrumDev title="Spectrum Dev"; fi
  version="$(sed -n 's/^pub const VERSION: str = "\(.*\)"$/\1/p' app/main.blood)"
  cat > out/app.rc <<R
1 ICON "../../assets/branding/windows/$name.ico"
1 VERSIONINFO
FILEVERSION ${version//./,},0
PRODUCTVERSION ${version//./,},0
{
  BLOCK "StringFileInfo" { BLOCK "000004b0" {
    VALUE "FileDescription", "$title"
    VALUE "ProductName", "$title"
    VALUE "FileVersion", "$version"
    VALUE "ProductVersion", "$version"
  } }
  BLOCK "VarFileInfo" { VALUE "Translation", 0x0, 0x04b0 }
}
R
  llvm-rc -fo out/app.res out/app.rc
}

case "$(uname -s)" in
MINGW* | MSYS* | CYGWIN*)
  ext=.exe
  cp "$FFMPEG_DIR"/bin/*.dll "$out/"
  libraries="/LIBPATH:$(cygpath -w "$FFMPEG_DIR/lib")"
  resource
  # A windowed program, so opening it brings no console along. Blood adds a name and version of its own
  # to every program: of two, the linker keeps the first, which is ours.
  app="/SUBSYSTEM:WINDOWS /ENTRY:mainCRTStartup /FORCE:MULTIPLERES $(cygpath -w "$PWD/out/app.res")"
  ;;
*)
  ext=
  libraries=
  app=
  ;;
esac
to="$PWD/$out"
if [ "${SPECTRUM_FLAVOR:-}" = dev ]; then
  # Blood sets no constant from outside, so Spectrum Dev is built from a copy that says it is.
  copy=out/dev/blood
  rm -rf -- out/dev
  mkdir -p "$copy/.blood"
  git ls-files -z . | tar --null -T - -cf - | tar -xf - -C "$copy"
  (cd .. && git ls-files -z third_party | tar --null -T - -cf -) | tar -xf - -C out/dev
  [ ! -d .blood/pkgs ] || cp -r .blood/pkgs "$copy/.blood/"
  sed -i 's/^const DEV: bool = false$/const DEV: bool = true/' "$copy/library/place.blood"
  grep -q '^const DEV: bool = true$' "$copy/library/place.blood"
  cd "$copy"
fi
LINK="$libraries" blood build sp.cli.main --release -o "$to/spectrum$ext" --db .blood/cli
LINK="$libraries $app" blood build sp.app.main --release -o "$to/spectrum-desktop$ext" --db .blood/desktop
