#!/usr/bin/env bash
# Packs the app that build.sh built into a Velopack release, in out/releases:
#
#   bash blood/pack.sh <stable|pr> <version> [package id]
#
# `stable` is a release; `pr` is a pull request's dev build, which build.sh must have built with
# SPECTRUM_FLAVOR=dev, and no other. Both are Spectrum, so that one replaces the other in place. An id
# of your own, such as SpectrumBloodTest, makes an app that installs beside Spectrum and is never
# mistaken for it.
# Needs `vpk` on PATH, of the version .github/workflows/packages.yml names, and on Windows FFMPEG_DIR
# as build.sh does. On a Mac the app is signed with SPECTRUM_CODESIGN_IDENTITY (for this computer only
# without it), and notarized when SPECTRUM_NOTARY_PROFILE names a profile in SPECTRUM_KEYCHAIN; give
# build.sh SPECTRUM_VERSION and, for an id of your own, SPECTRUM_BUNDLE_ID. On Windows the programs and
# the installer are signed when SPECTRUM_WINDOWS_SIGN_PARAMS holds SignTool's options, and then the
# installer must come out signed.
set -euo pipefail
cd "$(dirname "$0")"
track="${1:?usage: pack.sh <stable|pr> <version> [package id]}"
version="${2:?usage: pack.sh <stable|pr> <version> [package id]}"
id="${3:-Spectrum}" title="${3:-Spectrum}"
case "$(uname -s)" in
MINGW* | MSYS*) channel="$track-win" ;;
Darwin) channel="$track-osx" ;;
*) echo "Releases are packed on macOS and Windows" >&2; exit 1 ;;
esac

# A release that is a dev build would open dev builds' library, and a dev build that is not would open
# the person's own: each track takes only its own kind.
built_as() {
  case "$("$1" --version)" in
  "Spectrum Dev "*) [ "$track" = pr ] || { echo "$1 is a dev build, which only the pr track takes" >&2; exit 1; } ;;
  "Spectrum "*) [ "$track" = stable ] || { echo "$1 is no dev build, which the $track track needs" >&2; exit 1; } ;;
  *) echo "$1 says it is neither Spectrum nor a dev build of it" >&2; exit 1 ;;
  esac
}
case "$track" in stable | pr) ;; *) echo "no such track: $track" >&2; exit 1 ;; esac

out=out/releases work=out/pack app=out/pack/app
rm -rf -- "$out" "$work"
mkdir -p "$out" "$work"

# Packs what build.sh made as an app, and makes the disk image people download from what vpk signed.
pack_mac() {
  local bundle="out/Spectrum.app" stage="$work/dmg" dmg="$out/$id-macOS.dmg" portable args
  if [ "$id" != Spectrum ]; then
    # An app of its own name, beside Spectrum in Applications.
    bundle="$work/$title.app"
    ditto out/Spectrum.app "$bundle"
  fi
  built_as "$bundle/Contents/MacOS/spectrum-desktop"
  args=(-u "$id" -v "$version" -p "$bundle" -e spectrum-desktop --packTitle "$title" -c "$channel"
    -o "$work" --delta None --noInst --signAppIdentity "${SPECTRUM_CODESIGN_IDENTITY:--}"
    --signEntitlements ../packaging/macos/Spectrum.entitlements)
  if [ -n "${SPECTRUM_NOTARY_PROFILE:-}" ]; then
    args+=(--notaryProfile "$SPECTRUM_NOTARY_PROFILE" --keychain "${SPECTRUM_KEYCHAIN:?}")
  fi
  vpk pack "${args[@]}"
  portable=("$work"/*Portable.zip)
  mkdir -p "$stage"
  ditto -x -k "${portable[0]}" "$stage"
  ln -s /Applications "$stage/Applications"
  # hdiutil sometimes finds the image busy on a fresh runner; try again.
  for attempt in 1 2 3; do
    hdiutil create -volname "$title" -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$dmg" && break
    [ "$attempt" != 3 ] || exit 1
    sleep 5
  done
  if [ -n "${SPECTRUM_CODESIGN_IDENTITY:-}" ]; then codesign --sign "$SPECTRUM_CODESIGN_IDENTITY" --timestamp "$dmg"; fi
  if [ -n "${SPECTRUM_NOTARY_PROFILE:-}" ]; then
    xcrun notarytool submit "$dmg" --keychain-profile "$SPECTRUM_NOTARY_PROFILE" --keychain "$SPECTRUM_KEYCHAIN" --wait
    xcrun stapler staple "$dmg"
  fi
}
if [ "$(uname -s)" = Darwin ]; then
  pack_mac
  cp -- "$work/releases.$channel.json" "$work"/*-full.nupkg "$out/"
  ls -l "$out"
  exit 0
fi

mkdir -p "$app"
# By name, so that nothing else lying in out/spectrum is shipped.
install -m 0755 out/spectrum/spectrum-desktop.exe out/spectrum/spectrum.exe "$app/"
install -m 0644 ../LICENSE ../THIRD_PARTY.md ../packaging/licenses/UBUNTU-FONT-LICENCE-1.0.txt "$app/"
install -m 0644 "${FFMPEG_DIR:?FFMPEG_DIR names the FFmpeg build that is packed}"/bin/*.dll "$app/"
install -m 0644 "$FFMPEG_DIR/LICENSE.txt" "$app/FFMPEG-LICENSE.txt"
built_as "$app/spectrum-desktop.exe"
"$app/spectrum-desktop.exe" --version
"$app/spectrum.exe" --version

signing=()
if [ -n "${SPECTRUM_WINDOWS_SIGN_PARAMS:-}" ]; then signing=(--signParams "$SPECTRUM_WINDOWS_SIGN_PARAMS"); fi
# Git Bash would read SignTool's "/fd ..." as a path and rewrite it, so vpk is given its arguments as written.
MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' vpk pack -u "$id" -v "$version" -p "$app" -e spectrum-desktop.exe \
  --packTitle "$title" -i ../assets/branding/windows/Spectrum.ico -c "$channel" -o "$work" --delta None "${signing[@]}"
setup=("$work"/*Setup.exe)
cp -- "${setup[0]}" "$out/$id-Windows-Setup.exe"
if [ -n "${SPECTRUM_WINDOWS_SIGN_PARAMS:-}" ]; then
  powershell -NoProfile -Command "if ((Get-AuthenticodeSignature -LiteralPath '$out/$id-Windows-Setup.exe').Status -ne 'Valid') { exit 1 }" \
    || { echo "The installer is not signed." >&2; exit 1; }
fi
cp -- "$work/releases.$channel.json" "$work"/*-full.nupkg "$out/"
ls -l "$out"
