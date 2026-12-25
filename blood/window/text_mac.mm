// CoreText as GPUI and its fork of font-kit use it (see README.md): which face of a family is taken,
// how a line is shaped, where a glyph's pixels lie, and how they are drawn. Numbers go through 32 bits
// in the same places, so that they round the same.
#include "inside_mac.h"
#import <CoreText/CoreText.h>
#include <math.h>
#include <string>
#include <vector>

enum { NORMAL, ITALIC, OBLIQUE };
constexpr int VARIANTS = 4, LOOK_SIZE = 16;

/// Something of CoreFoundation's that is let go at the end.
template <class T> struct Held {
    T it;
    explicit Held(T t) : it(t) {}
    ~Held() { if (it) CFRelease(it); }
    Held(const Held &) = delete;
    Held &operator=(const Held &) = delete;
    explicit operator bool() const { return it != nullptr; }
};

/// A font at the size GPUI keeps it in. Faces are never let go: lines and textures count on their
/// numbers.
struct Face {
    CTFontRef font;
    CTFontRef sized;  // at the size asked for last
    CGFloat size;
    float per_point;  // of the font's own units
    float units;
    bool emoji;
    int style;
    float weight, stretch;
};
struct Known { std::string name; int32_t face; };
struct Family { std::string name; std::vector<int32_t> faces; };
struct Given { std::string family, name; CTFontRef font; };

static struct {
    std::vector<Face> faces;
    std::vector<Known> known;  // by PostScript name
    std::vector<Family> families;
    std::vector<Given> given;  // fonts from memory
    std::vector<SpGlyph> glyphs;
} t;

static std::string text_of(CFStringRef s) {
    if (!s) return {};
    CFIndex len = CFStringGetLength(s), room = CFStringGetMaximumSizeForEncoding(len, kCFStringEncodingUTF8) + 1;
    std::string out((size_t)room, '\0');
    CFIndex used = 0;
    CFStringGetBytes(s, CFRangeMake(0, len), kCFStringEncodingUTF8, '?', false, (UInt8 *)out.data(), room, &used);
    out.resize((size_t)used);
    return out;
}

static std::string postscript_name(CTFontRef font) {
    Held<CFStringRef> name(CTFontCopyPostScriptName(font));
    return text_of(name.it);
}

// ---- Faces ----

/// Where `v` lies between the steps, as a number of steps.
static float steps_to(float v, const float *steps, int count) {
    int upper = 0;
    while (upper < count && steps[upper] < v) upper++;
    if (upper < count && steps[upper] == v) return (float)upper;
    if (upper == 0 || upper >= count) return (float)upper;
    float low = steps[upper - 1];
    return (float)(upper - 1) + (v - low) / (steps[upper] - low);
}

static float weight_of(float core_text) {
    static const float steps[9] = {-0.7f, -0.5f, -0.23f, 0.0f, 0.2f, 0.3f, 0.4f, 0.6f, 0.8f};
    return steps_to(core_text, steps, 9) * 100.0f + 100.0f;
}

static float stretch_of(float core_text) {
    enum { COUNT = 9 };
    static const float steps[COUNT] = {0.5f, 0.625f, 0.75f, 0.875f, 1.0f, 1.125f, 1.25f, 1.5f, 2.0f};
    float at = (core_text + 1.0f) * 4.0f;
    if (!(at > 0)) return steps[0];
    if (at >= COUNT - 1) return steps[COUNT - 1];
    int low = (int)at;
    return steps[low] + (steps[low + 1] - steps[low]) * (at - (float)low);
}

/// One of a font's traits, or false when the font does not say it as a number.
static bool trait(CFDictionaryRef traits, CFStringRef name, double *out) {
    CFTypeRef v = CFDictionaryGetValue(traits, name);
    return v && CFGetTypeID(v) == CFNumberGetTypeID() && CFNumberGetValue((CFNumberRef)v, kCFNumberDoubleType, out);
}

/// Adds a face, which takes `font` over, and gives its number. The newest of a name is the one that
/// shaped lines find.
static int32_t add_face(CTFontRef font, const std::string &name) {
    Face f = {};
    f.font = font;
    f.units = (float)CTFontGetUnitsPerEm(font);
    f.per_point = (float)((double)CTFontGetUnitsPerEm(font) / CTFontGetSize(font));
    f.emoji = name == "AppleColorEmoji" || name == ".AppleColorEmojiUI";
    Held<CFDictionaryRef> traits(CTFontCopyTraits(font));
    double weight = 0, width = 0, slant = 0;
    if (traits) {
        trait(traits.it, kCTFontWeightTrait, &weight);
        trait(traits.it, kCTFontWidthTrait, &width);
        trait(traits.it, kCTFontSlantTrait, &slant);
    }
    f.style = CTFontGetSymbolicTraits(font) & kCTFontTraitItalic ? ITALIC : slant > 0 ? OBLIQUE : NORMAL;
    f.weight = weight_of((float)weight);
    f.stretch = stretch_of((float)width);
    int32_t at = (int32_t)t.faces.size();
    t.faces.push_back(f);
    for (Known &k : t.known) {
        if (k.name == name) {
            k.face = at;
            return at;
        }
    }
    t.known.push_back({name, at});
    return at;
}

/// The face of a font that CoreText chose for part of a line.
static int32_t face_for(CTFontRef font) {
    std::string name = postscript_name(font);
    for (const Known &k : t.known) {
        if (k.name == name) return k.face;
    }
    Held<CGFontRef> plain(CTFontCopyGraphicsFont(font, nullptr));
    return add_face(CTFontCreateWithGraphicsFont(plain.it, LOOK_SIZE, nullptr, nullptr), name);
}

static Face *face_at(int32_t i) { return i >= 0 && (size_t)i < t.faces.size() ? &t.faces[(size_t)i] : nullptr; }

/// Whether GPUI would take the font: it needs an "m" to measure by, and has to say its traits.
static bool usable(CTFontRef font) {
    UniChar m = 'm';
    CGGlyph glyph = 0;
    CTFontGetGlyphsForCharacters(font, &m, &glyph, 1);
    if (!glyph) {
        Held<CFStringRef> full(CTFontCopyFullName(font));
        if (text_of(full.it) != "Segoe Fluent Icons") return false;
    }
    Held<CFDictionaryRef> traits(CTFontCopyTraits(font));
    double v;
    return traits && trait(traits.it, kCTFontSymbolicTrait, &v) && trait(traits.it, kCTFontWidthTrait, &v) &&
           trait(traits.it, kCTFontWeightTrait, &v) && trait(traits.it, kCTFontSlantTrait, &v);
}

/// The same font as GPUI makes it, with an empty list of features.
static CTFontRef with_no_features(CTFontRef font) {
    NSDictionary *a = @{(__bridge NSString *)kCTFontFeatureSettingsAttribute : @[]};
    Held<CTFontDescriptorRef> d(CTFontDescriptorCreateWithAttributes((__bridge CFDictionaryRef)a));
    return CTFontCreateCopyWithAttributes(font, 0, nullptr, d.it);
}

static void add_usable(Family *to, CTFontRef found) {
    if (!found) return;
    CTFontRef font = with_no_features(found);
    if (!font) return;
    if (usable(font)) to->faces.push_back(add_face(font, postscript_name(font)));
    else CFRelease(font);
}

static const Family &family_named(const std::string &name) {
    for (const Family &f : t.families) {
        if (f.name == name) return f;
    }
    Family made = {name, {}};
    for (const Given &g : t.given) {
        if (g.family == name) add_usable(&made, g.font);
    }
    if (made.faces.empty()) {
        NSString *wanted = string_of(name.data(), name.size());
        Held<CTFontDescriptorRef> d(CTFontDescriptorCreateWithAttributes(
            (__bridge CFDictionaryRef)@{(__bridge NSString *)kCTFontFamilyNameAttribute : wanted}));
        const void *one = d.it;
        Held<CFArrayRef> all(CFArrayCreate(nullptr, &one, 1, &kCFTypeArrayCallBacks));
        Held<CTFontCollectionRef> collection(CTFontCollectionCreateWithFontDescriptors(all.it, nullptr));
        Held<CFArrayRef> found(CTFontCollectionCreateMatchingFontDescriptors(collection.it));
        for (CFIndex i = 0; found && i < CFArrayGetCount(found.it); i++) {
            Held<CTFontRef> font(CTFontCreateWithFontDescriptor((CTFontDescriptorRef)CFArrayGetValueAtIndex(found.it, i), LOOK_SIZE, nullptr));
            add_usable(&made, font.it);
        }
    }
    t.families.push_back(made);
    return t.families.back();
}

/// Of those left, the ones whose `field` is nearest to `want`: below it first, or above it first.
static float nearest(const std::vector<int32_t> &from, float Face::*field, float want, bool below) {
    float best = 0;
    bool have = false, best_side = false;
    for (int32_t i : from) {
        float v = t.faces[(size_t)i].*field;
        bool side = below ? v <= want : v >= want;
        if (!have || (side && !best_side) || (side == best_side && fabsf(v - want) < fabsf(best - want))) {
            best = v;
            best_side = side;
            have = true;
        }
    }
    return best;
}

template <class T> static bool any(const std::vector<int32_t> &of, T Face::*field, T want) {
    for (int32_t i : of) if (t.faces[(size_t)i].*field == want) return true;
    return false;
}

template <class T> static void keep(std::vector<int32_t> *of, T Face::*field, T want) {
    std::vector<int32_t> left;
    for (int32_t i : *of) if (t.faces[(size_t)i].*field == want) left.push_back(i);
    *of = left;
}

/// CSS's rules for the best of a family.
static int32_t best_match(std::vector<int32_t> from, float weight, bool italic) {
    if (from.empty()) return -1;
    keep(&from, &Face::stretch, nearest(from, &Face::stretch, 1.0f, true));
    static const int upright[3] = {NORMAL, OBLIQUE, ITALIC}, slanted[3] = {ITALIC, OBLIQUE, NORMAL};
    for (int style : italic ? slanted : upright) {
        if (!any(from, &Face::style, style)) continue;
        keep(&from, &Face::style, style);
        break;
    }
    float w;
    if (any(from, &Face::weight, weight)) w = weight;
    else if (weight >= 400 && weight < 450 && any(from, &Face::weight, 500.0f)) w = 500;
    else if (weight >= 450 && weight <= 500 && any(from, &Face::weight, 400.0f)) w = 400;
    else w = nearest(from, &Face::weight, weight, weight <= 500);
    keep(&from, &Face::weight, w);
    return from[0];
}

extern "C" int32_t sp_text_font(const char *family, size_t len, int32_t weight, int32_t italic) {
    @autoreleasepool {
        static const char SYSTEM[] = ".AppleSystemUIFont";
        std::string name = len ? std::string(family, len) : SYSTEM;
        if (name == ".SystemUIFont") name = SYSTEM;
        int32_t at = best_match(family_named(name).faces, (float)weight, italic != 0);
        // What GPUI falls back to when a family is not there, always upright and regular.
        for (const char *other : {"Lilex", "IBM Plex Sans", "Helvetica", "Arial", SYSTEM}) {
            if (at < 0) at = best_match(family_named(other).faces, 400, false);
        }
        return at < 0 ? 0 : at;
    }
}

extern "C" void sp_text_font_box(int32_t font, float *out, size_t room) {
    Face *f = face_at(font);
    if (!f || room < 2) return;
    CGRect r = CTFontGetBoundingBox(f->font);
    out[0] = (float)r.size.width * f->per_point / f->units;
    out[1] = (float)r.size.height * f->per_point / f->units;
}

extern "C" int32_t sp_text_add_font(const uint8_t *data, size_t len) {
    @autoreleasepool {
        Held<CFDataRef> bytes(CFDataCreate(nullptr, data, (CFIndex)len));
        if (!bytes) return 0;
        Held<CGDataProviderRef> from(CGDataProviderCreateWithCFData(bytes.it));
        Held<CGFontRef> plain(from ? CGFontCreateWithDataProvider(from.it) : nullptr);
        if (!plain) return 0;
        CTFontRef font = CTFontCreateWithGraphicsFont(plain.it, LOOK_SIZE, nullptr, nullptr);
        if (!font) return 0;
        Held<CFStringRef> family(CTFontCopyFamilyName(font));
        t.given.push_back({text_of(family.it), postscript_name(font), font});
        // A family that was looked for before may be there now.
        t.families.clear();
        return 1;
    }
}

extern "C" int32_t sp_text_families(void) {
    sp_text_out.len = 0;
    @autoreleasepool {
        std::vector<std::string> names;
        Held<CTFontCollectionRef> all(CTFontCollectionCreateFromAvailableFonts(nullptr));
        Held<CFArrayRef> found(CTFontCollectionCreateMatchingFontDescriptors(all.it));
        for (CFIndex i = 0; found && i < CFArrayGetCount(found.it); i++) {
            CTFontDescriptorRef d = (CTFontDescriptorRef)CFArrayGetValueAtIndex(found.it, i);
            Held<CFTypeRef> name(CTFontDescriptorCopyAttribute(d, kCTFontFamilyNameAttribute));
            if (name && CFGetTypeID(name.it) == CFStringGetTypeID()) names.push_back(text_of((CFStringRef)name.it));
        }
        for (const Given &g : t.given) names.push_back(g.family);
        std::string last;
        for (const std::string &n : names) {
            // A family comes once for each of its faces, one after the other.
            if (n.empty() || n == last) continue;
            bytes_add(&sp_text_out, n.c_str(), n.size() + 1);
            last = n;
        }
    }
    return (int32_t)sp_text_out.len;
}

// ---- Lines ----

static CTFontRef at_size(Face *f, float size) {
    if (!f->sized || f->size != size) {
        if (f->sized) CFRelease(f->sized);
        f->sized = CTFontCreateCopyWithAttributes(f->font, size, nullptr, nullptr);
        f->size = size;
    }
    return f->sized;
}

/// For each UTF-16 unit of `text`, the byte its character begins at.
static void bytes_by_unit(const char *text, size_t len, std::vector<uint32_t> *out) {
    out->clear();
    for (size_t i = 0; i < len;) {
        uint8_t c = (uint8_t)text[i];
        size_t n = c < 0x80 ? 1 : c < 0xe0 ? 2 : c < 0xf0 ? 3 : 4;
        out->push_back((uint32_t)i);
        if (n == 4) out->push_back((uint32_t)i);
        i += n;
    }
}

extern "C" int32_t sp_text_shape(const char *text, size_t len, int32_t font, float size, SpLine *out) {
    memset(out, 0, sizeof *out);
    t.glyphs.clear();
    Face *f = face_at(font);
    if (!f) return 0;
    @autoreleasepool {
        float k = size / f->units;
        double per_point = (double)CTFontGetUnitsPerEm(f->font) / CTFontGetSize(f->font);
        out->ascent = fmaxf(0, (float)(CTFontGetAscent(f->font) * per_point) * k);
        out->descent = fmaxf(0, (float)(CTFontGetDescent(f->font) * per_point) * k);
        if (!len) return 1;
        NSString *string = string_of(text, len);
        NSDictionary *how = @{(__bridge NSString *)kCTFontAttributeName : (__bridge id)at_size(f, size)};
        NSAttributedString *styled = [[NSAttributedString alloc] initWithString:string attributes:how];
        Held<CTLineRef> line(CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)styled));
        if (!line) return 0;
        static std::vector<uint32_t> starts;
        bytes_by_unit(text, len, &starts);
        CFArrayRef runs = CTLineGetGlyphRuns(line.it);
        static std::vector<CGGlyph> ids;
        static std::vector<CGPoint> places;
        static std::vector<CFIndex> units;
        for (CFIndex r = 0; r < CFArrayGetCount(runs); r++) {
            CTRunRef run = (CTRunRef)CFArrayGetValueAtIndex(runs, r);
            CTFontRef used = (CTFontRef)CFDictionaryGetValue(CTRunGetAttributes(run), kCTFontAttributeName);
            size_t count = (size_t)CTRunGetGlyphCount(run);
            if (!used || !count) continue;
            int32_t face = face_for(used);
            bool emoji = t.faces[(size_t)face].emoji;
            ids.resize(count);
            places.resize(count);
            units.resize(count);
            CTRunGetGlyphs(run, CFRangeMake(0, 0), ids.data());
            CTRunGetPositions(run, CFRangeMake(0, 0), places.data());
            CTRunGetStringIndices(run, CFRangeMake(0, 0), units.data());
            for (size_t i = 0; i < count; i++) {
                size_t unit = (size_t)units[i];
                uint32_t at = unit < starts.size() ? starts[unit] : (uint32_t)len;
                t.glyphs.push_back({(float)places[i].x, (uint32_t)face, ids[i], at, emoji});
            }
        }
        out->width = (float)CTLineGetTypographicBounds(line.it, nullptr, nullptr, nullptr);
        out->glyphs = (int32_t)t.glyphs.size();
    }
    return 1;
}

extern "C" void sp_text_glyphs(SpGlyph *out, size_t room) {
    size_t n = t.glyphs.size() < room ? t.glyphs.size() : room;
    if (n) memcpy(out, t.glyphs.data(), n * sizeof *out);
}

// ---- Glyphs ----

/// A glyph that starts between two pixels needs one more to end in.
static int extra(int variant) { return variant > 0 ? 1 : 0; }

extern "C" int32_t sp_text_bounds(int32_t font, uint32_t glyph, float size, int32_t shift, float scale, SpRaster *out) {
    memset(out, 0, sizeof *out);
    Face *f = face_at(font);
    if (!f) return 0;
    CGGlyph id = (CGGlyph)glyph;
    CGRect r = CTFontGetBoundingRectsForGlyphs(f->font, kCTFontOrientationDefault, &id, nullptr, 1);
    // From points to the font's units, to the size asked for, and to pixels, with y downward.
    float k = size / f->units;
    float x = (float)r.origin.x * f->per_point * k, y = (float)r.origin.y * f->per_point * k;
    float w = (float)r.size.width * f->per_point * k, h = (float)r.size.height * f->per_point * k;
    float top = -y - h;
    float left_px = floorf(x * scale), top_px = floorf(top * scale);
    float right_px = ceilf((x + w) * scale), bottom_px = ceilf((top + h) * scale);
    if (!(right_px > left_px) || !(bottom_px > top_px)) return 1;
    out->x = (int32_t)left_px;
    out->y = (int32_t)top_px;
    out->w = (int32_t)(right_px - left_px) + extra(shift % VARIANTS);
    out->h = (int32_t)(bottom_px - top_px) + extra(shift / VARIANTS);
    return 1;
}

extern "C" int32_t sp_text_raster(int32_t font, uint32_t glyph, float size, int32_t shift, float scale, int32_t emoji,
                                  const SpRaster *at, uint8_t *out, size_t room) {
    Face *f = face_at(font);
    size_t w = (size_t)at->w, h = (size_t)at->h, deep = emoji ? 4 : 1;
    if (!f || at->w <= 0 || at->h <= 0 || room < w * h * deep) return 0;
    memset(out, 0, w * h * deep);
    Held<CGColorSpaceRef> space(emoji ? CGColorSpaceCreateDeviceRGB() : CGColorSpaceCreateDeviceGray());
    uint32_t alpha = emoji ? (uint32_t)kCGImageAlphaPremultipliedLast : (uint32_t)kCGImageAlphaOnly;
    Held<CGContextRef> c(CGBitmapContextCreate(out, w, h, 8, w * deep, space.it, alpha));
    if (!c) return 0;
    int across = shift % VARIANTS, up = shift / VARIANTS;
    // CoreGraphics counts from the bottom left. As GPUI has it, the extra row is not part of this.
    CGContextTranslateCTM(c.it, -(CGFloat)at->x, (CGFloat)(at->y + at->h - extra(up)));
    CGContextScaleCTM(c.it, scale, scale);
    CGContextSetTextDrawingMode(c.it, kCGTextFill);
    CGContextSetGrayFillColor(c.it, 0, 1);
    CGContextSetAllowsAntialiasing(c.it, true);
    CGContextSetShouldAntialias(c.it, true);
    CGContextSetAllowsFontSubpixelPositioning(c.it, true);
    CGContextSetShouldSubpixelPositionFonts(c.it, true);
    CGContextSetAllowsFontSubpixelQuantization(c.it, false);
    CGContextSetShouldSubpixelQuantizeFonts(c.it, false);
    CGGlyph id = (CGGlyph)glyph;
    CGPoint start = CGPointMake((float)across / VARIANTS / scale, (float)up / VARIANTS / scale);
    CTFontDrawGlyphs(at_size(f, size), &id, &start, 1, c.it);
    CGContextFlush(c.it);
    if (!emoji) return 1;
    // The shaders want colors that have not been multiplied by how much they cover.
    for (uint8_t *p = out; p < out + w * h * 4; p += 4) {
        if (!p[3]) continue;
        float a = (float)p[3] / 255.0f;
        for (int i = 0; i < 3; i++) p[i] = (uint8_t)fminf((float)p[i] / a, 255.0f);
    }
    return 1;
}
