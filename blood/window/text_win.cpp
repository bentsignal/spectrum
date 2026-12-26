// DirectWrite, used as GPUI's direct_write.rs uses it (see README.md): which face a family means,
// what shaping reports, and how a glyph becomes pixels. Lines and glyphs are kept in text.blood and
// scene.blood; only faces are kept here.
#include "inside_win.h"
#include <d3d11.h>
#include <dwrite_3.h>
#include <math.h>
#include "shaders_win.h"

struct Face {
    IDWriteFontFace3 *face;
    wchar_t *family;
    bool system;
};

// Which font a face from shaping is. Several can be the same font.
struct Known {
    wchar_t *name;  // PostScript name
    int weight, style, font;
};

template <class T> struct List {
    T *items;
    int count, room;
    bool add(T x) {
        if (count == room) {
            int more = room ? room * 2 : 16;
            T *to = (T *)realloc(items, (size_t)more * sizeof(T));
            if (!to) return false;
            items = to;
            room = more;
        }
        items[count++] = x;
        return true;
    }
};

static struct {
    IDWriteFactory5 *factory;
    IDWriteInMemoryFontFileLoader *loader;
    IDWriteFontSetBuilder1 *builder;
    IDWriteFontCollection1 *system, *custom;
    IDWriteTypography *features;
    wchar_t locale[LOCALE_NAME_MAX_LENGTH];
    wchar_t ui[LF_FACESIZE];
    float gamma[5];
    List<Face> faces;
    List<Known> known;
    List<SpGlyph> glyphs;  // of the last line shaped
} t;

static bool ready(void) {
    if (t.factory) return t.features != nullptr;
    if (FAILED(DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED, __uuidof(IDWriteFactory5), (IUnknown **)&t.factory))) return false;
    if (FAILED(t.factory->CreateInMemoryFontFileLoader(&t.loader))) return false;
    t.factory->RegisterFontFileLoader(t.loader);
    if (FAILED(t.factory->CreateFontSetBuilder(&t.builder))) return false;
    if (FAILED(t.factory->GetSystemFontCollection(FALSE, &t.system, TRUE))) return false;
    if (!GetUserDefaultLocaleName(t.locale, LOCALE_NAME_MAX_LENGTH)) wcscpy_s(t.locale, L"en-US");
    LOGFONTW ui = {};
    bool has = SystemParametersInfoW(SPI_GETICONTITLELOGFONT, sizeof ui, &ui, 0) && ui.lfFaceName[0];
    wcscpy_s(t.ui, has ? ui.lfFaceName : L"Segoe UI");
    return SUCCEEDED(t.factory->CreateTypography(&t.features));
}

void text_gamma(float out[5]) {
    static bool done;
    if (!done && ready()) {
        // From Windows Terminal, by way of GPUI: edges are corrected in the shader for blending that
        // is not linear.
        static const float ratios[13][4] = {
            {0.0000f / 4, 0.0000f / 4, 0.0000f / 4, 0.0000f / 4},   {0.0166f / 4, -0.0807f / 4, 0.2227f / 4, -0.0751f / 4},
            {0.0350f / 4, -0.1760f / 4, 0.4325f / 4, -0.1370f / 4}, {0.0543f / 4, -0.2821f / 4, 0.6302f / 4, -0.1876f / 4},
            {0.0739f / 4, -0.3963f / 4, 0.8167f / 4, -0.2287f / 4}, {0.0933f / 4, -0.5161f / 4, 0.9926f / 4, -0.2616f / 4},
            {0.1121f / 4, -0.6395f / 4, 1.1588f / 4, -0.2877f / 4}, {0.1300f / 4, -0.7649f / 4, 1.3159f / 4, -0.3080f / 4},
            {0.1469f / 4, -0.8911f / 4, 1.4644f / 4, -0.3234f / 4}, {0.1627f / 4, -1.0170f / 4, 1.6051f / 4, -0.3347f / 4},
            {0.1773f / 4, -1.1420f / 4, 1.7385f / 4, -0.3426f / 4}, {0.1908f / 4, -1.2652f / 4, 1.8650f / 4, -0.3476f / 4},
            {0.2031f / 4, -1.3864f / 4, 1.9851f / 4, -0.3501f / 4},
        };
        static const float norm13 = (float)(65536.0 / (255.0 * 255.0) * 4.0), norm24 = (float)(256.0 / 255.0 * 4.0);
        float gamma = 1.8f, contrast = 1.0f;
        IDWriteRenderingParams *p = nullptr;
        IDWriteRenderingParams1 *p1 = nullptr;
        if (SUCCEEDED(t.factory->CreateRenderingParams(&p)) && SUCCEEDED(p->QueryInterface(&p1))) {
            gamma = p1->GetGamma();
            contrast = p1->GetGrayscaleEnhancedContrast();
        }
        release(p1);
        release(p);
        int row = (int)roundf(gamma * 10.0f);
        const float *r = ratios[(row < 10 ? 10 : row > 22 ? 22 : row) - 10];
        t.gamma[0] = r[0] * norm13;
        t.gamma[1] = r[1] * norm24;
        t.gamma[2] = r[2] * norm13;
        t.gamma[3] = r[3] * norm24;
        t.gamma[4] = contrast;
        done = true;
    }
    memcpy(out, t.gamma, sizeof t.gamma);
}

// ---- Faces ----

// The text in the user's language, or else in English. Free it.
static wchar_t *localized(IDWriteLocalizedStrings *s) {
    UINT32 at = 0, len = 0;
    BOOL has = FALSE;
    if (FAILED(s->FindLocaleName(t.locale, &at, &has))) return nullptr;
    if (!has && (FAILED(s->FindLocaleName(L"en-US", &at, &has)) || !has)) return nullptr;
    if (FAILED(s->GetStringLength(at, &len))) return nullptr;
    wchar_t *out = (wchar_t *)calloc((size_t)len + 1, sizeof *out);
    if (out) s->GetString(at, out, len + 1);
    return out;
}

static wchar_t *postscript_name(IDWriteFontFace3 *face) {
    IDWriteLocalizedStrings *s = nullptr;
    BOOL has = FALSE;
    face->GetInformationalStrings(DWRITE_INFORMATIONAL_STRING_POSTSCRIPT_NAME, &s, &has);
    wchar_t *out = s && has ? localized(s) : nullptr;
    release(s);
    return out;
}

static int find_known(const wchar_t *name, int weight, int style) {
    // The newest wins, as in a map that is written over.
    for (int i = t.known.count - 1; i >= 0; i--) {
        const Known *k = &t.known.items[i];
        if (k->weight == weight && k->style == style && !wcscmp(k->name, name)) return k->font;
    }
    return -1;
}

static int face_from(IDWriteFontCollection1 *from, bool system, const wchar_t *family, int weight, DWRITE_FONT_STYLE style) {
    IDWriteFontSet *all = nullptr, *fits = nullptr;
    int font = -1;
    if (from && SUCCEEDED(from->GetFontSet(&all)))
        all->GetMatchingFonts(family, (DWRITE_FONT_WEIGHT)weight, DWRITE_FONT_STRETCH_NORMAL, style, &fits);
    UINT32 n = fits ? fits->GetFontCount() : 0;
    for (UINT32 i = 0; i < n && font < 0; i++) {
        IDWriteFontFaceReference *ref = nullptr;
        IDWriteFontFace3 *face = nullptr;
        if (SUCCEEDED(fits->GetFontFaceReference(i, &ref))) ref->CreateFontFace(&face);
        release(ref);
        wchar_t *name = face ? postscript_name(face) : nullptr;
        if (name && t.faces.add({face, _wcsdup(family), system})) {
            font = t.faces.count - 1;
            t.known.add({name, face->GetWeight(), face->GetStyle(), font});
        } else {
            free(name);
            release(face);
        }
    }
    release(fits);
    release(all);
    return font;
}

static int select_font(const wchar_t *family, int weight, DWRITE_FONT_STYLE style) {
    int font = face_from(t.custom, false, family, weight, style);
    if (font < 0) font = face_from(t.system, true, family, weight, style);
    if (font < 0) font = face_from(t.system, true, t.ui, weight, style);
    return font;
}

extern "C" int32_t sp_text_font(const char *family, size_t len, int32_t weight, int32_t italic) {
    if (!ready()) return -1;
    wchar_t *wide = widen(family, len);
    // GPUI's own names for fonts it does not carry.
    const wchar_t *name = !*wide || !wcscmp(wide, L".SystemUIFont") ? t.ui : wide;
    int font = select_font(name, weight, italic ? DWRITE_FONT_STYLE_ITALIC : DWRITE_FONT_STYLE_NORMAL);
    free(wide);
    return font;
}

static Face *face_at(int32_t font) { return font >= 0 && font < t.faces.count ? &t.faces.items[font] : nullptr; }

extern "C" void sp_text_font_box(int32_t font, float *out, size_t room) {
    Face *f = face_at(font);
    if (!f || room < 2) return;
    DWRITE_FONT_METRICS1 m;
    f->face->GetMetrics(&m);
    out[0] = (float)(m.glyphBoxRight - m.glyphBoxLeft) / (float)m.designUnitsPerEm;
    out[1] = (float)(m.glyphBoxTop - m.glyphBoxBottom) / (float)m.designUnitsPerEm;
}

extern "C" int32_t sp_text_add_font(const uint8_t *data, size_t len) {
    if (!ready()) return 0;
    IDWriteFontFile *file = nullptr;
    // Without an owner DirectWrite makes a copy of the bytes.
    if (FAILED(t.loader->CreateInMemoryFontFileReference(t.factory, data, (UINT32)len, nullptr, &file))) return 0;
    HRESULT r = t.builder->AddFontFile(file);
    release(file);
    IDWriteFontSet *set = nullptr;
    IDWriteFontCollection1 *all = nullptr;
    if (SUCCEEDED(r)) r = t.builder->CreateFontSet(&set);
    if (SUCCEEDED(r)) r = t.factory->CreateFontCollectionFromFontSet(set, &all);
    release(set);
    if (FAILED(r)) return 0;
    release(t.custom);
    t.custom = all;
    return 1;
}

extern "C" int32_t sp_text_families(void) {
    sp_text_out.len = 0;
    if (!ready()) return 0;
    IDWriteFontCollection1 *all[2] = {t.system, t.custom};
    for (IDWriteFontCollection1 *from : all) {
        UINT32 n = from ? from->GetFontFamilyCount() : 0;
        for (UINT32 i = 0; i < n; i++) {
            IDWriteFontFamily1 *family = nullptr;
            IDWriteLocalizedStrings *names = nullptr;
            if (SUCCEEDED(from->GetFontFamily(i, &family)) && SUCCEEDED(family->GetFamilyNames(&names))) {
                wchar_t *name = localized(names);
                if (name) {
                    bytes_add_wide(&sp_text_out, name, (int)wcslen(name));
                    bytes_add(&sp_text_out, "", 1);
                }
                free(name);
            }
            release(names);
            release(family);
        }
    }
    return (int32_t)sp_text_out.len;
}

// ---- Shaping ----

static bool has_color(IDWriteFontFace3 *face, UINT16 glyph) {
    FLOAT advance = 0;
    DWRITE_GLYPH_OFFSET offset = {0, 0};
    DWRITE_GLYPH_RUN run = {face, 14.0f, 1, &glyph, &advance, &offset, FALSE, 0};
    IDWriteColorGlyphRunEnumerator1 *layers = nullptr;
    HRESULT r = t.factory->TranslateColorGlyphRun(
        D2D1_POINT_2F{0, 0}, &run, nullptr,
        DWRITE_GLYPH_IMAGE_FORMATS_COLR | DWRITE_GLYPH_IMAGE_FORMATS_SVG | DWRITE_GLYPH_IMAGE_FORMATS_PNG |
            DWRITE_GLYPH_IMAGE_FORMATS_JPEG | DWRITE_GLYPH_IMAGE_FORMATS_PREMULTIPLIED_B8G8R8A8,
        DWRITE_MEASURING_MODE_NATURAL, nullptr, 0, &layers);
    release(layers);
    return SUCCEEDED(r);
}

static int font_of(IDWriteFontFace3 *face) {
    wchar_t *name = postscript_name(face);
    if (!name) return -1;
    int weight = face->GetWeight(), font = find_known(name, weight, face->GetStyle());
    if (font < 0) {
        IDWriteLocalizedStrings *names = nullptr;
        wchar_t *family = SUCCEEDED(face->GetFamilyNames(&names)) ? localized(names) : nullptr;
        release(names);
        if (family) font = select_font(family, weight, face->GetStyle());
        free(family);
        // The family may answer with another face; do not look for it at every line.
        if (font >= 0 && find_known(name, weight, face->GetStyle()) < 0) {
            t.known.add({name, weight, face->GetStyle(), font});
            return font;
        }
    }
    free(name);
    return font;
}

// Collects the glyph runs of a line instead of drawing them.
struct Collector final : IDWriteTextRenderer {
    const wchar_t *text = nullptr;
    size_t len = 0;
    float width = 0;
    size_t at16 = 0, at8 = 0;

    STDMETHODIMP QueryInterface(REFIID id, void **out) override {
        if (id == __uuidof(IUnknown) || id == __uuidof(IDWritePixelSnapping) || id == __uuidof(IDWriteTextRenderer)) {
            *out = this;
            return S_OK;
        }
        *out = nullptr;
        return E_NOINTERFACE;
    }
    STDMETHODIMP_(ULONG) AddRef() override { return 1; }
    STDMETHODIMP_(ULONG) Release() override { return 1; }
    STDMETHODIMP IsPixelSnappingDisabled(void *, BOOL *out) override {
        *out = FALSE;
        return S_OK;
    }
    STDMETHODIMP GetCurrentTransform(void *, DWRITE_MATRIX *out) override {
        *out = {1, 0, 0, 1, 0, 0};
        return S_OK;
    }
    STDMETHODIMP GetPixelsPerDip(void *, FLOAT *out) override {
        *out = 1;
        return S_OK;
    }

    // Moves forward to a place in the UTF-16 text and never back, which is how GPUI finds the bytes
    // of glyphs that run from right to left.
    void go_to(size_t to) {
        while (at8 < SIZE_MAX && at16 < to && at16 < len) {
            wchar_t c = text[at16];
            bool two = IS_HIGH_SURROGATE(c) && at16 + 1 < len;
            at8 += two ? 4 : c < 0x80 ? 1 : c < 0x800 ? 2 : 3;
            at16 += two ? 2 : 1;
        }
    }

    STDMETHODIMP DrawGlyphRun(void *, FLOAT, FLOAT, DWRITE_MEASURING_MODE, const DWRITE_GLYPH_RUN *run,
                              const DWRITE_GLYPH_RUN_DESCRIPTION *what, IUnknown *) override {
        IDWriteFontFace3 *face = nullptr;
        if (!run->glyphCount || !run->fontFace || FAILED(run->fontFace->QueryInterface(&face))) return S_OK;
        int font = font_of(face);
        bool color = font >= 0 && face->IsColorFont();
        UINT32 glyph = 0;
        for (UINT32 i = 0; font >= 0 && i < what->stringLength;) {
            // A cluster is the characters that share a first glyph.
            UINT32 end = i + 1, first = what->clusterMap[i];
            while (end < what->stringLength && what->clusterMap[end] == first) end++;
            UINT32 next = end < what->stringLength ? what->clusterMap[end] : run->glyphCount;
            go_to(what->textPosition + i);
            for (UINT32 n = next > first ? next - first : 0; n && glyph < run->glyphCount; n--, glyph++) {
                UINT16 id = run->glyphIndices[glyph];
                float shift = run->glyphOffsets ? run->glyphOffsets[glyph].advanceOffset : 0;
                t.glyphs.add({width + shift, (uint32_t)font, id, (uint32_t)at8, color && has_color(face, id)});
                width += run->glyphAdvances[glyph];
            }
            i = end;
        }
        face->Release();
        return S_OK;
    }
    STDMETHODIMP DrawUnderline(void *, FLOAT, FLOAT, const DWRITE_UNDERLINE *, IUnknown *) override { return E_NOTIMPL; }
    STDMETHODIMP DrawStrikethrough(void *, FLOAT, FLOAT, const DWRITE_STRIKETHROUGH *, IUnknown *) override { return E_NOTIMPL; }
    STDMETHODIMP DrawInlineObject(void *, FLOAT, FLOAT, IDWriteInlineObject *, BOOL, BOOL, IUnknown *) override { return E_NOTIMPL; }
};

extern "C" int32_t sp_text_shape(const char *text, size_t len, int32_t font, float size, SpLine *out) {
    *out = {};
    t.glyphs.count = 0;
    Face *f = face_at(font);
    if (!f) return 0;
    wchar_t *wide = widen(text, len);
    if (!wide) return 0;
    Collector lines;
    lines.text = wide;
    lines.len = wcslen(wide);
    // A zero inside the text ends it for wcslen but not for the shaper.
    if (len && lines.len < len) lines.len = (size_t)MultiByteToWideChar(CP_UTF8, 0, text, (int)len, nullptr, 0);
    IDWriteTextFormat *format = nullptr;
    IDWriteTextLayout *layout = nullptr;
    HRESULT r = t.factory->CreateTextFormat(f->family, f->system ? t.system : t.custom, f->face->GetWeight(), f->face->GetStyle(),
                                            DWRITE_FONT_STRETCH_NORMAL, size, t.locale, &format);
    if (SUCCEEDED(r)) r = t.factory->CreateTextLayout(wide, (UINT32)lines.len, format, INFINITY, INFINITY, &layout);
    if (SUCCEEDED(r)) r = layout->SetTypography(t.features, {0, (UINT32)lines.len});
    DWRITE_LINE_METRICS m[4] = {};
    UINT32 n = 0;
    if (SUCCEEDED(r)) r = layout->GetLineMetrics(m, 4, &n);
    if (SUCCEEDED(r)) r = layout->Draw(nullptr, &lines, 0, 0);
    release(layout);
    release(format);
    free(wide);
    if (FAILED(r)) return 0;
    *out = {lines.width, m[0].baseline, m[0].height - m[0].baseline, t.glyphs.count};
    return 1;
}

extern "C" void sp_text_glyphs(SpGlyph *out, size_t room) {
    size_t n = (size_t)t.glyphs.count < room ? (size_t)t.glyphs.count : room;
    if (n) memcpy(out, t.glyphs.items, n * sizeof *out);
}

// ---- Glyphs ----

static IDWriteGlyphRunAnalysis *analyze(Face *f, uint32_t glyph, float size, int32_t shift, float scale) {
    UINT16 id = (UINT16)glyph;
    FLOAT advance = 0;
    DWRITE_GLYPH_OFFSET offset = {0, 0};
    DWRITE_GLYPH_RUN run = {f->face, size, 1, &id, &advance, &offset, FALSE, 0};
    DWRITE_MATRIX to = {scale, 0, 0, scale, 0, 0};
    DWRITE_RENDERING_MODE1 mode;
    DWRITE_GRID_FIT_MODE fit;
    if (FAILED(f->face->GetRecommendedRenderingMode(size, 96, 96, &to, FALSE, DWRITE_OUTLINE_THRESHOLD_ANTIALIASED,
                                                    DWRITE_MEASURING_MODE_NATURAL, nullptr, &mode, &fit)))
        return nullptr;
    if (mode == DWRITE_RENDERING_MODE1_OUTLINE) mode = DWRITE_RENDERING_MODE1_NATURAL_SYMMETRIC;
    IDWriteGlyphRunAnalysis *a = nullptr;
    t.factory->CreateGlyphRunAnalysis(&run, &to, mode, DWRITE_MEASURING_MODE_NATURAL, fit, DWRITE_TEXT_ANTIALIAS_MODE_GRAYSCALE,
                                      (float)shift / 4.0f / scale, 0, &a);
    return a;
}

extern "C" int32_t sp_text_bounds(int32_t font, uint32_t glyph, float size, int32_t shift, float scale, SpRaster *out) {
    *out = {};
    Face *f = face_at(font);
    IDWriteGlyphRunAnalysis *a = f ? analyze(f, glyph, size, shift, scale) : nullptr;
    if (!a) return 0;
    RECT r = {};
    HRESULT ok = a->GetAlphaTextureBounds(DWRITE_TEXTURE_ALIASED_1x1, &r);
    a->Release();
    if (FAILED(ok)) return 0;
    if (r.right >= r.left) *out = {r.left, r.top, r.right - r.left, r.bottom - r.top};
    return 1;
}

// What puts the layers of an emoji together. Remade when the card is lost.
static struct {
    uint32_t age;
    ID3D11VertexShader *vs;
    ID3D11PixelShader *ps;
    ID3D11BlendState *blend;
    ID3D11SamplerState *sampler;
    ID3D11Buffer *params;
} e;

static bool emoji_ready(ID3D11Device *d) {
    if (e.age == gfx_age()) return e.params != nullptr;
    release(e.vs);
    release(e.ps);
    release(e.blend);
    release(e.sampler);
    release(e.params);
    e.age = gfx_age();
    D3D11_BLEND_DESC b = {};
    b.RenderTarget[0] = {TRUE, D3D11_BLEND_ONE, D3D11_BLEND_INV_SRC_ALPHA, D3D11_BLEND_OP_ADD, D3D11_BLEND_ONE,
                         D3D11_BLEND_INV_SRC_ALPHA, D3D11_BLEND_OP_ADD, D3D11_COLOR_WRITE_ENABLE_ALL};
    D3D11_SAMPLER_DESC s = {};
    s.Filter = D3D11_FILTER_MIN_MAG_MIP_POINT;
    s.AddressU = s.AddressV = s.AddressW = D3D11_TEXTURE_ADDRESS_BORDER;
    s.MaxAnisotropy = 1;
    s.ComparisonFunc = D3D11_COMPARISON_ALWAYS;
    D3D11_BUFFER_DESC p = {64, D3D11_USAGE_DYNAMIC, D3D11_BIND_CONSTANT_BUFFER, D3D11_CPU_ACCESS_WRITE, 0, 0};
    return SUCCEEDED(d->CreateVertexShader(emoji_vs, sizeof emoji_vs, nullptr, &e.vs)) &&
           SUCCEEDED(d->CreatePixelShader(emoji_ps, sizeof emoji_ps, nullptr, &e.ps)) &&
           SUCCEEDED(d->CreateBlendState(&b, &e.blend)) && SUCCEEDED(d->CreateSamplerState(&s, &e.sampler)) &&
           SUCCEEDED(d->CreateBuffer(&p, nullptr, &e.params));
}

static void draw_layer(ID3D11Device *d, ID3D11DeviceContext *c, const DWRITE_COLOR_GLYPH_RUN1 *layer, const DWRITE_MATRIX *to) {
    IDWriteGlyphRunAnalysis *a = nullptr;
    RECT r = {};
    if (FAILED(t.factory->CreateGlyphRunAnalysis(&layer->glyphRun, to, DWRITE_RENDERING_MODE1_NATURAL_SYMMETRIC,
                                                 DWRITE_MEASURING_MODE_NATURAL, DWRITE_GRID_FIT_MODE_DEFAULT,
                                                 DWRITE_TEXT_ANTIALIAS_MODE_GRAYSCALE, 0, 0, &a)))
        return;
    a->GetAlphaTextureBounds(DWRITE_TEXTURE_ALIASED_1x1, &r);
    int w = r.right - r.left, h = r.bottom - r.top;
    uint8_t *alpha = w > 0 && h > 0 ? (uint8_t *)calloc((size_t)w, (size_t)h) : nullptr;
    ID3D11Texture2D *texture = nullptr;
    ID3D11ShaderResourceView *view = nullptr;
    if (alpha && SUCCEEDED(a->CreateAlphaTexture(DWRITE_TEXTURE_ALIASED_1x1, &r, alpha, (UINT32)(w * h)))) {
        D3D11_TEXTURE2D_DESC desc = {(UINT)w, (UINT)h, 1, 1, DXGI_FORMAT_R8_UNORM, {1, 0}, D3D11_USAGE_DEFAULT, D3D11_BIND_SHADER_RESOURCE, 0, 0};
        D3D11_SUBRESOURCE_DATA data = {alpha, (UINT)w, 0};
        if (SUCCEEDED(d->CreateTexture2D(&desc, &data, &texture))) d->CreateShaderResourceView(texture, nullptr, &view);
    }
    D3D11_MAPPED_SUBRESOURCE at;
    if (view && SUCCEEDED(c->Map(e.params, 0, D3D11_MAP_WRITE_DISCARD, 0, &at))) {
        struct { int32_t bounds[4]; float color[4], gamma[5], pad[3]; } p = {
            {r.left, r.top, w, h}, {layer->runColor.r, layer->runColor.g, layer->runColor.b, layer->runColor.a}, {}, {}};
        text_gamma(p.gamma);
        memcpy(at.pData, &p, sizeof p);
        c->Unmap(e.params, 0);
        D3D11_VIEWPORT v = {(float)r.left, (float)r.top, (float)w, (float)h, 0, 1};
        c->PSSetShaderResources(0, 1, &view);
        c->RSSetViewports(1, &v);
        c->Draw(4, 0);
    }
    release(view);
    release(texture);
    free(alpha);
    a->Release();
}

static bool raster_color(Face *f, uint32_t glyph, float size, float scale, const SpRaster *at, uint8_t *out) {
    ID3D11Device *d = gfx_device();
    ID3D11DeviceContext *c = gfx_context();
    if (!d || !emoji_ready(d)) return false;
    UINT16 id = (UINT16)glyph;
    FLOAT advance = (float)at->w;
    DWRITE_GLYPH_OFFSET offset = {(float)-at->x / scale, (float)at->y / scale};
    DWRITE_GLYPH_RUN run = {f->face, size, 1, &id, &advance, &offset, FALSE, 0};
    DWRITE_MATRIX to = {scale, 0, 0, scale, 0, 0};
    IDWriteColorGlyphRunEnumerator1 *layers = nullptr;
    if (FAILED(t.factory->TranslateColorGlyphRun(D2D1_POINT_2F{0, 0}, &run, nullptr, DWRITE_GLYPH_IMAGE_FORMATS_COLR,
                                                 DWRITE_MEASURING_MODE_NATURAL, &to, 0, &layers)))
        return false;
    D3D11_TEXTURE2D_DESC desc = {(UINT)at->w, (UINT)at->h, 1, 1, DXGI_FORMAT_B8G8R8A8_UNORM, {1, 0}, D3D11_USAGE_DEFAULT, D3D11_BIND_RENDER_TARGET, 0, 0};
    ID3D11Texture2D *target = nullptr, *copy = nullptr;
    ID3D11RenderTargetView *view = nullptr;
    bool ok = SUCCEEDED(d->CreateTexture2D(&desc, nullptr, &target)) && SUCCEEDED(d->CreateRenderTargetView(target, nullptr, &view));
    desc.Usage = D3D11_USAGE_STAGING;
    desc.BindFlags = 0;
    desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    ok = ok && SUCCEEDED(d->CreateTexture2D(&desc, nullptr, &copy));
    if (ok) {
        static const float clear[4] = {0, 0, 0, 0};
        c->ClearRenderTargetView(view, clear);
        c->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLESTRIP);
        c->VSSetShader(e.vs, nullptr, 0);
        c->PSSetShader(e.ps, nullptr, 0);
        c->VSSetConstantBuffers(0, 1, &e.params);
        c->PSSetConstantBuffers(0, 1, &e.params);
        c->PSSetSamplers(0, 1, &e.sampler);
        c->OMSetRenderTargets(1, &view, nullptr);
        c->OMSetBlendState(e.blend, nullptr, 0xffffffff);
        // The first run is there before the first step.
        BOOL more = TRUE;
        while (more) {
            const DWRITE_COLOR_GLYPH_RUN1 *layer = nullptr;
            if (FAILED(layers->GetCurrentRun(&layer))) {
                ok = false;
                break;
            }
            if ((layer->glyphImageFormat & ~DWRITE_GLYPH_IMAGE_FORMATS_TRUETYPE) == DWRITE_GLYPH_IMAGE_FORMATS_COLR) draw_layer(d, c, layer, &to);
            if (FAILED(layers->MoveNext(&more))) more = FALSE;
        }
        ID3D11ShaderResourceView *none = nullptr;
        c->PSSetShaderResources(0, 1, &none);
        c->OMSetRenderTargets(0, nullptr, nullptr);
        c->CopyResource(copy, target);
    }
    D3D11_MAPPED_SUBRESOURCE m;
    if (ok) ok = SUCCEEDED(c->Map(copy, 0, D3D11_MAP_READ, 0, &m));
    for (int y = 0; ok && y < at->h; y++) {
        const uint8_t *from = (const uint8_t *)m.pData + (size_t)y * m.RowPitch;
        for (int x = 0; x < at->w; x++, from += 4, out += 4) {
            // The layers left color times alpha; the atlas holds plain color.
            float back = from[3] ? 255.0f / (float)from[3] : 1.0f;
            for (int i = 0; i < 3; i++) {
                float v = (float)from[2 - i] * back;
                out[i] = v >= 255.0f ? 255 : (uint8_t)v;
            }
            out[3] = from[3];
        }
    }
    if (ok) c->Unmap(copy, 0);
    release(copy);
    release(view);
    release(target);
    release(layers);
    return ok;
}

extern "C" int32_t sp_text_raster(int32_t font, uint32_t glyph, float size, int32_t shift, float scale, int32_t emoji,
                                  const SpRaster *at, uint8_t *out, size_t room) {
    Face *f = face_at(font);
    size_t n = at->w > 0 && at->h > 0 ? (size_t)at->w * (size_t)at->h : 0;
    if (!f || !n || room < (emoji ? n * 4 : n)) return 0;
    if (emoji && raster_color(f, glyph, size, scale, at, out)) return 1;
    IDWriteGlyphRunAnalysis *a = analyze(f, glyph, size, shift, scale);
    if (!a) return 0;
    RECT r = {at->x, at->y, at->x + at->w, at->y + at->h};
    HRESULT ok = a->CreateAlphaTexture(DWRITE_TEXTURE_ALIASED_1x1, &r, out, (UINT32)n);
    a->Release();
    if (FAILED(ok)) return 0;
    if (emoji) {
        // A color format the layers do not cover: its shape in black.
        for (size_t i = n; i-- > 0;) {
            uint8_t v = out[i];
            memset(out + i * 4, 0, 3);
            out[i * 4 + 3] = v;
        }
    }
    return 1;
}
