# HarfBuzz

The source of [HarfBuzz 8.2.2](https://github.com/harfbuzz/harfbuzz/releases/tag/8.2.2),
unchanged, as far as shaping and subsetting need it. Its license is in `COPYING`.
`blood/fonts/harfbuzz.cc` builds it as one file, `src/harfbuzz.cc`.

It stays at this version on purpose: text already on people's canvases must keep its
shape. A newer one needs a look at what that changes first.
