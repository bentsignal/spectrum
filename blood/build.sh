#!/usr/bin/env bash
# Builds the app and the command line into out/spectrum, ready to run: `bash blood/build.sh`.
# Needs `blood` and its LLVM on PATH, and FFMPEG_DIR at a shared FFmpeg 9 build.
# On a Mac it makes out/Spectrum.app as well. That needs Xcode,
# and ffmpeg.sh builds the FFmpeg if FFMPEG_DIR names none. SPECTRUM_VERSION, SPECTRUM_BUNDLE_ID, and
# SPECTRUM_CODESIGN_IDENTITY with SPECTRUM_APPLE_TEAM_ID set what the bundle says and who signs it.
# SPECTRUM_FLAVOR=dev makes a dev build: Spectrum with the warm icon, named Spectrum Dev, with a library
# of its own (blood/library/place.blood); SPECTRUM_PULL_REQUEST names the pull request it is made from.
set -euo pipefail
cd "$(dirname "$0")"
out=out/spectrum
mkdir -p "$out"

# The program's icon, and the name and version Windows shows for it, as a file the linker takes.
resource() {
  local name=Spectrum title=Spectrum
  if [ "${SPECTRUM_FLAVOR:-}" = dev ]; then name=SpectrumDev title="Spectrum Dev"; fi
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

# The app as macOS wants it: one folder with the program, its icon, and what it says about itself.
bundle() {
  # A dev build is installed in Spectrum's place, so only its icon and name are its own.
  local icon=Spectrum title=Spectrum id="${SPECTRUM_BUNDLE_ID:-com.bentsignal.spectrum}" app plist
  if [ "${SPECTRUM_FLAVOR:-}" = dev ]; then icon=SpectrumDev title="Spectrum Dev"; fi
  app="$root/out/Spectrum.app" plist="$root/out/Spectrum.app/Contents/Info.plist"
  rm -rf -- "$app"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  install -m 0755 "$to/spectrum-desktop" "$app/Contents/MacOS/spectrum-desktop"
  # The app is also its command line when started as `spectrum`.
  ln -s spectrum-desktop "$app/Contents/MacOS/spectrum"
  install -m 0644 "$root/../packaging/macos/Info.plist" "$plist"
  plutil -replace CFBundleIdentifier -string "$id" "$plist"
  plutil -replace CFBundleName -string "$title" "$plist"
  plutil -replace CFBundleDisplayName -string "$title" "$plist"
  plutil -replace CFBundleIconFile -string "$icon.icns" "$plist"
  plutil -replace CFBundleIconName -string "$icon" "$plist"
  plutil -replace CFBundleShortVersionString -string "${SPECTRUM_VERSION:-$version}" "$plist"
  # Blood's programs run on nothing older.
  plutil -replace LSMinimumSystemVersion -string "$MACOSX_DEPLOYMENT_TARGET" "$plist"
  bash "$root/../scripts/stamp-macos-bundle.sh" "$plist"
  bash "$root/../scripts/package-macos-icon.sh" "$root/../assets/branding/$icon.icon" "$app/Contents/Resources/$icon.icns"
  install -m 0644 "$root/../LICENSE" "$root/../THIRD_PARTY.md" "$root/../packaging/licenses/UBUNTU-FONT-LICENCE-1.0.txt" "$app/Contents/Resources/"
  if [ -f "$FFMPEG_DIR/LICENSE.txt" ]; then install -m 0644 "$FFMPEG_DIR/LICENSE.txt" "$app/Contents/Resources/FFMPEG-LICENSE.txt"; fi
  if [ -n "${SPECTRUM_CODESIGN_IDENTITY:-}" ]; then
    codesign --force --options runtime --timestamp --sign "$SPECTRUM_CODESIGN_IDENTITY" "$app"
    codesign -dv --verbose=4 "$app" 2>&1 | grep -x "TeamIdentifier=${SPECTRUM_APPLE_TEAM_ID:?missing signing team}"
  else
    codesign --force --sign - "$app"
  fi
  codesign --verify --deep --strict "$app"
  "$app/Contents/MacOS/spectrum-desktop" --version
  "$app/Contents/MacOS/spectrum" --version
}

root="$PWD"
version="$(sed -n 's/^pub const VERSION: str = "\(.*\)"$/\1/p' app/main.blood)"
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
Darwin)
  ext=
  libraries=
  app=
  export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-15.0}"
  if [ -z "${FFMPEG_DIR:-}" ]; then FFMPEG_DIR="$(bash ffmpeg.sh)"; fi
  export LIBRARY_PATH="$FFMPEG_DIR/lib${LIBRARY_PATH:+:$LIBRARY_PATH}"
  ;;
*)
  ext=
  libraries=
  app=
  ;;
esac
to="$PWD/$out"
# Downloads the packages package.lock names, unless they are here already.
blood pkg fetch
if [ "${SPECTRUM_FLAVOR:-}" = dev ]; then
  # Blood sets no constant from outside, so a dev build is built from a copy that says it is one.
  copy=out/dev/blood
  rm -rf -- out/dev
  mkdir -p "$copy/.blood"
  git ls-files -z . | tar --null -T - -cf - | tar -xf - -C "$copy"
  (cd .. && git ls-files -z third_party | tar --null -T - -cf -) | tar -xf - -C out/dev
  [ ! -d .blood/pkgs ] || cp -r .blood/pkgs "$copy/.blood/"
  # A Mac's sed has no way to say -i that the others take too.
  sed 's/^const DEV: bool = false$/const DEV: bool = true/' library/place.blood > "$copy/library/place.blood"
  grep -q '^const DEV: bool = true$' "$copy/library/place.blood"
  pr="${SPECTRUM_PULL_REQUEST:-0}"
  sed "s/^const PULL_REQUEST: u64 = 0$/const PULL_REQUEST: u64 = $pr/" app/updates.blood > "$copy/app/updates.blood"
  grep -q "^const PULL_REQUEST: u64 = $pr$" "$copy/app/updates.blood"
  cd "$copy"
fi
LINK="$libraries" blood build sp.cli.main --release -o "$to/spectrum$ext" --db .blood/cli
LINK="$libraries $app" blood build sp.app.main --release -o "$to/spectrum-desktop$ext" --db .blood/desktop
if [ "$(uname -s)" = Darwin ]; then bundle; fi
