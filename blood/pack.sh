#!/usr/bin/env bash
# Packs the app that build.sh built into a Velopack release, in out/releases, as
# scripts/pack-release.sh packs the Rust app:
#
#   bash blood/pack.sh <stable|nightly|dev> <version> [package id]
#
# An id of your own, such as SpectrumBloodTest, makes an app that installs beside Spectrum and is
# never mistaken for it. SPECTRUM_FLAVOR=dev packs Spectrum Dev, which build.sh must have built too.
# Needs `vpk` on PATH, of the version .github/workflows/packages.yml names, and FFMPEG_DIR as
# build.sh does. Windows for now.
set -euo pipefail
cd "$(dirname "$0")"
track="${1:?usage: pack.sh <stable|nightly|dev> <version> [package id]}"
version="${2:?usage: pack.sh <stable|nightly|dev> <version> [package id]}"
icon=Spectrum title=Spectrum
if [ "${SPECTRUM_FLAVOR:-}" = dev ]; then icon=SpectrumDev title="Spectrum Dev"; fi
id="${3:-$icon}"
[ "$id" = "$icon" ] || title="$id"
case "$(uname -s)" in
MINGW* | MSYS*) channel="$track-win" ;;
*) echo "Releases are packed on Windows for now" >&2; exit 1 ;;
esac

out=out/releases work=out/pack app=out/pack/app
rm -rf -- "$out" "$work"
mkdir -p "$out" "$app"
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
