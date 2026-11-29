#!/usr/bin/env bash
# Renders every app icon from the Blender scene: the macOS Icon Composer
# packages for Spectrum and Spectrum Dev, and their Windows .ico files.
#
#   bash assets/branding/source/make-icons.sh
#
# Needs macOS (sips) and Blender; set BLENDER if it is not in /Applications.
set -euo pipefail
here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
branding="$(dirname -- "$here")"
blender="${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}"
work="$(mktemp -d "${TMPDIR:-/tmp}/spectrum-icons.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT

render() {
  "$blender" -b --factory-startup -P "$here/spectrum-mark.py" -- "$work" 2048 "$@" >/dev/null
}
render
render dev

# macOS: Spectrum Dev's package is Spectrum's with the warm art.
install -m 0644 "$work/spectrum-mark.png" "$work/spectrum-mark-mono.png" \
  "$branding/Spectrum.icon/Assets/"
rm -rf -- "$branding/SpectrumDev.icon"
cp -R "$branding/Spectrum.icon" "$branding/SpectrumDev.icon"
install -m 0644 "$work/spectrum-dev-mark.png" "$branding/SpectrumDev.icon/Assets/spectrum-mark.png"
install -m 0644 "$work/spectrum-dev-mark-mono.png" "$branding/SpectrumDev.icon/Assets/spectrum-mark-mono.png"

# Windows draws icons as they are, so the art gets its own rounded square.
windows_icon() {
  local art="$1" name="$2"
  "$blender" -b --factory-startup -P "$here/windows-plate.py" -- "$art" "$work/$name-1024.png" >/dev/null
  local sizes=(256 64 48 40 32 24 20 16) pngs=()
  for size in "${sizes[@]}"; do
    sips -z "$size" "$size" "$work/$name-1024.png" --out "$work/$name-$size.png" >/dev/null
    pngs+=("$work/$name-$size.png")
  done
  python3 -I "$here/pack-ico.py" "$branding/windows/$name.ico" "${pngs[@]}"
}
mkdir -p "$branding/windows"
windows_icon "$work/spectrum-mark.png" Spectrum
windows_icon "$work/spectrum-dev-mark.png" SpectrumDev
echo "Icons written to $branding"
