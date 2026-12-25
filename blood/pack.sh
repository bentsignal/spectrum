#!/usr/bin/env bash
# Packs the app that build.sh built into a Velopack release, in out/releases, as
# scripts/pack-release.sh packs the Rust app:
#
#   bash blood/pack.sh <stable|nightly|dev> <version> [package id]
#
# An id of your own, such as SpectrumBloodTest, makes an app that installs beside Spectrum and is
# never mistaken for it. SPECTRUM_FLAVOR=dev packs Spectrum Dev, which build.sh must have built too.
# Needs `vpk` on PATH, of the version .github/workflows/packages.yml names, and on Windows FFMPEG_DIR
# as build.sh does. On a Mac the app is signed with SPECTRUM_CODESIGN_IDENTITY (for this computer only
# without it), and notarized when SPECTRUM_NOTARY_PROFILE names a profile in SPECTRUM_KEYCHAIN; give
# build.sh SPECTRUM_VERSION and, for an id of your own, SPECTRUM_BUNDLE_ID.
set -euo pipefail
cd "$(dirname "$0")"
track="${1:?usage: pack.sh <stable|nightly|dev> <version> [package id]}"
version="${2:?usage: pack.sh <stable|nightly|dev> <version> [package id]}"
icon=Spectrum title=Spectrum
if [ "${SPECTRUM_FLAVOR:-}" = dev ]; then icon=SpectrumDev title="Spectrum Dev"; fi
id="${3:-$icon}" own_title="$title"
[ "$id" = "$icon" ] || title="$id"
case "$(uname -s)" in
MINGW* | MSYS*) channel="$track-win" ;;
Darwin) channel="$track-osx" ;;
*) echo "Releases are packed on macOS and Windows" >&2; exit 1 ;;
esac

out=out/releases work=out/pack app=out/pack/app
rm -rf -- "$out" "$work"
mkdir -p "$out" "$work"

# Packs what build.sh made as an app, and makes the disk image people download from what vpk signed.
pack_mac() {
  local bundle="out/$title.app" stage="$work/dmg" dmg="$out/$id-macOS.dmg" portable args
  if [ "$id" != "$icon" ]; then
    # An app of its own name, beside Spectrum in Applications.
    bundle="$work/$title.app"
    ditto "out/$own_title.app" "$bundle"
  fi
  "$bundle/Contents/MacOS/spectrum-desktop" --version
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
# Spectrum packed as Spectrum Dev would share its library and follow its releases, or the other way.
named="$("$app/spectrum-desktop.exe" --version)"
case "$named" in
"Spectrum Dev "*) built=SpectrumDev ;;
*) built=Spectrum ;;
esac
[ "$built" = "$icon" ] || { echo "out/spectrum holds $named, which cannot be packed as $icon" >&2; exit 1; }
echo "$named"
"$app/spectrum.exe" --version

vpk pack -u "$id" -v "$version" -p "$app" -e spectrum-desktop.exe --packTitle "$title" \
  -i "../assets/branding/windows/$icon.ico" -c "$channel" -o "$work" --delta None
setup=("$work"/*Setup.exe)
cp -- "${setup[0]}" "$out/$id-Windows-Setup.exe"
cp -- "$work/releases.$channel.json" "$work"/*-full.nupkg "$out/"
ls -l "$out"
