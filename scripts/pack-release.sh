#!/usr/bin/env bash
# Packs the app that package-spectrum.sh built into a Velopack release, in
# target/releases:
#
#   bash scripts/pack-release.sh <stable|nightly|dev> <version>
#
# The channel is the track on this system (nightly-osx, dev-win, ...), so one
# GitHub release holds both systems' files. On macOS the app is signed with
# SPECTRUM_CODESIGN_IDENTITY (ad hoc without it) and notarized when
# SPECTRUM_NOTARY_PROFILE names a notarytool profile in SPECTRUM_KEYCHAIN.
# Each system also gets a plainly named download: Spectrum-macOS.zip or
# Spectrum-Windows-Setup.exe (SpectrumDev-... for Spectrum Dev).
set -euo pipefail
repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"
track="${1:?usage: pack-release.sh <stable|nightly|dev> <version>}"
version="${2:?usage: pack-release.sh <stable|nightly|dev> <version>}"
id=Spectrum
title=Spectrum
if [[ "${SPECTRUM_FLAVOR:-}" == dev ]]; then
  id=SpectrumDev
  title="Spectrum Dev"
fi
out="$repo_root/target/releases"
rm -rf -- "$out"
mkdir -p "$out"

case "$(uname -s)" in
  Darwin)
    channel="$track-osx"
    args=(-u "$id" -v "$version" -p "target/dist/$title.app" -e spectrum-desktop
      --packTitle "$title" -c "$channel" -o "$out" --delta None --noInst
      --signAppIdentity "${SPECTRUM_CODESIGN_IDENTITY:--}"
      --signEntitlements packaging/macos/Spectrum.entitlements)
    if [[ -n "${SPECTRUM_NOTARY_PROFILE:-}" ]]; then
      args+=(--notaryProfile "$SPECTRUM_NOTARY_PROFILE" --keychain "${SPECTRUM_KEYCHAIN:?}")
    fi
    vpk pack "${args[@]}"
    portable=("$out"/*Portable.zip)
    cp -- "${portable[0]}" "$out/$id-macOS.zip"
    ;;
  MINGW*|MSYS*)
    channel="$track-win"
    vpk pack -u "$id" -v "$version" -p target/dist/spectrum -e spectrum-desktop.exe \
      --packTitle "$title" -i "assets/branding/windows/$id.ico" -c "$channel" -o "$out" \
      --delta None
    setup=("$out"/*Setup.exe)
    cp -- "${setup[0]}" "$out/$id-Windows-Setup.exe"
    ;;
  *) echo "Releases are packed on macOS and Windows" >&2; exit 1 ;;
esac
test -f "$out/releases.$channel.json"
ls -l "$out"
