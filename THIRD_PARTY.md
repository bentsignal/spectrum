# Third-party notices

Spectrum is MIT licensed. Much of it is written from the ground up in
[Blood](https://github.com/anomalyco/blood), whose standard library and packages
(named exactly in `blood/package.lock`) it is built with. What comes from others:

**Libraries.** Footage and audio are read, and playback copies and exports
written, with FFmpeg, Copyright the FFmpeg developers, under the GNU Lesser
General Public License v2.1 or later. The macOS app carries FFmpeg's LGPL parts
(with zlib), built from its source by `blood/ffmpeg.sh`, inside its program;
Spectrum's source is public, so the program can be linked again with a modified
FFmpeg. Windows packages carry an LGPL shared build from
<https://github.com/BtbN/FFmpeg-Builds> beside the program. Both include its
license as `FFMPEG-LICENSE.txt`. Source: <https://ffmpeg.org/download.html>.

Text is shaped with HarfBuzz 8.2.2, Copyright its contributors, under the Old
MIT License; the source and the complete notice are in `third_party/harfbuzz`.

Releases are installed and updated with Velopack, Copyright its contributors,
under the MIT License: <https://github.com/velopack/velopack>.

**The font.** Text layers start with Ubuntu Light, designed by Dalton Maag,
under the Ubuntu Font Licence 1.0, included as
`UBUNTU-FONT-LICENCE-1.0.txt`: <https://ubuntu.com/legal/font-licence>.

**Rewritten from others' source.** These parts of Spectrum follow the source of
the projects named, and stay under their licenses:

| Part | Follows | License |
| --- | --- | --- |
| `blood/raw`, Camera RAW | [rawler](https://github.com/dnglab/dnglab/tree/main/rawler) 0.7.2, Copyright the dnglab contributors | LGPL 2.1 |
| `blood/raw`, JPEG XL | [jxl-oxide](https://github.com/tirr-c/jxl-oxide) | MIT or Apache-2.0 |
| `blood/window` | [GPUI](https://github.com/zed-industries/zed/tree/main/crates/gpui) 0.2.2, Copyright Zed Industries | Apache-2.0 |
| `blood/window`, curves and picture sheets | lyon, etagere | MIT or Apache-2.0 |
| `blood/window`, the gamma table | Windows Terminal, Copyright Microsoft | MIT |
| `blood/app/gpui` | [GPUI Component](https://github.com/longbridge/gpui-component) 0.5.1 | Apache-2.0 |
| `blood/app/icons.blood` | [Lucide](https://lucide.dev/license) | ISC |
| `blood/flex` | [taffy](https://github.com/DioxusLabs/taffy) | MIT |
| `blood/fonts` | ttf-parser 0.21.1, tiny-skia 0.11.4 | MIT or Apache-2.0, BSD-3-Clause |
| `blood/fonts`, Unicode 17 data and rules | unicode-bidi, unicode-linebreak, unicode-script, unicode-segmentation, ICU4X | MIT or Apache-2.0, Unicode-3.0 |
| `blood/image`, `blood/codecs` | image, tiff; Blood's image package | MIT or Apache-2.0 |
| `blood/bsqlite` | Blood's bsqlite package | Blood's |
| `blood/velopack` | the velopack crate | MIT |

Packages include this notice. Anyone distributing Spectrum should review what the
LGPL asks of the way they do it, and keep the source available as it is here.
