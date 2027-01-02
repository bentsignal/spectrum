// The small part of the window layer that talks to the operating system. Everything here is plain C
// so that Blood can call it, and the Windows and macOS versions stand behind the same names. Lengths
// and places are device pixels. Text is UTF-8 and its length is passed beside it.
#pragma once
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// ---- The window ----

typedef struct SpOptions {
    float w, h, min_w, min_h;  // logical pixels
    int32_t hidden;            // off screen, never active, not in the taskbar
    float lights_x, lights_y;  // the top left of a Mac's three round buttons; 0, 0 leaves them alone
} SpOptions;

/// 0, or the system's error number.
int32_t sp_window_open(const char *title, size_t title_len, const uint8_t *icon, size_t icon_len, const SpOptions *o);
void sp_window_close(void);

typedef struct SpState {
    int32_t w, h;    // the inside, where the app draws
    int32_t dpi;     // 96 is a scale of 1
    int32_t maximized, minimized, active;
    uint32_t mods;
} SpState;
void sp_window_state(SpState *out);

// What an event is. `a`, `b`, `u`, and `v` by kind; `x`, `y` is the pointer where there is one.
enum {
    SP_DOWN = 1,   // a: button, u: which click in a row, or 0 where the app has to count
    SP_UP,         // a: button, b: 1 when it was over the maximize button, u: as above
    SP_MOVE,       // a: held button or -1
    SP_LEFT,
    // Windows: a: turn (120 a notch), b: 1 sideways, u: lines a notch, v: characters a notch.
    // A Mac: a: 0 begins, 1 goes on, 2 ends; b: 2 pixels or 3 lines; u, v: how far, as floats' bits.
    SP_WHEEL,
    // a: key code, b: 1 when repeating, u: its plain character, v: its shifted one; text: what it types.
    // A Mac says GPUI's name for the key in the text too, ended by a zero, before what it types.
    SP_KEY,
    SP_KEY_UP,     // a, u, v as above
    SP_MODS,
    SP_COMPOSING,  // text, a: caret in it, or -1
    SP_COMMITTED,  // text
    SP_RESIZED,
    SP_SCALE,
    SP_MOVED,
    SP_ACTIVE,     // a: 1 when it became the active window
    SP_FILES_OVER, // a: how many
    SP_FILES_GONE,
    SP_DROPPED,    // text: paths, each ended by a zero
    SP_CLOSE,
    SP_REDRAW,
    SP_WAKE,
    SP_LOST,       // the graphics card was reset: every texture is gone
    SP_PICKED,     // text: paths, each ended by a zero; none when the person cancelled
    SP_OPENED,     // text: paths, each ended by a zero: files the system asks the app to open
};
enum { SP_BUTTON_LEFT, SP_BUTTON_RIGHT, SP_BUTTON_MIDDLE, SP_BUTTON_BACK, SP_BUTTON_FORWARD };
enum { SP_CTRL = 1, SP_SHIFT = 2, SP_ALT = 4, SP_META = 8 };

typedef struct SpEvent {
    int32_t kind, a, b, x, y;
    uint32_t mods, u, v;
    uint32_t ms;    // when, on a clock that wraps
    uint32_t text;  // bytes waiting in sp_window_text
} SpEvent;

/// Has Windows run the whole program at full speed. A program without a window, or with one that is
/// out of sight, gets about a tenth of the processor otherwise.
void sp_window_full_speed(void);
/// Gives files the system asked this program to open to a window of the app that is open already,
/// where they arrive as SP_OPENED, and brings that window forward. `paths` are each ended by a zero.
/// 1 when one took them; a Mac hands them over itself, so there it is always 0.
int32_t sp_window_hand_over(const uint8_t *paths, size_t paths_len);
/// Waits for something to happen, at most `wait_ms`, and returns how many events are ready. It also
/// returns from inside the system's own loops while the user drags the window's edge, so the app
/// keeps drawing. With `drawing` the app has a frame to show, and it returns as soon as the screen
/// can take one.
int32_t sp_window_poll(uint32_t wait_ms, int32_t drawing);
/// Whether the screen can take a frame now. The last one may not have had its turn.
int32_t sp_window_may_draw(void);
/// Takes the next event: 1, or 0 when there is none.
int32_t sp_window_next(SpEvent *out);
/// The text of the event just taken.
int32_t sp_window_text(uint8_t *out, size_t room);
/// Ends the wait, from any thread.
void sp_window_wake(void);

/// The system's double click: milliseconds, and how far apart it may be across and down.
void sp_window_double_click(int32_t *out, size_t room);
/// Where the three caption buttons are: left, top, right, bottom of minimize, maximize, and close.
void sp_window_caption(const int32_t *rects, size_t count);
/// 1 minimize, 2 maximize or restore, 3 move with the held mouse button. Only on a Mac: 4 what a double
/// click on a title bar does there, 5 the system's list of emoji and symbols.
void sp_window_act(int32_t what);
/// The numbers are those of Cursor in types.blood.
void sp_window_cursor(int32_t kind);
/// Puts a message in the window's own queue, as if the system had sent it. For checks. The numbers are
/// Windows' own on every system.
void sp_window_post(uint32_t message, uint64_t a, int64_t b);
/// The caret, for the input method's own window. `on` is 0 when no field has the keyboard.
void sp_window_ime(int32_t on, int32_t x, int32_t y, int32_t h);

/// 1 when scroll bars are to stay in sight, as people with a mouse have them. Only on a Mac.
int32_t sp_window_steady_bars(void);

// ---- Other programs ----

/// Bytes on the clipboard, fetched with sp_window_text; -1 when it holds no text.
int32_t sp_window_clipboard(void);
int32_t sp_window_set_clipboard(const char *text, size_t len);
void sp_window_open_url(const char *url, size_t len);
void sp_window_reveal(const char *path, size_t len);

// SP_PICK_BOTH, files and folders at once, is for a Mac only.
enum { SP_PICK_FILES, SP_PICK_FOLDERS, SP_PICK_SAVE, SP_PICK_BOTH };
/// Opens a file dialog without holding up the window; SP_PICKED follows. 0 when one is open already.
int32_t sp_window_pick(int32_t what, int32_t many, const char *prompt, size_t prompt_len, const char *folder,
                       size_t folder_len, const char *name, size_t name_len);

// ---- Graphics ----

enum { SP_SHADOWS, SP_QUADS, SP_UNDERLINES, SP_MASKS, SP_IMAGES };
enum { SP_ALPHA, SP_RGBA };

/// Starts looking for the graphics card on a thread of its own, for the window that is opened next.
void sp_gfx_warm(void);
/// A new texture of SP_ALPHA or SP_RGBA: its number, or -1.
int32_t sp_gfx_texture(int32_t kind, int32_t w, int32_t h);
void sp_gfx_upload(int32_t texture, int32_t x, int32_t y, int32_t w, int32_t h, const uint8_t *pixels, size_t len);
void sp_gfx_free(int32_t texture);

/// Starts a frame at the window's size. 0 when there is nothing to draw on.
int32_t sp_gfx_begin(void);
/// Draws `len / stride` boxes laid out as shaders.hlsl has them. `texture` only for masks and images.
void sp_gfx_draw(int32_t what, int32_t texture, uint32_t stride, const float *data, size_t len);
/// Triangles of paths, antialiased in a layer of their own and then laid over the frame.
typedef struct SpPathVertex { float x, y; uint32_t path; } SpPathVertex;
void sp_gfx_paths(const SpPathVertex *points, size_t point_count, uint32_t stride, const float *paths, size_t paths_len,
                  const float *boxes, size_t boxes_len);
/// Shows the frame. 0, or the system's error number.
int32_t sp_gfx_present(void);
/// The last frame shown, as RGBA rows. Returns the bytes it takes, and writes them when they fit.
size_t sp_gfx_picture(uint8_t *out, size_t room);

// ---- Text ----

typedef struct SpLine { float width, ascent, descent; int32_t glyphs; } SpLine;
typedef struct SpGlyph { float x; uint32_t font, id, at; int32_t emoji; } SpGlyph;

/// The number of a font face, made on first use. An empty family is the system's own.
int32_t sp_text_font(const char *family, size_t len, int32_t weight, int32_t italic);
/// The width and height of the box that holds any glyph of the font at a size of 1.
void sp_text_font_box(int32_t font, float *out, size_t room);
/// Shapes one line. The glyphs wait in sp_text_glyphs.
int32_t sp_text_shape(const char *text, size_t len, int32_t font, float size, SpLine *out);
void sp_text_glyphs(SpGlyph *out, size_t room);
typedef struct SpRaster { int32_t x, y, w, h; } SpRaster;
/// Where a glyph's pixels lie around its origin; `shift` is 0 to 3 quarters of a pixel it stands to the
/// right of a whole one. On a Mac, 4 times as many are added for how far it stands below one.
int32_t sp_text_bounds(int32_t font, uint32_t glyph, float size, int32_t shift, float scale, SpRaster *out);
/// Its pixels: one byte of cover each, or straight RGBA for an emoji. 0 when it could not be drawn.
int32_t sp_text_raster(int32_t font, uint32_t glyph, float size, int32_t shift, float scale, int32_t emoji,
                       const SpRaster *at, uint8_t *out, size_t room);
int32_t sp_text_add_font(const uint8_t *data, size_t len);
/// Bytes of every family's name, each ended by a zero; fetched with sp_window_text.
int32_t sp_text_families(void);

#ifdef __cplusplus
}
#endif
