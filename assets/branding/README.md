# Spectrum app icon

`Spectrum.icon` is the native macOS icon source, authored with Apple Icon
Composer on its shared square enclosure so macOS owns the mask, material, and
appearance rendering. `spectrum-mark.png` is the color artwork: 2048 pixels,
full-bleed, placed at scale 0.5 to cover the whole 1024-point canvas, with
glass and translucency off. Never inset it into the safe area: the fill then
shows as a band around the art. `spectrum-mark-mono.png` is a white luminance
mask used only for the Clear and Tinted styles. Do not premask artwork.

`SpectrumDev.icon` is the same with warm art, for Spectrum Dev. `windows/`
holds each app's `.ico`: the art on a rounded square with a 6% margin, as
Windows 11 app icons are drawn, at 16 to 256 pixels.

Every icon is rendered from the Blender scene `source/spectrum-mark.py` by
`bash assets/branding/source/make-icons.sh` (macOS, with Blender installed).
`scripts/package-macos-icon.sh` compiles the package with `actool`, installing
both `Assets.car` and an `.icns` fallback. `scripts/stamp-macos-bundle.sh`
stamps the bundle's build number and Git revision into `Info.plist`.
