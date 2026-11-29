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
#
# What remains is only what a release publishes: the download (Spectrum-
# macOS.dmg, to drag into Applications, or Spectrum-Windows-Setup.exe;
# SpectrumDev-... for Spectrum Dev), and the package and feed the app
# updates from.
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
work="$repo_root/target/pack"
rm -rf -- "$out" "$work"
mkdir -p "$out" "$work"

case "$(uname -s)" in
  Darwin)
    channel="$track-osx"
    args=(-u "$id" -v "$version" -p "target/dist/$title.app" -e spectrum-desktop
      --packTitle "$title" -c "$channel" -o "$work" --delta None --noInst
      --signAppIdentity "${SPECTRUM_CODESIGN_IDENTITY:--}"
      --signEntitlements packaging/macos/Spectrum.entitlements)
    if [[ -n "${SPECTRUM_NOTARY_PROFILE:-}" ]]; then
      args+=(--notaryProfile "$SPECTRUM_NOTARY_PROFILE" --keychain "${SPECTRUM_KEYCHAIN:?}")
    fi
    vpk pack "${args[@]}"
    # The disk image holds the app vpk signed and notarized, beside a link
    # to Applications to drag it onto.
    portable=("$work"/*Portable.zip)
    stage="$work/dmg"
    mkdir -p "$stage"
    ditto -x -k "${portable[0]}" "$stage"
    ln -s /Applications "$stage/Applications"
    dmg="$out/$id-macOS.dmg"
    # hdiutil sometimes finds the image busy on a fresh runner; try again.
    for attempt in 1 2 3; do
      hdiutil create -volname "$title" -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$dmg" \
        && break
      [[ $attempt == 3 ]] && exit 1
      sleep 5
    done
    if [[ -n "${SPECTRUM_CODESIGN_IDENTITY:-}" ]]; then
      codesign --sign "$SPECTRUM_CODESIGN_IDENTITY" --timestamp "$dmg"
    fi
    if [[ -n "${SPECTRUM_NOTARY_PROFILE:-}" ]]; then
      xcrun notarytool submit "$dmg" --keychain-profile "$SPECTRUM_NOTARY_PROFILE" \
        --keychain "$SPECTRUM_KEYCHAIN" --wait
      xcrun stapler staple "$dmg"
    fi
    ;;
  MINGW*|MSYS*)
    channel="$track-win"
    vpk pack -u "$id" -v "$version" -p target/dist/spectrum -e spectrum-desktop.exe \
      --packTitle "$title" -i "assets/branding/windows/$id.ico" -c "$channel" -o "$work" \
      --delta None
    setup=("$work"/*Setup.exe)
    cp -- "${setup[0]}" "$out/$id-Windows-Setup.exe"
    ;;
  *) echo "Releases are packed on macOS and Windows" >&2; exit 1 ;;
esac
cp -- "$work/releases.$channel.json" "$work"/*-full.nupkg "$out/"
ls -l "$out"
