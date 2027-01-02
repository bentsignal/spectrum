// What the macOS files share with each other. All of them are built with ARC: objects of
// Objective-C are let go by the compiler, and those of CoreFoundation (CFRelease) by hand.
//
// No function here may hold an autorelease pool of its own while it switches between the app and
// AppKit (see window_mac.mm): pools are a stack that belongs to the thread, and the other side would
// drain it in the wrong order.
#pragma once
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#include <stdlib.h>
#include <string.h>
#include "window.h"

/// GPUI's window: it takes the keyboard and files dragged onto it, and is its own delegate.
@interface SpWindow : NSWindow <NSWindowDelegate>
@end
/// The one view inside it, which hears the pointer and the keyboard and holds the Metal layer.
@interface SpView : NSView <CALayerDelegate>
@end
@interface SpView (InputMethods) <NSTextInputClient>
@end

/// Null when no window is open, and for a hidden one, which has none on the screen at all.
extern SpWindow *sp_window;
extern SpView *sp_view;

// A growing run of bytes. It is never freed: each is a scratch buffer used again.
struct Bytes {
    uint8_t *data;
    size_t len, room;
};
void bytes_add(Bytes *b, const void *data, size_t len);
/// Adds text as UTF-8.
void bytes_add_string(Bytes *b, NSString *text);
NSString *string_of(const char *text, size_t len);

// What sp_window_text hands out.
extern Bytes sp_text_out;

/// Queues an event for the app. `at` is a place in the window as AppKit has it, from the bottom left
/// in points.
void tell(int32_t kind, int32_t a, int32_t b, NSPoint at);
void tell_event(const SpEvent *e, const void *text, size_t len);
/// Writes `at` into an event as the app counts: device pixels from the top left.
void put_place(SpEvent *e, NSPoint at);
uint64_t now_ns(void);

// window_mac.mm
bool window_open(void);
bool window_hidden(void);
/// The inside of the window in device pixels, and how many of them a point is wide.
void window_size(int32_t *w, int32_t *h, float *scale);
/// Holds the next frame back until the one just shown has had its turn on the screen.
void window_presented(void);
/// Whether the frame being drawn has to appear together with a change of the window's own, such as
/// its size.
bool window_in_step(void);
/// Has the app draw a frame before this returns, when AppKit asks for one now.
void window_draw_now(void);
/// Runs `work` soon on AppKit's side, where loops of the system's own may start.
void window_soon(void (^work)(void));
void window_move_lights(void);

// input_mac.mm
void input_reset(void);
/// The modifiers of the last event, as GPUI keeps them.
uint32_t mods_now(void);
/// Asks the keyboard itself, once the window was away.
void mods_refresh(void);
/// Files are being dragged over the window, by a pointer that is not ours.
void input_files_over(bool over);
/// The press that a window move starts from, or null when the button was let go since.
NSEvent *input_press(void);
/// The system moves the window now, and keeps the end of that press to itself.
void input_moves_window(void);

// shell_mac.mm
/// Finder asks the app to open files, such as a double-clicked project.
void shell_opened(NSArray<NSURL *> *urls);

// gfx_mac.mm
/// 0, or an error number. A hidden window draws into a texture of its own.
int32_t gfx_open(bool hidden);
void gfx_close(void);
CALayer *gfx_layer(void);
/// The window has another size or scale.
void gfx_resized(void);
/// Whether frames appear together with the window's own changes.
void gfx_in_step(bool on);
/// Sends pictures on their way that no frame has taken along.
void gfx_rest(void);
