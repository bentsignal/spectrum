// What the Windows files share with each other.
#pragma once
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#define UNICODE
#include <windows.h>
#include <windowsx.h>
#include <stdlib.h>
#include <string.h>
#include "window.h"

extern HWND sp_hwnd;

// A growing run of bytes. It is never freed: each is a scratch buffer used again.
struct Bytes {
    uint8_t *data;
    size_t len, room;
};
void bytes_add(Bytes *b, const void *data, size_t len);
/// Adds wide text as UTF-8.
void bytes_add_wide(Bytes *b, const wchar_t *text, int len);
/// Wide text of `text`, ended by a zero. Free it.
wchar_t *widen(const char *text, size_t len);

// What sp_window_text hands out.
extern Bytes sp_text_out;

/// Queues an event for the app.
void tell(int32_t kind, int32_t a, int32_t b, LPARAM at);
void tell_event(const SpEvent *e, const void *text, size_t len);
uint32_t mods_now(void);
/// Queues the modifiers when they changed.
void tell_mods(void);
/// Runs the window's messages while waiting for `done`, when called on the window's thread.
void wait_for(HANDLE done);

// input_win.cpp: 1 when it dealt with the message, whose result is in `out`.
bool input_message(HWND h, UINT msg, WPARAM wp, LPARAM lp, LRESULT *out);
bool pointer_message(HWND h, UINT msg, WPARAM wp, LPARAM lp, LRESULT *out);
void input_reset(void);
/// A loop of Windows' own is over, and took the end of the press that started it.
void input_loop_ended(HWND h);

// window_win.cpp
/// Holds the next events back until the frame just shown has had its turn on the screen.
void window_presented(void);

// shell_win.cpp
void shell_open(HWND h);
void shell_close(HWND h);
/// Queues what a file dialog answered, once it has.
void shell_poll(void);

// gfx_win.cpp
int32_t gfx_open(HWND h);
void gfx_close(void);
/// Gives memory back when there is some to give. How many milliseconds until it wants to be called.
uint32_t gfx_rest(void);
/// Signalled when the next frame may be drawn, or null.
HANDLE gfx_pace(void);
struct ID3D11Device;
struct ID3D11DeviceContext;
ID3D11Device *gfx_device(void);
ID3D11DeviceContext *gfx_context(void);
/// Counts devices, so others can tell theirs is gone.
uint32_t gfx_age(void);

// text_win.cpp
/// The four gamma ratios and the contrast that glyph edges are corrected with.
void text_gamma(float out[5]);

template <class T> static inline void release(T *&p) {
    if (p) p->Release();
    p = nullptr;
}
