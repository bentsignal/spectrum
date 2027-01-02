// The window on a Mac: its frame, title bar, full screen, and event loop. The rules are GPUI's (see
// README.md).
//
// AppKit wants to run the event loop itself, and runs more of them inside its own functions: while
// the person drags the window's edge, or while a file dialog is open. The app wants to be the one that
// asks. So AppKit's loop has a stack of its own on the main thread, and `sp_window_poll` goes over
// to it. When there is something for the app, the loop goes back, from wherever it is, and the app's
// next poll goes on there. The Windows version does the same with fibers.
#include "inside_mac.h"
#include <atomic>
#include <math.h>
#include <pthread.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#if !defined(__arm64__)
#error "sp_switch below is written for Apple silicon only"
#endif

SpWindow *sp_window;
SpView *sp_view;
Bytes sp_text_out;

enum : size_t { PUMP_STACK = 8 << 20 };
enum : uint64_t {
    MS = 1000000,
    PACE_NS = 40 * MS,         // the screen has not said that it can take a frame: go on without it
    HIDDEN_PACE_NS = 16 * MS,  // there is no screen
    NEVER = ~0ull,
};
enum { IDLE_TICKS = 3 };

@interface SpDelegate : NSObject <NSApplicationDelegate>
@end
@interface SpTicks : NSObject
- (void)tick:(CADisplayLink *)link;
@end

static struct {
    void *app_stack, *pump_stack;  // where each side goes on
    bool on_pump;                  // which one runs
    int depth;                     // inside a function of AppKit's that may run a loop of its own
    bool nudged;                   // an empty event is on its way, to end the wait
    std::atomic<bool> woken;
    CFRunLoopSourceRef wake;
    CFRunLoopTimerRef alarm;
    CFRunLoopObserverRef observer;
    uint64_t until;
    bool open;
    SpEvent *events;
    size_t head, count, room;
    Bytes texts;                   // of the queued events, in order
    size_t texts_head;
    SpOptions o;
    float hidden_scale;
    bool drawing;                  // the app has another frame to show
    bool pacing;                   // a frame was shown and its turn on the screen has not come
    uint64_t paced_at;
    bool in_step;                  // AppKit waits for a frame
    bool drew;
    bool was_key;
    int idle;
} w;
static CADisplayLink *ticks;
static SpDelegate *delegate;

uint64_t now_ns(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }
bool window_open(void) { return w.open; }
bool window_hidden(void) { return w.o.hidden != 0; }
bool window_in_step(void) { return w.in_step; }

// ---- Text and events ----

void bytes_add(Bytes *b, const void *data, size_t len) {
    if (b->len + len > b->room) {
        size_t room = b->room ? b->room : 256;
        while (room < b->len + len) room *= 2;
        uint8_t *more = (uint8_t *)realloc(b->data, room);
        if (!more) return;
        b->data = more;
        b->room = room;
    }
    if (len) memcpy(b->data + b->len, data, len);
    b->len += len;
}

void bytes_add_string(Bytes *b, NSString *text) {
    // Half a character on its own has no UTF-8; lossy conversion leaves a question mark there.
    NSData *utf8 = [text dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];
    if (utf8.length) bytes_add(b, utf8.bytes, utf8.length);
}

NSString *string_of(const char *text, size_t len) {
    NSString *s = len ? [[NSString alloc] initWithBytes:text length:len encoding:NSUTF8StringEncoding] : @"";
    return s ? s : @"";
}

void tell_event(const SpEvent *e, const void *text, size_t len) {
    if (w.count == w.room) {
        size_t room = w.room ? w.room * 2 : 64;
        SpEvent *more = (SpEvent *)malloc(room * sizeof *more);
        if (!more) return;
        for (size_t i = 0; i < w.count; i++) more[i] = w.events[(w.head + i) % w.room];
        free(w.events);
        w.events = more;
        w.room = room;
        w.head = 0;
    }
    SpEvent *at = &w.events[(w.head + w.count++) % w.room];
    *at = *e;
    at->ms = (uint32_t)(now_ns() / MS);
    at->text = (uint32_t)len;
    bytes_add(&w.texts, text, len);
}

void put_place(SpEvent *e, NSPoint at) {
    int32_t wide, tall;
    float scale;
    window_size(&wide, &tall, &scale);
    CGFloat height = sp_window ? sp_window.contentView.frame.size.height : (CGFloat)tall / scale;
    e->x = (int32_t)lround(at.x * scale);
    e->y = (int32_t)lround((height - at.y) * scale);
}

void tell(int32_t kind, int32_t a, int32_t b, NSPoint at) {
    SpEvent e = {kind, a, b};
    put_place(&e, at);
    e.mods = mods_now();
    tell_event(&e, nullptr, 0);
}

extern "C" int32_t sp_window_next(SpEvent *out) {
    if (!w.count) return 0;
    *out = w.events[w.head];
    w.head = (w.head + 1) % w.room;
    w.count--;
    sp_text_out.len = 0;
    bytes_add(&sp_text_out, w.texts.data + w.texts_head, out->text);
    w.texts_head += out->text;
    if (!w.count) w.texts.len = w.texts_head = 0;
    return 1;
}

extern "C" int32_t sp_window_text(uint8_t *out, size_t room) {
    size_t n = sp_text_out.len < room ? sp_text_out.len : room;
    if (n) memcpy(out, sp_text_out.data, n);
    return (int32_t)n;
}

// ---- The two stacks ----

// Keeps what a function must hand back unchanged on the stack it leaves, and takes up the same from
// the other.
extern "C" void sp_switch(void **from, void *to);
__asm__(
    ".text\n"
    ".private_extern _sp_switch\n"
    ".globl _sp_switch\n"
    ".p2align 2\n"
    "_sp_switch:\n"
    "  sub sp, sp, #160\n"
    "  stp x19, x20, [sp, #0]\n"
    "  stp x21, x22, [sp, #16]\n"
    "  stp x23, x24, [sp, #32]\n"
    "  stp x25, x26, [sp, #48]\n"
    "  stp x27, x28, [sp, #64]\n"
    "  stp x29, x30, [sp, #80]\n"
    "  stp d8, d9, [sp, #96]\n"
    "  stp d10, d11, [sp, #112]\n"
    "  stp d12, d13, [sp, #128]\n"
    "  stp d14, d15, [sp, #144]\n"
    "  mov x9, sp\n"
    "  str x9, [x0]\n"
    "  mov sp, x1\n"
    "  ldp x19, x20, [sp, #0]\n"
    "  ldp x21, x22, [sp, #16]\n"
    "  ldp x23, x24, [sp, #32]\n"
    "  ldp x25, x26, [sp, #48]\n"
    "  ldp x27, x28, [sp, #64]\n"
    "  ldp x29, x30, [sp, #80]\n"
    "  ldp d8, d9, [sp, #96]\n"
    "  ldp d10, d11, [sp, #112]\n"
    "  ldp d12, d13, [sp, #128]\n"
    "  ldp d14, d15, [sp, #144]\n"
    "  add sp, sp, #160\n"
    "  ret\n");
enum { SAVED = 160, SAVED_RETURN = 88 };

static void to_app(void) {
    w.on_pump = false;
    sp_switch(&w.pump_stack, w.app_stack);
}

static void to_pump(void) {
    w.on_pump = true;
    // One of AppKit's own loops may have swallowed the last one.
    w.nudged = false;
    sp_switch(&w.app_stack, w.pump_stack);
}

static bool visible(void) {
    return sp_window && (sp_window.occlusionState & NSWindowOcclusionStateVisible) != 0;
}

/// Whether the screen takes another frame yet.
static bool screen_open(void) {
    if (w.in_step) return true;
    // Nobody sees it. The first frame is made all the same, so that the window opens with it.
    if (!w.o.hidden && w.drew && !visible()) return false;
    if (w.pacing && now_ns() - w.paced_at >= (w.o.hidden ? HIDDEN_PACE_NS : PACE_NS)) w.pacing = false;
    return !w.pacing;
}

static bool ready(void) {
    if (w.woken.exchange(false)) tell(SP_WAKE, 0, 0, NSZeroPoint);
    return w.count || (w.drawing && screen_open()) || now_ns() >= w.until;
}

/// When `ready` has to be asked again though nothing happened.
static uint64_t next_look(void) {
    uint64_t at = w.until;
    if (w.drawing && w.pacing) {
        uint64_t paced = w.paced_at + (w.o.hidden ? HIDDEN_PACE_NS : PACE_NS);
        if (paced < at) at = paced;
    }
    return at;
}

/// Whether a loop of AppKit's own runs, one that would not hand our empty event back to us.
static bool nested(void) {
    if (w.depth) return true;
    CFRunLoopMode mode = CFRunLoopCopyCurrentMode(CFRunLoopGetMain());
    bool other = mode && !CFEqual(mode, kCFRunLoopDefaultMode);
    if (mode) CFRelease(mode);
    return other;
}

static void nudge(void) {
    if (w.nudged) return;
    w.nudged = true;
    NSEvent *e = [NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0
                                   timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0];
    [NSApp postEvent:e atStart:YES];
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

/// The loop, ours or one of AppKit's, has nothing left to do and is about to sleep. Whatever happened
/// comes past here: input, the screen's ticks, `sp_window_wake`, and the alarm.
static void before_sleep(CFRunLoopObserverRef, CFRunLoopActivity, void *) {
    if (!w.on_pump || !ready()) return;
    if (!nested()) {
        nudge();
        return;
    }
    to_app();
    // The app may want its next turn at once. Going round once more lets AppKit have one as well.
    if (ready()) CFRunLoopWakeUp(CFRunLoopGetMain());
}

static void pump(void) noexcept {
    for (;;) {
        @autoreleasepool {
            // What has come already, then what comes while there is nothing for the app.
            for (;;) {
                bool wait = !ready();
                NSEvent *e = [NSApp nextEventMatchingMask:NSEventMaskAny
                                                untilDate:wait ? NSDate.distantFuture : NSDate.distantPast
                                                   inMode:NSDefaultRunLoopMode dequeue:YES];
                if (!e) break;
                if (e.type == NSEventTypeApplicationDefined) {
                    w.nudged = false;
                    continue;
                }
                w.depth++;
                [NSApp sendEvent:e];
                w.depth--;
            }
        }
        gfx_rest();
        if (ready()) to_app();
    }
}

static bool make_stacks(void) {
    if (w.pump_stack) return true;
    size_t page = (size_t)getpagesize();
    uint8_t *low = (uint8_t *)mmap(nullptr, PUMP_STACK, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (low == MAP_FAILED) return false;
    // Going past the end is a crash, not a change to someone else's memory.
    mprotect(low, page, PROT_NONE);
    uint8_t *top = low + PUMP_STACK - SAVED;
    memset(top, 0, SAVED);
    void (*start)(void) = pump;
    memcpy(top + SAVED_RETURN, &start, sizeof start);
    w.pump_stack = top;
    return true;
}

static void on_alarm(CFRunLoopTimerRef, void *) {}
static void on_wake(void *) {}

static void make_loop(void) {
    if (w.wake) return;
    CFRunLoopRef loop = CFRunLoopGetMain();
    CFRunLoopSourceContext source = {};
    source.perform = on_wake;
    w.wake = CFRunLoopSourceCreate(nullptr, 0, &source);
    CFRunLoopAddSource(loop, w.wake, kCFRunLoopCommonModes);
    w.alarm = CFRunLoopTimerCreate(nullptr, HUGE_VAL, 1e9, 0, 0, on_alarm, nullptr);
    CFRunLoopAddTimer(loop, w.alarm, kCFRunLoopCommonModes);
    w.observer = CFRunLoopObserverCreate(nullptr, kCFRunLoopBeforeWaiting, true, 0, before_sleep, nullptr);
    CFRunLoopAddObserver(loop, w.observer, kCFRunLoopCommonModes);
}

/// A hidden window has nothing AppKit could say, so the app waits on its own stack.
static void wait_hidden(void) {
    while (!ready()) {
        uint64_t at = next_look(), now = now_ns();
        double seconds = at == NEVER ? 1e9 : at > now ? (double)(at - now) / 1e9 : 0;
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, seconds, true);
    }
}

extern "C" int32_t sp_window_poll(uint32_t wait_ms, int32_t drawing) {
    if (!w.open) return 0;
    w.drawing = drawing != 0;
    w.until = wait_ms == ~0u ? NEVER : now_ns() + wait_ms * (uint64_t)MS;
    if (w.o.hidden) {
        wait_hidden();
        return (int32_t)w.count;
    }
    uint64_t at = next_look(), now = now_ns();
    CFAbsoluteTime due = at == NEVER ? CFAbsoluteTimeGetCurrent() + 1e9
                                     : CFAbsoluteTimeGetCurrent() + (at > now ? (double)(at - now) / 1e9 : 0);
    CFRunLoopTimerSetNextFireDate(w.alarm, due);
    to_pump();
    return (int32_t)w.count;
}

extern "C" int32_t sp_window_may_draw(void) { return w.open && screen_open(); }

extern "C" void sp_window_wake(void) {
    w.woken = true;
    // The window opens before any other thread runs, or this only leaves the mark.
    if (!w.wake) return;
    CFRunLoopSourceSignal(w.wake);
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

void window_soon(void (^work)(void)) {
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
        w.depth++;
        work();
        w.depth--;
    });
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

void window_draw_now(void) {
    tell(SP_REDRAW, 0, 0, NSZeroPoint);
    // The app itself is in one of AppKit's functions, and draws soon anyway.
    if (!w.on_pump) return;
    w.in_step = true;
    gfx_in_step(true);
    to_app();
    gfx_in_step(false);
    w.in_step = false;
}

// ---- The screen's own pace ----

@implementation SpTicks
- (void)tick:(CADisplayLink *)link {
    w.pacing = false;
    // It costs a little each time, so it rests while nothing is drawn.
    if (++w.idle > IDLE_TICKS) link.paused = YES;
}
@end

void window_presented(void) {
    w.drew = true;
    // While AppKit waits for the frame, the screen takes it along with the window.
    w.pacing = !w.in_step;
    w.paced_at = now_ns();
    w.idle = 0;
    ticks.paused = NO;
}

// ---- The window ----

static float scale_now(void) {
    if (w.o.hidden) return w.hidden_scale;
    NSScreen *screen = sp_window.screen;
    float s = screen ? (float)screen.backingScaleFactor : 2.0f;
    return s > 0 ? s : 2.0f;
}

void window_size(int32_t *wide, int32_t *tall, float *scale) {
    float s = scale_now();
    NSSize size = sp_window ? sp_window.contentView.frame.size : NSMakeSize(w.o.w, w.o.h);
    int32_t x = (int32_t)lround(size.width * s), y = (int32_t)lround(size.height * s);
    *wide = x > 0 ? x : 1;
    *tall = y > 0 ? y : 1;
    *scale = s;
}

static bool full_screen(void) { return (sp_window.styleMask & NSWindowStyleMaskFullScreen) != 0; }

/// Puts the three round buttons where the app wants them. AppKit puts them back now and then.
void window_move_lights(void) {
    // In full screen they are in a bar of the system's own.
    if (!sp_window || (w.o.lights_x == 0 && w.o.lights_y == 0) || full_screen()) return;
    NSButton *close = [sp_window standardWindowButton:NSWindowCloseButton];
    NSButton *small = [sp_window standardWindowButton:NSWindowMiniaturizeButton];
    NSButton *zoom = [sp_window standardWindowButton:NSWindowZoomButton];
    if (!close || !small || !zoom) return;
    CGFloat bar = sp_window.frame.size.height - sp_window.contentLayoutRect.size.height;
    CGFloat step = small.frame.origin.x - close.frame.origin.x;
    NSPoint at = NSMakePoint(w.o.lights_x, bar - w.o.lights_y - close.frame.size.height);
    for (NSButton *b in @[close, small, zoom]) {
        NSRect r = b.frame;
        r.origin = at;
        b.frame = r;
        at.x += step;
    }
}

/// macOS 15.3 and later. Asked at run time: `@available` would need a piece of clang's own library.
static bool redraws_lights(void) {
    static const BOOL yes = [NSProcessInfo.processInfo
        isOperatingSystemAtLeastVersion:NSOperatingSystemVersion{15, 3, 0}];
    return yes;
}

@implementation SpWindow
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return YES; }

- (void)windowDidResize:(NSNotification *)n { window_move_lights(); }

- (void)windowDidChangeOcclusionState:(NSNotification *)n {
    if (!visible()) return;
    window_move_lights();
    tell(SP_REDRAW, 0, 0, NSZeroPoint);
}

- (void)windowWillEnterFullScreen:(NSNotification *)n {
    if (redraws_lights()) self.titlebarAppearsTransparent = NO;
}

- (void)windowWillExitFullScreen:(NSNotification *)n {
    if (redraws_lights()) self.titlebarAppearsTransparent = YES;
}

- (void)windowDidMove:(NSNotification *)n { tell(SP_MOVED, 0, 0, NSZeroPoint); }

- (void)windowDidBecomeKey:(NSNotification *)n {
    // AppKit says this to a window that is not key when another opens while the app is in the
    // background. Without the answer, the window could not become key again later.
    if (!self.keyWindow) {
        [self resignKeyWindow];
        return;
    }
    mods_refresh();
    window_move_lights();
    tell(SP_ACTIVE, 1, 0, NSZeroPoint);
    // Coming back, it has its frame before the person sees it.
    if (w.was_key) window_draw_now();
    w.was_key = true;
}

- (void)windowDidResignKey:(NSNotification *)n {
    mods_refresh();
    tell(SP_ACTIVE, 0, 0, NSZeroPoint);
}

- (BOOL)windowShouldClose:(NSWindow *)sender {
    // The app closes it, once its work is saved.
    tell(SP_CLOSE, 0, 0, NSZeroPoint);
    return NO;
}
@end

@implementation SpView (Drawing)
- (CALayer *)makeBackingLayer { return gfx_layer(); }

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    gfx_resized();
    tell(SP_SCALE, 0, 0, NSZeroPoint);
    tell(SP_RESIZED, 0, 0, NSZeroPoint);
}

- (void)setFrameSize:(NSSize)size {
    if (NSEqualSizes(size, self.frame.size)) return;
    [super setFrameSize:size];
    gfx_resized();
    tell(SP_RESIZED, 0, 0, NSZeroPoint);
}

- (void)displayLayer:(CALayer *)layer { window_draw_now(); }
@end

@implementation SpDelegate
- (void)applicationWillFinishLaunching:(NSNotification *)n {
    // GPUI turns this off: its guesses slow every key down.
    [NSUserDefaults.standardUserDefaults registerDefaults:@{@"NSAutoFillHeuristicControllerEnabled" : @NO}];
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app {
    if (!w.open) return NSTerminateNow;
    // Quit from the Dock, or the Mac shuts down: the app saves first and then ends by itself. The
    // system waits for that.
    tell(SP_CLOSE, 0, 0, NSZeroPoint);
    return NSTerminateLater;
}

- (BOOL)applicationSupportsSecureRestorableState:(NSApplication *)app { return YES; }

// Comes once launching is done, also for the file the app was started to open.
- (void)application:(NSApplication *)app openURLs:(NSArray<NSURL *> *)urls { shell_opened(urls); }
@end

static void start_app(void) {
    static bool started;
    if (started) return;
    started = true;
    [NSApplication sharedApplication];
    delegate = [SpDelegate new];
    NSApp.delegate = delegate;
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    [NSApp finishLaunching];
}

/// The window, and where its top left corner belongs.
static SpWindow *make_window(NSString *title, NSPoint *corner) {
    NSWindow.allowsAutomaticWindowTabbing = NO;
    // The screen with the menu bar, whose bottom left corner is where places are counted from.
    NSScreen *screen = NSScreen.screens.firstObject;
    if (!screen) screen = NSScreen.mainScreen;
    NSRect whole = screen ? screen.frame : NSMakeRect(0, 0, 1440, 900);
    CGFloat x = (whole.size.width - w.o.w) / 2, y = (whole.size.height - w.o.h) / 2;
    *corner = NSMakePoint(whole.origin.x + x, whole.origin.y + whole.size.height - y);
    // As GPUI does it: a height too high at first, until the corner is put in its place.
    NSRect inside = NSMakeRect(corner->x, corner->y, w.o.w, w.o.h);
    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable |
                              NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskFullSizeContentView;
    SpWindow *win = [[SpWindow alloc] initWithContentRect:inside styleMask:style backing:NSBackingStoreBuffered
                                                    defer:NO screen:screen];
    if (!win) return nil;
    win.releasedWhenClosed = NO;
    win.delegate = win;
    win.title = title;
    win.movable = YES;
    if (w.o.min_w > 0) win.contentMinSize = NSMakeSize(w.o.min_w, w.o.min_h);
    win.titlebarAppearsTransparent = YES;
    win.titleVisibility = NSWindowTitleHidden;
    win.level = NSNormalWindowLevel;
    win.acceptsMouseMovedEvents = YES;
    return win;
}

extern "C" void sp_window_full_speed(void) {}

extern "C" int32_t sp_window_hand_over(const uint8_t *paths, size_t paths_len) {
    (void)paths;
    (void)paths_len;
    return 0;
}

extern "C" int32_t sp_window_open(const char *title, size_t title_len, const uint8_t *icon, size_t icon_len,
                                  const SpOptions *o) {
    (void)icon;  // The Dock shows the bundle's.
    (void)icon_len;
    if (w.open || !pthread_main_np()) return -1;
    @autoreleasepool {
        w.o = *o;
        w.hidden_scale = 1;
        w.count = w.head = w.texts.len = w.texts_head = 0;
        w.pacing = w.in_step = w.drew = w.was_key = w.nudged = false;
        w.depth = w.idle = 0;
        input_reset();
        make_loop();
        if (o->hidden) {
            // No screen says how sharp it is, so whoever wants pictures of a sharp one says so.
            const char *sharp = getenv("SP_WINDOW_SCALE");
            if (sharp && atof(sharp) >= 1 && atof(sharp) <= 4) w.hidden_scale = (float)atof(sharp);
            int32_t bad = gfx_open(true);
            w.open = bad == 0;
            return bad;
        }
        if (!make_stacks()) return -2;
        start_app();
        int32_t bad = gfx_open(false);
        if (bad) return bad;
        NSPoint corner;
        SpWindow *win = make_window(string_of(title, title_len), &corner);
        if (!win) {
            gfx_close();
            return -3;
        }
        sp_window = win;
        w.open = true;
        [win registerForDraggedTypes:@[@"NSFilenamesPboardType"]];
        NSView *content = win.contentView;
        SpView *view = [[SpView alloc] initWithFrame:content.bounds];
        sp_view = view;
        view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        // Set before the view is in the window, or AppKit gives it a layer of its own first.
        view.wantsLayer = YES;
        view.layerContentsRedrawPolicy = NSViewLayerContentsRedrawDuringViewResize;
        [content addSubview:view];
        [win makeFirstResponder:view];
        gfx_resized();
        SpTicks *target = [SpTicks new];
        ticks = [view displayLinkWithTarget:target selector:@selector(tick:)];
        [ticks addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        ticks.paused = YES;
        [NSApp activateIgnoringOtherApps:YES];
        [win makeKeyAndOrderFront:nil];
        [win setFrameTopLeftPoint:corner];
        window_move_lights();
        // Where the pointer already is: AppKit says nothing until it moves.
        tell(SP_MOVE, -1, 0, win.mouseLocationOutsideOfEventStream);
    }
    return 0;
}

extern "C" void sp_window_close(void) {
    if (!w.open) return;
    @autoreleasepool {
        w.open = false;
        [ticks invalidate];
        ticks = nil;
        SpWindow *win = sp_window;
        sp_window = nil;
        sp_view = nil;
        win.delegate = nil;
        [win close];
        gfx_close();
        w.count = 0;
    }
}

extern "C" void sp_window_state(SpState *out) {
    memset(out, 0, sizeof *out);
    if (!w.open) return;
    @autoreleasepool {
        float scale;
        window_size(&out->w, &out->h, &scale);
        out->dpi = (int32_t)lroundf(scale * 96);
        out->mods = mods_now();
        if (!sp_window) return;
        // GPUI's test: as large as the screen without its menu bar and Dock.
        NSScreen *screen = sp_window.screen;
        out->maximized = screen && NSEqualSizes(sp_window.frame.size, screen.visibleFrame.size);
        out->minimized = sp_window.miniaturized;
        out->active = sp_window.keyWindow;
    }
}

extern "C" void sp_window_caption(const int32_t *rects, size_t count) {
    (void)rects;  // A Mac draws the buttons itself.
    (void)count;
}

/// What a double click on a title bar does is the person's choice in System Settings.
static void title_double_click(SpWindow *win) {
    NSDictionary *all = [NSUserDefaults.standardUserDefaults persistentDomainForName:NSGlobalDomain];
    id action = all[@"AppleActionOnDoubleClick"];
    NSString *name = [action isKindOfClass:NSString.class] ? action : @"";
    if ([name isEqualToString:@"None"]) return;
    if ([name isEqualToString:@"Minimize"]) [win miniaturize:nil];
    else [win zoom:nil];
}

extern "C" void sp_window_act(int32_t what) {
    SpWindow *win = sp_window;
    if (!win) return;
    @autoreleasepool {
        if (what == 3) {
            NSEvent *press = input_press();
            if (!press) return;
            input_moves_window();
            window_soon(^{ [win performWindowDragWithEvent:press]; });
            return;
        }
        window_soon(^{
            if (what == 1) [win miniaturize:nil];
            if (what == 2) [win zoom:nil];
            if (what == 4) title_double_click(win);
            if (what == 5) [NSApp orderFrontCharacterPalette:win];
        });
    }
}

extern "C" void sp_window_double_click(int32_t *out, size_t room) {
    if (room < 3) return;
    // Only for presses that came without a count of their own: AppKit counts them itself.
    out[0] = 500;
    out[1] = out[2] = (int32_t)lroundf(4 * scale_now());
}
