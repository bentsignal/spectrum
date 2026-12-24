// HarfBuzz 8.2.2, the copy the Rust version builds, behind flat functions Blood can call.
// Everything is built from source here, so shaping matches the Rust version glyph for glyph.
#include "../../third_party/hb-subset/harfbuzz/src/harfbuzz.cc"

#include <stdint.h>

// One shaped glyph: id, cluster, x advance, y advance, x offset, y offset.
static const size_t FIELDS = 6;

// Shapes text[start, start + length) with the rest of the text as context, and returns how many
// glyphs it made. When they do not fit in `out`, nothing is written and the caller tries again
// with more room. Negative results: -1 the font is unusable, -2 out of memory.
extern "C" int64_t sp_hb_shape(
    const uint8_t *font, size_t font_length, uint32_t face_index, int32_t units_per_em,
    const uint8_t *text, size_t text_length, uint32_t start, uint32_t length,
    uint32_t right_to_left, uint32_t script, const uint8_t *language, size_t language_length,
    int32_t *out, size_t out_length)
{
    hb_blob_t *blob = hb_blob_create((const char *)font, (unsigned)font_length, HB_MEMORY_MODE_READONLY, nullptr, nullptr);
    hb_face_t *face = hb_face_create(blob, face_index);
    hb_blob_destroy(blob);
    if (face == hb_face_get_empty() || hb_face_get_glyph_count(face) == 0 || (int32_t)hb_face_get_upem(face) != units_per_em) {
        hb_face_destroy(face);
        return -1;
    }
    hb_font_t *sized = hb_font_create(face);
    hb_ot_font_set_funcs(sized);
    hb_font_set_scale(sized, units_per_em, units_per_em);

    hb_buffer_t *buffer = hb_buffer_create();
    hb_buffer_set_cluster_level(buffer, HB_BUFFER_CLUSTER_LEVEL_CHARACTERS);
    hb_buffer_add_utf8(buffer, (const char *)text, (int)text_length, start, (int)length);
    hb_buffer_set_direction(buffer, right_to_left ? HB_DIRECTION_RTL : HB_DIRECTION_LTR);
    hb_buffer_set_script(buffer, hb_script_from_iso15924_tag(script));
    // Set before guessing: HarfBuzz would otherwise read the computer's locale.
    hb_buffer_set_language(buffer, hb_language_from_string((const char *)language, (int)language_length));
    hb_buffer_guess_segment_properties(buffer);
    hb_shape(sized, buffer, nullptr, 0);

    int64_t result = -2;
    if (hb_buffer_allocation_successful(buffer)) {
        unsigned count = 0;
        const hb_glyph_info_t *infos = hb_buffer_get_glyph_infos(buffer, &count);
        const hb_glyph_position_t *positions = hb_buffer_get_glyph_positions(buffer, &count);
        result = count;
        if (count * FIELDS <= out_length) {
            for (unsigned i = 0; i < count; i++) {
                int32_t *row = out + i * FIELDS;
                row[0] = (int32_t)infos[i].codepoint;
                row[1] = (int32_t)infos[i].cluster;
                row[2] = positions[i].x_advance;
                row[3] = positions[i].y_advance;
                row[4] = positions[i].x_offset;
                row[5] = positions[i].y_offset;
            }
        }
    }
    hb_buffer_destroy(buffer);
    hb_font_destroy(sized);
    hb_face_destroy(face);
    return result;
}

static const uint8_t UBUNTU_LIGHT[] = {
#embed "bundled/Ubuntu-Light.ttf"
};

// Copies the font built into Spectrum when `out` has room for it, and returns its size.
extern "C" size_t sp_bundled_font(uint8_t *out, size_t out_length)
{
    if (out_length >= sizeof UBUNTU_LIGHT) memcpy(out, UBUNTU_LIGHT, sizeof UBUNTU_LIGHT);
    return sizeof UBUNTU_LIGHT;
}
