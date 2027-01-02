// The window: its class, frame, title bar, and message loop. The rules are GPUI's (see README.md).
//
// The message loop runs on a fiber of its own. While the user drags an edge or opens the system
// menu, Windows runs a loop inside our window procedure and would keep the app from drawing; there
// the procedure switches back to the app's fiber, and the app's next poll goes on where it was.
#include "inside_win.h"
#include <dwmapi.h>
#include <imm.h>
#include <shellapi.h>

HWND sp_hwnd;
Bytes sp_text_out;

static const wchar_t CLASS_NAME[] = L"SpectrumWindow";
// What marks WM_COPYDATA as files to open, from another copy of the app: "SPOF".
static const ULONG_PTR OPENED_DATA = 0x53504f46;
enum { LOOP_TIMER = 1, PACE_MS = 40, SOON_MS = 50 };

static struct {
    void *app, *pump;            // fibers
    bool on_pump, in_loop;       // which one runs; whether Windows runs a loop of its own
    HANDLE wake;
    volatile LONG woken;
    ULONGLONG until;
    // Windows ends an ordinary wait on its next tick, up to 16 ms late: too late for a frame that is
    // being made. A wait of a few milliseconds ends with this timer instead, which keeps signaled.
    HANDLE soon;
    bool timed;
    HANDLE wait;                 // what wait_for waits for
    SpEvent *events;
    size_t head, count, room;
    Bytes texts;                 // of the queued events, in order
    size_t texts_head;
    SpOptions o;
    int32_t caption[12];
    bool active, minimized, was_minimized, win11;
    int frame_w, frame_h;        // how much larger the window is than its inside
    uint32_t mods;
    DWORD thread;
    HICON big, small_;
    // A frame was shown and its turn on the screen has not come.
    bool pacing;
    // The app has another frame to show.
    bool drawing;
    ULONGLONG paced_at;
} w;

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

void bytes_add_wide(Bytes *b, const wchar_t *text, int len) {
    char out[4 * 256];
    while (len > 0) {
        int n = len < 256 ? len : 256;
        // Never part the two halves of one character.
        if (n < len && IS_HIGH_SURROGATE(text[n - 1])) n--;
        int got = WideCharToMultiByte(CP_UTF8, 0, text, n, out, sizeof out, nullptr, nullptr);
        bytes_add(b, out, (size_t)got);
        text += n;
        len -= n;
    }
}

wchar_t *widen(const char *text, size_t len) {
    int n = len ? MultiByteToWideChar(CP_UTF8, 0, text, (int)len, nullptr, 0) : 0;
    wchar_t *out = (wchar_t *)calloc((size_t)n + 1, sizeof(wchar_t));
    if (out && n) MultiByteToWideChar(CP_UTF8, 0, text, (int)len, out, n);
    return out;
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
    at->ms = GetTickCount();
    at->text = (uint32_t)len;
    bytes_add(&w.texts, text, len);
}

void tell(int32_t kind, int32_t a, int32_t b, LPARAM at) {
    SpEvent e = {kind, a, b, GET_X_LPARAM(at), GET_Y_LPARAM(at), mods_now()};
    tell_event(&e, nullptr, 0);
}

void tell_mods(void) {
    uint32_t m = mods_now();
    if (m == w.mods) return;
    w.mods = m;
    tell(SP_MODS, 0, 0, 0);
}

static void measure_frame(HWND h) {
    RECT outer, inner;
    GetWindowRect(h, &outer);
    GetClientRect(h, &inner);
    w.frame_w = (outer.right - outer.left) - (inner.right - inner.left);
    w.frame_h = (outer.bottom - outer.top) - (inner.bottom - inner.top);
}

static void frame_changed(HWND h) {
    SetWindowPos(h, nullptr, 0, 0, 0, 0,
                 SWP_FRAMECHANGED | SWP_NOACTIVATE | SWP_NOCOPYBITS | SWP_NOMOVE | SWP_NOOWNERZORDER |
                     SWP_NOREPOSITION | SWP_NOSENDCHANGING | SWP_NOSIZE | SWP_NOZORDER);
}

// Windows keeps its resize borders on three sides. The top edge keeps the one row Windows 11 draws
// its border in, and there the app's own title bar takes the place of the system's.
static LRESULT inner_size(HWND h, LPARAM lp) {
    RECT *r = ((NCCALCSIZE_PARAMS *)lp)->rgrc;
    UINT dpi = GetDpiForWindow(h);
    int frame = GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
    bool zoomed = IsZoomed(h);
    r->left += frame;
    r->right -= frame;
    r->bottom -= frame;
    r->top += zoomed ? frame : w.win11 ? (int)((float)dpi / 96.0f + 0.5f) : 0;
    if (zoomed) {
        // A window as large as the screen would keep a taskbar that hides itself from coming back.
        for (UINT edge = ABE_LEFT; edge <= ABE_BOTTOM; edge++) {
            APPBARDATA bar = {sizeof bar};
            bar.uEdge = edge;
            if (!SHAppBarMessage(ABM_GETAUTOHIDEBAR, &bar)) continue;
            if (edge == ABE_LEFT) r->left += 1;
            if (edge == ABE_TOP) r->top += 1;
            if (edge == ABE_RIGHT) r->right -= 1;
            if (edge == ABE_BOTTOM) r->bottom -= 1;
            break;
        }
    }
    return 0;
}

static LRESULT hit_test(HWND h, WPARAM wp, LPARAM lp) {
    POINT at = {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
    ScreenToClient(h, &at);
    // Only the maximize button has a name of its own: Windows 11 shows its window layouts there. The
    // other two are ordinary parts of the window, and the app hears of all three the same way.
    const int32_t *max = w.caption + 4;
    if (at.x >= max[0] && at.x < max[2] && at.y >= max[1] && at.y < max[3]) return HTMAXBUTTON;
    LRESULT hit = DefWindowProcW(h, WM_NCHITTEST, wp, lp);
    if (hit == HTNOWHERE || (hit >= HTLEFT && hit <= HTBOTTOMRIGHT)) return hit;
    for (const int32_t *b = w.caption; b < w.caption + 12; b += 4) {
        if (at.x >= b[0] && at.x < b[2] && at.y >= b[1] && at.y < b[3]) return HTCLIENT;
    }
    if (!IsZoomed(h) && at.y >= 0 && at.y <= GetSystemMetricsForDpi(SM_CYFRAME, GetDpiForWindow(h))) return HTTOP;
    return HTCLIENT;
}

// ---- Fibers ----

/// Whether the screen takes another frame yet.
static bool screen_open(void) {
    if (!w.pacing) return true;
    HANDLE pace = gfx_pace();
    bool open = !pace || WaitForSingleObject(pace, 0) == WAIT_OBJECT_0;
    if (open || GetTickCount64() - w.paced_at >= PACE_MS) w.pacing = false;
    return !w.pacing;
}

static bool ready(void) {
    if (w.wait) return WaitForSingleObject(w.wait, 0) == WAIT_OBJECT_0;
    shell_poll();
    if (InterlockedExchange(&w.woken, 0)) tell(SP_WAKE, 0, 0, 0);
    if (w.count || (w.drawing && screen_open())) return true;
    return w.timed ? WaitForSingleObject(w.soon, 0) == WAIT_OBJECT_0 : GetTickCount64() >= w.until;
}

/// Lets the app run from inside a loop of Windows' own.
static void let_draw(void) {
    if (!w.on_pump || !w.in_loop || !ready()) return;
    w.on_pump = false;
    SwitchToFiber(w.app);
}

static void CALLBACK pump(void *) {
    for (;;) {
        MSG m;
        while (PeekMessageW(&m, nullptr, 0, 0, PM_REMOVE)) {
            if (m.message == WM_QUIT) tell(SP_CLOSE, 0, 0, 0);
            else DispatchMessageW(&m);
        }
        if (ready()) {
            w.on_pump = false;
            SwitchToFiber(w.app);
            continue;
        }
        HANDLE on[3] = {w.wait ? w.wait : w.wake};
        DWORD n = 1;
        bool paced = false;
        ULONGLONG now = GetTickCount64();
        DWORD ms = w.wait || w.timed || w.until == ~0ull ? INFINITE : (DWORD)(w.until > now ? w.until - now : 0);
        if (w.drawing && w.pacing && !w.wait) {
            HANDLE pace = gfx_pace();
            if (pace) {
                on[n++] = pace;
                paced = true;
            }
            if (ms > (DWORD)PACE_MS) ms = (DWORD)PACE_MS;
        }
        if (w.timed && !w.wait) on[n++] = w.soon;
        uint32_t rest = gfx_rest();
        if (rest < ms && !w.wait) ms = rest;
        DWORD got = MsgWaitForMultipleObjectsEx(n, on, ms, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
        // Waiting took the signal, and `ready` must not wait for it again.
        if (paced && got == WAIT_OBJECT_0 + 1) w.pacing = false;
    }
}

static void run_pump(void) {
    w.on_pump = true;
    SwitchToFiber(w.pump);
}

extern "C" int32_t sp_window_poll(uint32_t wait_ms, int32_t drawing) {
    if (!sp_hwnd) return 0;
    w.drawing = drawing != 0;
    w.until = wait_ms == ~0u ? ~0ull : GetTickCount64() + wait_ms;
    LARGE_INTEGER after;
    after.QuadPart = -(LONGLONG)wait_ms * 10000;
    w.timed = w.soon && wait_ms > 0 && wait_ms <= SOON_MS && SetWaitableTimer(w.soon, &after, 0, nullptr, nullptr, FALSE);
    run_pump();
    return (int32_t)w.count;
}

extern "C" int32_t sp_window_may_draw(void) { return screen_open(); }

void wait_for(HANDLE done) {
    if (!sp_hwnd || GetCurrentThreadId() != w.thread || w.on_pump) {
        WaitForSingleObject(done, INFINITE);
        return;
    }
    w.wait = done;
    run_pump();
    w.wait = nullptr;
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

extern "C" void sp_window_wake(void) {
    InterlockedExchange(&w.woken, 1);
    if (w.wake) SetEvent(w.wake);
}

// ---- The window procedure ----

static LRESULT CALLBACK procedure(HWND h, UINT msg, WPARAM wp, LPARAM lp) {
    LRESULT out = 0;
    if (pointer_message(h, msg, wp, lp, &out) || input_message(h, msg, wp, lp, &out)) {
        let_draw();
        return out;
    }
    switch (msg) {
    case WM_CREATE:
        frame_changed(h);
        return 0;
    case WM_NCCALCSIZE:
        if (wp) return inner_size(h, lp);
        break;
    case WM_NCHITTEST:
        return hit_test(h, wp, lp);
    case WM_GETMINMAXINFO: {
        float s = (float)GetDpiForWindow(h) / 96.0f;
        MINMAXINFO *m = (MINMAXINFO *)lp;
        // A window nobody sees keeps the size it asks for, however small the screen, so that a
        // benchmark lays out the same on a build machine's small screen as on a person's.
        if (w.o.hidden) m->ptMaxTrackSize.x = m->ptMaxTrackSize.y = 32000;
        if (w.o.min_w <= 0) return 0;
        m->ptMinTrackSize.x = (int)(w.o.min_w * s) + w.frame_w;
        m->ptMinTrackSize.y = (int)(w.o.min_h * s) + w.frame_h;
        return 0;
    }
    case WM_MOVE:
        tell(SP_MOVED, 0, 0, 0);
        let_draw();
        return 0;
    case WM_SIZE:
        if (wp == SIZE_MINIMIZED) {
            w.minimized = true;
            return 0;
        }
        w.minimized = false;
        tell(SP_RESIZED, 0, 0, 0);
        let_draw();
        return 0;
    case WM_DPICHANGED: {
        RECT *r = (RECT *)lp;
        measure_frame(h);
        tell(SP_SCALE, 0, 0, 0);
        SetWindowPos(h, nullptr, r->left, r->top, r->right - r->left, r->bottom - r->top, SWP_NOZORDER | SWP_NOACTIVATE);
        measure_frame(h);
        tell(SP_RESIZED, 0, 0, 0);
        return 0;
    }
    case WM_ENTERSIZEMOVE:
    case WM_ENTERMENULOOP:
        w.in_loop = true;
        SetTimer(h, LOOP_TIMER, USER_TIMER_MINIMUM, nullptr);
        break;
    case WM_EXITSIZEMOVE:
    case WM_EXITMENULOOP:
        w.in_loop = false;
        KillTimer(h, LOOP_TIMER);
        input_loop_ended(h);
        break;
    case WM_TIMER:
        if (wp == LOOP_TIMER) {
            let_draw();
            return 0;
        }
        break;
    case WM_PAINT:
        ValidateRect(h, nullptr);
        tell(SP_REDRAW, 0, 0, 0);
        let_draw();
        return 0;
    case WM_ERASEBKGND:
        return 1;
    case WM_ACTIVATE:
        w.active = LOWORD(wp) != WA_INACTIVE;
        tell(SP_ACTIVE, w.active, 0, 0);
        tell_mods();
        break;
    case WM_CLOSE:
        tell(SP_CLOSE, 0, 0, 0);
        return 0;
    case WM_COPYDATA: {
        const COPYDATASTRUCT *c = (const COPYDATASTRUCT *)lp;
        if (!c || c->dwData != OPENED_DATA || w.o.hidden) break;
        SpEvent e = {SP_OPENED};
        tell_event(&e, c->lpData, c->cbData);
        if (IsIconic(h)) ShowWindow(h, SW_RESTORE);
        SetForegroundWindow(h);
        sp_window_wake();
        return 1;
    }
    case WM_SETTINGCHANGE:
        measure_frame(h);
        frame_changed(h);
        return 0;
    case WM_DISPLAYCHANGE:
        if (!MonitorFromWindow(h, MONITOR_DEFAULTTONULL) && !w.o.hidden) ShowWindow(h, SW_SHOWNORMAL);
        tell(SP_REDRAW, 0, 0, 0);
        break;
    case WM_NCDESTROY:
        if (h == sp_hwnd) sp_hwnd = nullptr;
        break;
    }
    return DefWindowProcW(h, msg, wp, lp);
}

static bool windows_11(void) {
    typedef LONG(WINAPI * Version)(OSVERSIONINFOW *);
    Version ask = (Version)(void *)GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "RtlGetVersion");
    OSVERSIONINFOW v = {sizeof v};
    return ask && ask(&v) == 0 && v.dwBuildNumber >= 22000;
}

// `bytes` is an .ico file or a PNG picture; without any it is the program's own first icon.
static HICON make_icon(const uint8_t *bytes, size_t len, int size) {
    if (len > 6 && bytes[0] == 0 && bytes[1] == 0 && bytes[2] == 1) {
        int at = LookupIconIdFromDirectoryEx((BYTE *)bytes, TRUE, size, size, LR_DEFAULTCOLOR);
        if (at > 0 && (size_t)at < len)
            return CreateIconFromResourceEx((BYTE *)bytes + at, (DWORD)(len - (size_t)at), TRUE, 0x30000, size, size, 0);
        return nullptr;
    }
    if (len) return CreateIconFromResourceEx((BYTE *)bytes, (DWORD)len, TRUE, 0x30000, size, size, 0);
    return (HICON)LoadImageW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(1), IMAGE_ICON, size, size, 0);
}

static void place(HWND h) {
    float s = (float)GetDpiForWindow(h) / 96.0f;
    measure_frame(h);
    int wide = (int)(w.o.w * s + 0.5f), tall = (int)(w.o.h * s + 0.5f);
    if (w.o.hidden) {
        SetWindowPos(h, nullptr, -6000, 0, wide + w.frame_w, tall + w.frame_h, SWP_NOZORDER | SWP_NOACTIVATE);
        ShowWindow(h, SW_SHOWNOACTIVATE);
        return;
    }
    MONITORINFO m = {sizeof m};
    POINT zero = {0, 0};
    GetMonitorInfoW(MonitorFromPoint(zero, MONITOR_DEFAULTTOPRIMARY), &m);
    // The middle of the whole screen, as GPUI centers it, with half of the borders on each side.
    int x = (int)((float)(m.rcMonitor.left + m.rcMonitor.right - wide) / 2.0f);
    int y = (int)((float)(m.rcMonitor.top + m.rcMonitor.bottom - tall) / 2.0f);
    WINDOWPLACEMENT p = {sizeof p};
    GetWindowPlacement(h, &p);
    p.rcNormalPosition.left = x - w.frame_w / 2;
    p.rcNormalPosition.top = y - w.frame_h / 2;
    p.rcNormalPosition.right = p.rcNormalPosition.left + wide + w.frame_w;
    p.rcNormalPosition.bottom = p.rcNormalPosition.top + tall + w.frame_h;
    p.showCmd = SW_SHOWNORMAL;
    SetWindowPlacement(h, &p);
    SetForegroundWindow(h);
}

extern "C" void sp_window_full_speed(void) {
    PROCESS_POWER_THROTTLING_STATE s = {PROCESS_POWER_THROTTLING_CURRENT_VERSION, PROCESS_POWER_THROTTLING_EXECUTION_SPEED, 0};
    SetProcessInformation(GetCurrentProcess(), ProcessPowerThrottling, &s, sizeof s);
}

extern "C" int32_t sp_window_hand_over(const uint8_t *paths, size_t paths_len) {
    // Windows nobody sees, such as a benchmark's, are not the person's.
    HWND other = nullptr;
    while ((other = FindWindowExW(nullptr, other, CLASS_NAME, nullptr)) && !IsWindowVisible(other)) {}
    if (!other) return 0;
    // Started by Explorer, this copy may bring a window forward; the one that is open may not.
    DWORD id = 0;
    GetWindowThreadProcessId(other, &id);
    AllowSetForegroundWindow(id);
    COPYDATASTRUCT c = {OPENED_DATA, (DWORD)paths_len, (void *)paths};
    DWORD_PTR took = 0;
    if (!SendMessageTimeoutW(other, WM_COPYDATA, 0, (LPARAM)&c, SMTO_ABORTIFHUNG, 5000, &took)) return 0;
    return took == 1;
}

extern "C" int32_t sp_window_open(const char *title, size_t title_len, const uint8_t *icon, size_t icon_len,
                                  const SpOptions *o) {
    if (sp_hwnd) return ERROR_ALREADY_EXISTS;
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    HINSTANCE self = GetModuleHandleW(nullptr);
    w.o = *o;
    w.win11 = windows_11();
    w.thread = GetCurrentThreadId();
    w.count = w.head = w.texts.len = w.texts_head = 0;
    w.active = w.minimized = w.in_loop = w.pacing = false;
    w.mods = 0;
    memset(w.caption, 0, sizeof w.caption);
    input_reset();
    if (!w.wake) w.wake = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    // The app's own work fills every core while a photo is drawn. It never keeps the window from
    // answering.
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_ABOVE_NORMAL);
    if (!w.soon) w.soon = CreateWaitableTimerExW(nullptr, nullptr, CREATE_WAITABLE_TIMER_MANUAL_RESET | CREATE_WAITABLE_TIMER_HIGH_RESOLUTION, TIMER_ALL_ACCESS);
    if (!w.app) {
        w.app = IsThreadAFiber() ? GetCurrentFiber() : ConvertThreadToFiberEx(nullptr, FIBER_FLAG_FLOAT_SWITCH);
        w.pump = CreateFiberEx(0, 1 << 20, FIBER_FLAG_FLOAT_SWITCH, pump, nullptr);
        if (!w.app || !w.pump) return (int32_t)GetLastError();
        WNDCLASSEXW c = {sizeof c};
        c.style = CS_HREDRAW | CS_VREDRAW;
        c.lpfnWndProc = procedure;
        c.hInstance = self;
        c.hbrBackground = CreateSolidBrush(0);
        c.lpszClassName = CLASS_NAME;
        if (!RegisterClassExW(&c)) return (int32_t)GetLastError();
    }
    wchar_t *name = widen(title, title_len);
    DWORD ex = WS_EX_NOREDIRECTIONBITMAP | (o->hidden ? WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE : WS_EX_APPWINDOW);
    HWND h = CreateWindowExW(ex, CLASS_NAME, name, WS_SYSMENU | WS_THICKFRAME | WS_MAXIMIZEBOX | WS_MINIMIZEBOX,
                             CW_USEDEFAULT, CW_USEDEFAULT, CW_USEDEFAULT, CW_USEDEFAULT, nullptr, nullptr, self, nullptr);
    free(name);
    if (!h) return (int32_t)GetLastError();
    sp_hwnd = h;
    BOOL dark = TRUE;
    DwmSetWindowAttribute(h, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark, sizeof dark);
    UINT dpi = GetDpiForWindow(h);
    w.big = make_icon(icon, icon_len, GetSystemMetricsForDpi(SM_CXICON, dpi));
    w.small_ = make_icon(icon, icon_len, GetSystemMetricsForDpi(SM_CXSMICON, dpi));
    if (w.big) SendMessageW(h, WM_SETICON, ICON_BIG, (LPARAM)w.big);
    if (w.small_) SendMessageW(h, WM_SETICON, ICON_SMALL, (LPARAM)w.small_);
    int32_t bad = gfx_open(h);
    if (bad) {
        sp_window_close();
        return bad;
    }
    shell_open(h);
    place(h);
    return 0;
}

extern "C" void sp_window_close(void) {
    HWND h = sp_hwnd;
    if (!h) return;
    shell_close(h);
    gfx_close();
    DestroyWindow(h);
    sp_hwnd = nullptr;
    if (w.big) DestroyIcon(w.big);
    if (w.small_) DestroyIcon(w.small_);
    w.big = w.small_ = nullptr;
    w.count = 0;
    // A quit left behind would end the next window's first poll.
    MSG m;
    while (PeekMessageW(&m, nullptr, WM_QUIT, WM_QUIT, PM_REMOVE)) {}
}

extern "C" void sp_window_state(SpState *out) {
    memset(out, 0, sizeof *out);
    if (!sp_hwnd) return;
    RECT r;
    GetClientRect(sp_hwnd, &r);
    out->w = r.right > 0 ? r.right : 1;
    out->h = r.bottom > 0 ? r.bottom : 1;
    out->dpi = (int32_t)GetDpiForWindow(sp_hwnd);
    out->maximized = IsZoomed(sp_hwnd);
    out->minimized = IsIconic(sp_hwnd);
    out->active = w.active;
    out->mods = mods_now();
}

void window_presented(void) {
    w.pacing = !w.in_loop && !w.minimized;
    w.paced_at = GetTickCount64();
}

extern "C" void sp_window_caption(const int32_t *rects, size_t count) {
    if (count == 12) memcpy(w.caption, rects, sizeof w.caption);
}

extern "C" void sp_window_act(int32_t what) {
    // A window nobody sees would come onto the screen.
    if (!sp_hwnd || !IsWindowVisible(sp_hwnd)) return;
    if (what == 1) ShowWindowAsync(sp_hwnd, SW_MINIMIZE);
    if (what == 2) ShowWindowAsync(sp_hwnd, IsZoomed(sp_hwnd) ? SW_RESTORE : SW_MAXIMIZE);
    if (what == 3) {
        ReleaseCapture();
        PostMessageW(sp_hwnd, WM_SYSCOMMAND, SC_MOVE | HTCAPTION, 0);
    }
}

extern "C" void sp_window_double_click(int32_t *out, size_t room) {
    if (room < 3) return;
    out[0] = (int32_t)GetDoubleClickTime();
    out[1] = GetSystemMetrics(SM_CXDOUBLECLK);
    out[2] = GetSystemMetrics(SM_CYDOUBLECLK);
}

extern "C" void sp_window_post(uint32_t message, uint64_t a, int64_t b) {
    if (sp_hwnd) PostMessageW(sp_hwnd, message, (WPARAM)a, (LPARAM)b);
}
