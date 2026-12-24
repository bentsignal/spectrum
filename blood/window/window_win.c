// What Blood's UI library leaves out of its Windows window: a title bar the app draws itself,
// the right and middle buttons, files dragged in from other programs, and keys being let go.
// It sits in front of the library's own window procedure and passes everything else on.
#define COBJMACROS
#define WIN32_LEAN_AND_MEAN
#define UNICODE
#include <windows.h>
#include <commctrl.h>
#include <dwmapi.h>
#include <ole2.h>
#include <shellapi.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <windowsx.h>

extern uint64_t blood_ui_post_event(uint64_t host, uint64_t kind, uint64_t mods, int64_t a, int64_t b);

enum { EV_MOVE = 3, EV_DOWN = 4, EV_UP = 5 };
enum { BUTTON_RIGHT = 1u << 16, BUTTON_MIDDLE = 2u << 16 };
// What `sp_window_next` tells the app of.
enum { NEWS_NONE, NEWS_MODS, NEWS_KEY_UP, NEWS_FILES_OVER, NEWS_FILES_GONE, NEWS_FILES, NEWS_ZOOMED, NEWS_ACTIVE };
enum { NEWS_ROOM = 256, FILES_ROOM = 1024 };

typedef struct News { int32_t kind, a, b, c; } News;

static struct {
    HWND hwnd;
    uint64_t host;
    // The caption buttons' block at the top right, in points; Windows is told where maximize is, for Snap Layouts.
    float button_w, button_h;
    int captions;
    int over;
    News news[NEWS_ROOM];
    unsigned head, count;
    wchar_t *files[FILES_ROOM];
    unsigned file_count;
    uint32_t mods;
    bool dropping;
} w;

static void tell(int kind, int a, int b, int c) {
    if (w.count == NEWS_ROOM) { w.head = (w.head + 1) % NEWS_ROOM; w.count--; }
    w.news[(w.head + w.count++) % NEWS_ROOM] = (News){ kind, a, b, c };
}

static float scale(void) { return (float)GetDpiForWindow(w.hwnd) / 96.0f; }

static uint32_t mods_now(void) {
    uint32_t m = 0;
    if (GetKeyState(VK_CONTROL) & 0x8000) m |= 1;
    if (GetKeyState(VK_SHIFT) & 0x8000) m |= 2;
    if (GetKeyState(VK_MENU) & 0x8000) m |= 4;
    if ((GetKeyState(VK_LWIN) | GetKeyState(VK_RWIN)) & 0x8000) m |= 8;
    return m;
}

static void check_mods(void) {
    uint32_t m = mods_now();
    if (m != w.mods) { w.mods = m; tell(NEWS_MODS, (int)m, 0, 0); }
}

static void post_pointer(int kind, uint32_t button, LPARAM lp) {
    float s = scale() / 16.0f;
    (void)blood_ui_post_event(w.host, (uint64_t)kind, mods_now() | button,
                              (int64_t)((float)GET_X_LPARAM(lp) / s), (int64_t)((float)GET_Y_LPARAM(lp) / s));
}

// The same insets as the Rust app's framework: Windows keeps its resize frame on three sides, and
// the top edge keeps the one row Windows 11 draws its border in.
static LRESULT frame_size(HWND h, LPARAM lp) {
    NCCALCSIZE_PARAMS *p = (NCCALCSIZE_PARAMS *)lp;
    UINT dpi = GetDpiForWindow(h);
    int frame = GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
    p->rgrc[0].left += frame;
    p->rgrc[0].right -= frame;
    p->rgrc[0].bottom -= frame;
    p->rgrc[0].top += IsZoomed(h) ? frame : (int)((float)dpi / 96.0f + 0.5f);
    if (IsZoomed(h)) {
        // A window the exact size of the screen hides a taskbar that hides itself.
        for (UINT edge = ABE_LEFT; edge <= ABE_BOTTOM; edge++) {
            APPBARDATA bar = { .cbSize = sizeof bar, .uEdge = edge };
            if (!SHAppBarMessage(ABM_GETAUTOHIDEBAR, &bar)) continue;
            if (edge == ABE_LEFT) p->rgrc[0].left += 1;
            if (edge == ABE_TOP) p->rgrc[0].top += 1;
            if (edge == ABE_RIGHT) p->rgrc[0].right -= 1;
            if (edge == ABE_BOTTOM) p->rgrc[0].bottom -= 1;
            break;
        }
    }
    return 0;
}

static LRESULT hit_test(HWND h, WPARAM wp, LPARAM lp) {
    LRESULT hit = DefWindowProcW(h, WM_NCHITTEST, wp, lp);
    if (hit == HTNOWHERE || (hit >= HTLEFT && hit <= HTBOTTOMRIGHT)) return hit;
    POINT at = { GET_X_LPARAM(lp), GET_Y_LPARAM(lp) };
    ScreenToClient(h, &at);
    UINT dpi = GetDpiForWindow(h);
    if (!IsZoomed(h) && at.y >= 0 && at.y <= GetSystemMetricsForDpi(SM_CYFRAME, dpi)) return HTTOP;
    RECT c;
    GetClientRect(h, &c);
    float s = scale();
    if (w.captions == 3 && at.y < (LONG)(w.button_h * s)) {
        LONG one = (LONG)(w.button_w * s);
        if (at.x >= c.right - 2 * one && at.x < c.right - one) return HTMAXBUTTON;
    }
    return HTCLIENT;
}

static LRESULT CALLBACK in_front(HWND h, UINT msg, WPARAM wp, LPARAM lp, UINT_PTR id, DWORD_PTR ref) {
    (void)id; (void)ref;
    switch (msg) {
    case WM_NCCALCSIZE:
        if (wp) return frame_size(h, lp);
        break;
    case WM_NCHITTEST:
        return hit_test(h, wp, lp);
    // Over the maximize button Windows sends its own kind of mouse messages; the app draws the button.
    case WM_NCMOUSEMOVE:
    case WM_NCLBUTTONDOWN:
    case WM_NCLBUTTONUP:
    case WM_NCLBUTTONDBLCLK:
        if (wp == HTMAXBUTTON) {
            POINT at = { GET_X_LPARAM(lp), GET_Y_LPARAM(lp) };
            ScreenToClient(h, &at);
            LPARAM here = MAKELPARAM(at.x, at.y);
            if (msg == WM_NCMOUSEMOVE) {
                TRACKMOUSEEVENT t = { sizeof t, TME_LEAVE | TME_NONCLIENT, h, 0 };
                TrackMouseEvent(&t);
                post_pointer(EV_MOVE, 0, here);
                break;
            }
            return DefSubclassProc(h, msg == WM_NCLBUTTONUP ? WM_LBUTTONUP : WM_LBUTTONDOWN, 0, here);
        }
        break;
    case WM_MOUSELEAVE:
    case WM_NCMOUSELEAVE: {
        POINT at;
        GetCursorPos(&at);
        ScreenToClient(h, &at);
        RECT c;
        GetClientRect(h, &c);
        // The library keeps the last place it saw, so what was hovered would stay lit.
        if (!PtInRect(&c, at)) post_pointer(EV_MOVE, 0, MAKELPARAM(-100, -100));
        break;
    }
    case WM_RBUTTONDOWN: SetCapture(h); post_pointer(EV_DOWN, BUTTON_RIGHT, lp); return 0;
    case WM_RBUTTONUP: if (GetCapture() == h) ReleaseCapture(); post_pointer(EV_UP, BUTTON_RIGHT, lp); return 0;
    case WM_MBUTTONDOWN: SetCapture(h); post_pointer(EV_DOWN, BUTTON_MIDDLE, lp); return 0;
    case WM_MBUTTONUP: if (GetCapture() == h) ReleaseCapture(); post_pointer(EV_UP, BUTTON_MIDDLE, lp); return 0;
    case WM_KEYDOWN:
    case WM_SYSKEYDOWN:
        check_mods();
        break;
    case WM_KEYUP:
    case WM_SYSKEYUP:
        check_mods();
        tell(NEWS_KEY_UP, (int)wp, 0, 0);
        break;
    case WM_ACTIVATE:
        if (LOWORD(wp) == WA_INACTIVE && w.mods) { w.mods = 0; tell(NEWS_MODS, 0, 0, 0); }
        tell(NEWS_ACTIVE, LOWORD(wp) != WA_INACTIVE, 0, 0);
        break;
    case WM_SIZE:
        tell(NEWS_ZOOMED, wp == SIZE_MAXIMIZED, 0, 0);
        break;
    case WM_NCDESTROY:
        RevokeDragDrop(h);
        RemoveWindowSubclass(h, in_front, 1);
        w.hwnd = NULL;
        break;
    }
    return DefSubclassProc(h, msg, wp, lp);
}

// Files dragged in from other programs.
static bool has_files(IDataObject *data) {
    FORMATETC f = { CF_HDROP, NULL, DVASPECT_CONTENT, -1, TYMED_HGLOBAL };
    return IDataObject_QueryGetData(data, &f) == S_OK;
}

static void tell_at(int kind, POINTL at) {
    POINT p = { at.x, at.y };
    ScreenToClient(w.hwnd, &p);
    float s = scale() / 16.0f;
    tell(kind, (int)((float)p.x / s), (int)((float)p.y / s), (int)w.file_count);
}

static HRESULT STDMETHODCALLTYPE drop_query(IDropTarget *t, REFIID id, void **out) {
    if (IsEqualIID(id, &IID_IUnknown) || IsEqualIID(id, &IID_IDropTarget)) { *out = t; return S_OK; }
    *out = NULL;
    return E_NOINTERFACE;
}
static ULONG STDMETHODCALLTYPE drop_hold(IDropTarget *t) { (void)t; return 1; }

static HRESULT STDMETHODCALLTYPE drop_enter(IDropTarget *t, IDataObject *data, DWORD keys, POINTL at, DWORD *effect) {
    (void)t; (void)keys;
    w.dropping = has_files(data);
    *effect = w.dropping ? DROPEFFECT_COPY : DROPEFFECT_NONE;
    if (w.dropping) tell_at(NEWS_FILES_OVER, at);
    return S_OK;
}
static HRESULT STDMETHODCALLTYPE drop_over(IDropTarget *t, DWORD keys, POINTL at, DWORD *effect) {
    (void)t; (void)keys;
    *effect = w.dropping ? DROPEFFECT_COPY : DROPEFFECT_NONE;
    if (w.dropping) tell_at(NEWS_FILES_OVER, at);
    return S_OK;
}
static HRESULT STDMETHODCALLTYPE drop_leave(IDropTarget *t) {
    (void)t;
    w.dropping = false;
    tell(NEWS_FILES_GONE, 0, 0, 0);
    return S_OK;
}
static HRESULT STDMETHODCALLTYPE drop_drop(IDropTarget *t, IDataObject *data, DWORD keys, POINTL at, DWORD *effect) {
    (void)t; (void)keys;
    w.dropping = false;
    *effect = DROPEFFECT_NONE;
    FORMATETC f = { CF_HDROP, NULL, DVASPECT_CONTENT, -1, TYMED_HGLOBAL };
    STGMEDIUM got = { 0 };
    if (IDataObject_GetData(data, &f, &got) != S_OK) { tell(NEWS_FILES_GONE, 0, 0, 0); return S_OK; }
    for (unsigned i = 0; i < w.file_count; i++) free(w.files[i]);
    w.file_count = 0;
    HDROP drop = (HDROP)got.hGlobal;
    UINT n = DragQueryFileW(drop, 0xFFFFFFFF, NULL, 0);
    for (UINT i = 0; i < n && w.file_count < FILES_ROOM; i++) {
        UINT len = DragQueryFileW(drop, i, NULL, 0) + 1;
        wchar_t *path = malloc(len * sizeof *path);
        if (path && DragQueryFileW(drop, i, path, len)) w.files[w.file_count++] = path;
        else free(path);
    }
    ReleaseStgMedium(&got);
    *effect = DROPEFFECT_COPY;
    tell_at(NEWS_FILES, at);
    return S_OK;
}

static IDropTargetVtbl drop_calls = { drop_query, drop_hold, drop_hold, drop_enter, drop_over, drop_leave, drop_drop };
static IDropTarget drop_target = { &drop_calls };

static BOOL CALLBACK ours(HWND h, LPARAM out) {
    DWORD process = 0;
    wchar_t name[64] = L"";
    GetWindowThreadProcessId(h, &process);
    GetClassNameW(h, name, 64);
    if (process != GetCurrentProcessId() || wcscmp(name, L"BloodUiWindowClass")) return TRUE;
    *(HWND *)out = h;
    return FALSE;
}

/// Takes the window over: `host` is the library's own number for it. 1 when done.
int32_t sp_window_attach(uint64_t host, float button_w, float button_h) {
    HWND h = NULL;
    EnumWindows(ours, (LPARAM)&h);
    if (!h) return 0;
    w.hwnd = h;
    w.host = host;
    w.button_w = button_w;
    w.button_h = button_h;
    w.captions = 3;
    if (!SetWindowSubclass(h, in_front, 1, 0)) return 0;
    if (SUCCEEDED(OleInitialize(NULL))) RegisterDragDrop(h, &drop_target);
    SetWindowPos(h, NULL, 0, 0, 0, 0, SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
    return 1;
}

/// Sets the size inside the frame, in points, and puts the window in the middle of its screen.
void sp_window_center(float width, float height) {
    if (!w.hwnd) return;
    UINT dpi = GetDpiForWindow(w.hwnd);
    float s = scale();
    int frame = GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
    int wide = (int)(width * s + 0.5f) + 2 * frame, tall = (int)(height * s + 0.5f) + frame + (int)(s + 0.5f);
    MONITORINFO m = { .cbSize = sizeof m };
    GetMonitorInfoW(MonitorFromWindow(w.hwnd, MONITOR_DEFAULTTONEAREST), &m);
    RECT r = m.rcWork;
    if (wide > r.right - r.left) wide = r.right - r.left;
    if (tall > r.bottom - r.top) tall = r.bottom - r.top;
    SetWindowPos(w.hwnd, NULL, (r.left + r.right - wide) / 2, (r.top + r.bottom - tall) / 2, wide, tall, SWP_NOZORDER);
}

/// The next thing that happened, or 0. `out` gets kind, a, b, c.
int32_t sp_window_next(int32_t *out, uint64_t room) {
    if (!w.count || room < 4) return 0;
    News n = w.news[w.head];
    out[0] = n.kind; out[1] = n.a; out[2] = n.b; out[3] = n.c;
    w.head = (w.head + 1) % NEWS_ROOM;
    w.count--;
    return 1;
}

/// Writes the `n`th dropped file's path as UTF-8 and returns its length with the zero, or what it would need.
int32_t sp_window_file(uint32_t n, char *out, uint64_t room) {
    if (n >= w.file_count) return 0;
    int need = WideCharToMultiByte(CP_UTF8, 0, w.files[n], -1, NULL, 0, NULL, NULL);
    if ((uint64_t)need <= room) WideCharToMultiByte(CP_UTF8, 0, w.files[n], -1, out, need, NULL, NULL);
    return need;
}

/// 1 minimize, 2 maximize or restore, 3 close, 4 move with the held mouse, 5 maximize, 6 restore.
void sp_window_do(int32_t what) {
    if (!w.hwnd) return;
    switch (what) {
    case 1: ShowWindowAsync(w.hwnd, SW_MINIMIZE); break;
    case 2: ShowWindowAsync(w.hwnd, IsZoomed(w.hwnd) ? SW_RESTORE : SW_MAXIMIZE); break;
    case 3: PostMessageW(w.hwnd, WM_CLOSE, 0, 0); break;
    case 4:
        ReleaseCapture();
        PostMessageW(w.hwnd, WM_SYSCOMMAND, SC_MOVE | HTCAPTION, 0);
        break;
    case 5: ShowWindowAsync(w.hwnd, SW_MAXIMIZE); break;
    case 6: ShowWindowAsync(w.hwnd, SW_RESTORE); break;
    }
}

int32_t sp_window_is_zoomed(void) { return w.hwnd && IsZoomed(w.hwnd); }

/// Milliseconds and points a second press may take and stray to be a double click.
int32_t sp_window_double_click_ms(void) { return (int32_t)GetDoubleClickTime(); }
