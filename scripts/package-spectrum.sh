#!/usr/bin/env bash
# Builds and packages the app into target/dist.
#
#   SPECTRUM_PROFILE   Cargo profile: release (default) or fast
#   SPECTRUM_FLAVOR    dev builds Spectrum Dev, a separate app
#   SPECTRUM_VERSION   the release version stamped into the Mac bundle
set -euo pipefail
repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"
profile="${SPECTRUM_PROFILE:-release}"
title=Spectrum
icon=Spectrum
if [[ "${SPECTRUM_FLAVOR:-}" == dev ]]; then
  title="Spectrum Dev"
  icon=SpectrumDev
fi
# macOS and Linux packages carry FFmpeg inside the binary; Windows carries
# the LGPL build named by FFMPEG_DIR beside it.
features=()
case "$(uname -s)" in
  Darwin|Linux) features=(--features spectrum-desktop/static-ffmpeg,spectrum/static-ffmpeg) ;;
esac
cargo build --profile "$profile" --locked -p spectrum-desktop -p spectrum "${features[@]}"
built="target/$profile"

case "$(uname -s)" in
  Darwin)
    bundle="$repo_root/target/dist/$title.app"
    if [[ -e "$bundle" || -L "$bundle" ]]; then
      [[ -d "$bundle" && ! -L "$bundle" && "$(realpath "$bundle")" == "$bundle" ]] || exit 1
      rm -rf -- "$bundle"
    fi
    mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
    # The app is also its command line when started as `spectrum`, so the
    # command agents and terminals use is a link to it.
    install -m 0755 "$built/spectrum-desktop" "$bundle/Contents/MacOS/spectrum-desktop"
    ln -s spectrum-desktop "$bundle/Contents/MacOS/spectrum"
    install -m 0644 packaging/macos/Info.plist "$bundle/Contents/Info.plist"
    plist="$bundle/Contents/Info.plist"
    if [[ "${SPECTRUM_FLAVOR:-}" == dev ]]; then
      plutil -replace CFBundleIdentifier -string com.bentsignal.spectrum.dev "$plist"
      plutil -replace CFBundleName -string "$title" "$plist"
      plutil -replace CFBundleDisplayName -string "$title" "$plist"
      plutil -replace CFBundleIconFile -string "$icon.icns" "$plist"
      plutil -replace CFBundleIconName -string "$icon" "$plist"
    fi
    if [[ -n "${SPECTRUM_VERSION:-}" ]]; then
      plutil -replace CFBundleShortVersionString -string "$SPECTRUM_VERSION" "$plist"
    fi
    bash scripts/stamp-macos-bundle.sh "$plist"
    bash scripts/package-macos-icon.sh "assets/branding/$icon.icon" "$bundle/Contents/Resources/$icon.icns"
    install -m 0644 LICENSE THIRD_PARTY.md packaging/licenses/UBUNTU-FONT-LICENCE-1.0.txt "$bundle/Contents/Resources/"
    if [[ -n "${SPECTRUM_CODESIGN_IDENTITY:-}" ]]; then
      codesign --force --options runtime --timestamp --sign "$SPECTRUM_CODESIGN_IDENTITY" "$bundle"
      actual_team="$(codesign -dv --verbose=4 "$bundle" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
      [[ "$actual_team" == "${SPECTRUM_APPLE_TEAM_ID:?missing signing team}" ]]
    else
      codesign --force --sign - "$bundle"
    fi
    codesign --verify --deep --strict "$bundle"
    "$bundle/Contents/MacOS/spectrum-desktop" --version
    "$bundle/Contents/MacOS/spectrum" --version
    ;;
  Linux|MINGW*|MSYS*)
    suffix=""
    [[ "$(uname -s)" == Linux ]] || suffix=".exe"
    destination="$repo_root/target/dist/spectrum"
    mkdir -p "$destination"
    install -m 0755 "$built/spectrum-desktop$suffix" "$destination/spectrum-desktop$suffix"
    if [[ -z "$suffix" ]]; then
      ln -sf spectrum-desktop "$destination/spectrum"
    else
      # Windows links need extra rights, so it keeps its own command line.
      install -m 0755 "$built/spectrum$suffix" "$destination/spectrum$suffix"
    fi
    install -m 0644 LICENSE THIRD_PARTY.md packaging/licenses/UBUNTU-FONT-LICENCE-1.0.txt "$destination/"
    if [[ -n "$suffix" ]]; then
      install -m 0644 "${FFMPEG_DIR:?FFMPEG_DIR names the FFmpeg build Windows packages carry}"/bin/*.dll "$destination/"
      install -m 0644 "$FFMPEG_DIR/LICENSE.txt" "$destination/FFMPEG-LICENSE.txt"
    fi
    "$destination/spectrum-desktop$suffix" --version
    "$destination/spectrum$suffix" --version
    ;;
  *) echo "Unsupported packaging platform" >&2; exit 1 ;;
esac
