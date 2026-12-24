// The pointer, the keyboard, and input methods. What Windows says is passed on nearly as it comes;
// events.blood gives it names and counts clicks.
#include "inside_win.h"
#include <imm.h>

static struct {
    bool tracking, over;
    uint32_t held;           // bits by button
    int32_t cursor;
    bool field;              // a text field has the keyboard
    POINT caret;
    int32_t caret_h;
    bool composing, dead;    // an input method, or an accent waiting for its letter
    wchar_t high;            // the first half of a character sent in two
} in;

void input_reset(void) { memset(&in, 0, sizeof in); }

static bool down(int key) { return GetKeyState(key) < 0; }

// Right Alt is the Ctrl+Alt of these layouts: it types and is no shortcut.
static bool layout_has_altgr(void) {
    switch (LOWORD((DWORD_PTR)GetKeyboardLayout(0))) {
    case 0x0407: case 0x040C: case 0x040A: case 0x0415: case 0x0413: case 0x0816: case 0x041D: case 0x0414:
    case 0x040B: case 0x041F: case 0x0419: case 0x0405: case 0x040E: case 0x0424: case 0x041B: case 0x0418:
        return true;
    }
    return false;
}

uint32_t mods_now(void) {
    bool altgr = down(VK_RMENU) && down(VK_LCONTROL) && layout_has_altgr();
    uint32_t m = 0;
    if (down(VK_CONTROL) && !altgr) m |= SP_CTRL;
    if (down(VK_SHIFT)) m |= SP_SHIFT;
    if ((down(VK_LMENU) || down(VK_RMENU)) && !altgr) m |= SP_ALT;
    if (down(VK_LWIN) || down(VK_RWIN)) m |= SP_META;
    return m;
}

// ---- The pointer ----

static LPARAM inside(HWND h, LPARAM lp) {
    POINT at = {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
    ScreenToClient(h, &at);
    return MAKELPARAM(at.x, at.y);
}

static void track(HWND h, DWORD flags) {
    if (in.tracking) return;
    TRACKMOUSEEVENT t = {sizeof t, flags, h, 0};
    in.tracking = TrackMouseEvent(&t);
    in.over = true;
}

static void press(HWND h, int button, LPARAM at, bool capture) {
    in.held |= 1u << button;
    if (capture) SetCapture(h);
    tell(SP_DOWN, button, 0, at);
}

static void let_go(int button, int32_t on_maximize, LPARAM at) {
    in.held &= ~(1u << button);
    if (!in.held) ReleaseCapture();
    tell(SP_UP, button, on_maximize, at);
}

void input_loop_ended(HWND h) {
    if (!(in.held & 1u << SP_BUTTON_LEFT) || GetAsyncKeyState(VK_LBUTTON) < 0) return;
    POINT at;
    GetCursorPos(&at);
    let_go(SP_BUTTON_LEFT, 0, inside(h, MAKELPARAM(at.x, at.y)));
}

static int held_button(WPARAM wp) {
    if (wp & MK_LBUTTON) return SP_BUTTON_LEFT;
    if (wp & MK_RBUTTON) return SP_BUTTON_RIGHT;
    if (wp & MK_MBUTTON) return SP_BUTTON_MIDDLE;
    if (wp & MK_XBUTTON1) return SP_BUTTON_BACK;
    if (wp & MK_XBUTTON2) return SP_BUTTON_FORWARD;
    return -1;
}

static void wheel(HWND h, WPARAM wp, LPARAM lp, bool sideways) {
    UINT lines = 3, chars = 3;
    SystemParametersInfoW(SPI_GETWHEELSCROLLLINES, 0, &lines, 0);
    SystemParametersInfoW(SPI_GETWHEELSCROLLCHARS, 0, &chars, 0);
    LPARAM at = inside(h, lp);
    SpEvent e = {SP_WHEEL, GET_WHEEL_DELTA_WPARAM(wp), sideways, GET_X_LPARAM(at), GET_Y_LPARAM(at), mods_now(), lines, chars};
    tell_event(&e, nullptr, 0);
}

static HCURSOR cursor_now(void) {
    static HCURSOR loaded[8];
    static const LPCWSTR names[8] = {IDC_ARROW, IDC_HAND, IDC_IBEAM, IDC_CROSS, IDC_SIZEWE, IDC_SIZENS, IDC_NO, nullptr};
    int i = in.cursor;
    if (i < 0 || i > 6) return nullptr;
    if (!loaded[i]) loaded[i] = (HCURSOR)LoadImageW(nullptr, names[i], IMAGE_CURSOR, 0, 0, LR_DEFAULTSIZE | LR_SHARED);
    return loaded[i];
}

extern "C" void sp_window_cursor(int32_t kind) {
    if (kind == in.cursor) return;
    in.cursor = kind;
    // Windows asks again only when the mouse moves.
    if (in.over && sp_hwnd && IsWindowEnabled(sp_hwnd)) SetCursor(cursor_now());
}

bool pointer_message(HWND h, UINT msg, WPARAM wp, LPARAM lp, LRESULT *out) {
    *out = 0;
    switch (msg) {
    case WM_MOUSEMOVE:
        track(h, TME_LEAVE);
        tell(SP_MOVE, held_button(wp), 0, lp);
        return true;
    case WM_NCMOUSEMOVE:
        track(h, TME_LEAVE | TME_NONCLIENT);
        tell(SP_MOVE, -1, 0, inside(h, lp));
        // Windows shows its layouts for the maximize button from here.
        return false;
    case WM_MOUSELEAVE:
    case WM_NCMOUSELEAVE: {
        in.tracking = false;
        // From the inside to the maximize button is not out of the window.
        POINT at;
        GetCursorPos(&at);
        if (WindowFromPoint(at) == h) {
            LRESULT hit = SendMessageW(h, WM_NCHITTEST, 0, MAKELPARAM(at.x, at.y));
            if (hit == HTCLIENT || hit == HTMAXBUTTON) return msg == WM_MOUSELEAVE;
        }
        in.over = false;
        tell(SP_LEFT, 0, 0, 0);
        return msg == WM_MOUSELEAVE;
    }
    case WM_LBUTTONDOWN: press(h, SP_BUTTON_LEFT, lp, true); return true;
    case WM_RBUTTONDOWN: press(h, SP_BUTTON_RIGHT, lp, true); return true;
    case WM_MBUTTONDOWN: press(h, SP_BUTTON_MIDDLE, lp, true); return true;
    case WM_LBUTTONUP: let_go(SP_BUTTON_LEFT, 0, lp); return true;
    case WM_RBUTTONUP: let_go(SP_BUTTON_RIGHT, 0, lp); return true;
    case WM_MBUTTONUP: let_go(SP_BUTTON_MIDDLE, 0, lp); return true;
    case WM_XBUTTONDOWN:
        press(h, GET_XBUTTON_WPARAM(wp) == XBUTTON1 ? SP_BUTTON_BACK : SP_BUTTON_FORWARD, lp, true);
        *out = TRUE;
        return true;
    case WM_XBUTTONUP:
        let_go(GET_XBUTTON_WPARAM(wp) == XBUTTON1 ? SP_BUTTON_BACK : SP_BUTTON_FORWARD, 0, lp);
        *out = TRUE;
        return true;
    // The app draws the maximize button, so a press there is the app's, like any other.
    case WM_NCLBUTTONDOWN:
    case WM_NCLBUTTONDBLCLK:
        if (wp != HTMAXBUTTON) return false;
        press(h, SP_BUTTON_LEFT, inside(h, lp), false);
        return true;
    case WM_NCLBUTTONUP:
        if (wp != HTMAXBUTTON) return false;
        let_go(SP_BUTTON_LEFT, 1, inside(h, lp));
        return true;
    case WM_NCRBUTTONDOWN:
        if (wp != HTMAXBUTTON) return false;
        press(h, SP_BUTTON_RIGHT, inside(h, lp), false);
        return true;
    case WM_NCRBUTTONUP:
        if (wp != HTMAXBUTTON) return false;
        let_go(SP_BUTTON_RIGHT, 1, inside(h, lp));
        return true;
    case WM_MOUSEWHEEL: wheel(h, wp, lp, false); return true;
    case WM_MOUSEHWHEEL: wheel(h, wp, lp, true); return true;
    case WM_SETCURSOR: {
        int hit = LOWORD(lp);
        if (!IsWindowEnabled(h) || (hit >= HTLEFT && hit <= HTBOTTOMRIGHT)) return false;
        SetCursor(cursor_now());
        *out = TRUE;
        return true;
    }
    }
    return false;
}

// ---- The keyboard ----

// The character `key` types with only Shift held or nothing, whatever is held now. The flag keeps
// the question from using up an accent waiting for its letter.
static uint32_t char_of(UINT key, UINT scan, bool shift) {
    BYTE state[256] = {0};
    wchar_t out[8] = {0};
    if (shift) state[VK_SHIFT] = 0x80;
    int n = ToUnicode(key, scan, state, out, 8, 1 << 2);
    if (n == 0 || (n > 0 && iswcntrl(out[0]))) return 0;
    if (IS_HIGH_SURROGATE(out[0]) && IS_LOW_SURROGATE(out[1]))
        return 0x10000 + (((uint32_t)out[0] - 0xD800) << 10) + ((uint32_t)out[1] - 0xDC00);
    return out[0];
}

// Adds what WM_CHAR brought, without control characters.
static void add_char(Bytes *text, wchar_t c) {
    if (IS_HIGH_SURROGATE(c)) {
        in.high = c;
        return;
    }
    wchar_t pair[2] = {in.high, c};
    bool low = IS_LOW_SURROGATE(c);
    if (low && in.high) bytes_add_wide(text, pair, 2);
    else if (!low && c >= 32 && !(c >= 127 && c < 160)) bytes_add_wide(text, &c, 1);
    in.high = 0;
}

static void tell_text(int32_t kind, int32_t caret, const Bytes *text) {
    SpEvent e = {kind, caret};
    e.mods = mods_now();
    tell_event(&e, text->data, text->len);
}

// What the press that `m` stands for types. Windows puts it in the queue; taking it at once lets
// the app have the key and its text together.
static bool take_chars(HWND h, UINT msg, WPARAM wp, LPARAM lp, Bytes *text) {
    MSG m = {h, msg, wp, lp, (DWORD)GetMessageTime()};
    TranslateMessage(&m);
    bool any = false;
    while (PeekMessageW(&m, h, WM_CHAR, WM_DEADCHAR, PM_REMOVE)) {
        if (m.message == WM_DEADCHAR) {
            in.dead = in.field;
            if (in.field) {
                Bytes accent = {0};
                add_char(&accent, (wchar_t)m.wParam);
                tell_text(SP_COMPOSING, -1, &accent);
                free(accent.data);
            }
        } else {
            add_char(text, (wchar_t)m.wParam);
            any = true;
        }
    }
    return any;
}

static bool is_mod(WPARAM key) {
    return key == VK_SHIFT || key == VK_CONTROL || key == VK_MENU || key == VK_LMENU || key == VK_RMENU || key == VK_LWIN ||
           key == VK_RWIN || key == VK_CAPITAL;
}

static void key_event(HWND h, int32_t kind, UINT msg, WPARAM wp, LPARAM lp) {
    static Bytes text;
    text.len = 0;
    bool method = wp == VK_PROCESSKEY;
    UINT key = method ? ImmGetVirtualKey(h) : (UINT)wp;
    UINT scan = HIWORD(lp) & 0xFF;
    if (kind == SP_KEY && msg == WM_KEYDOWN) {
        MSG m = {h, msg, wp, lp, (DWORD)GetMessageTime()};
        if (in.composing) {
            TranslateMessage(&m);
            return;
        }
        bool waiting = in.dead;
        // An input method gets the key only for a field; elsewhere it is a shortcut.
        if (method && in.field) TranslateMessage(&m);
        if (!method) take_chars(h, msg, wp, lp, &text);
        if (waiting) {
            // The accent and its letter are text, not a key.
            in.dead = false;
            tell_text(SP_COMMITTED, 0, &text);
            return;
        }
    }
    SpEvent e = {kind, (int32_t)key, kind == SP_KEY && (lp & 1 << 30) != 0};
    e.mods = mods_now();
    e.u = MapVirtualKeyW(key, MAPVK_VK_TO_CHAR) & 0xFFFF;
    e.v = char_of(key, scan, true);
    tell_event(&e, text.data, text.len);
}

// ---- Input methods ----

extern "C" void sp_window_ime(int32_t on, int32_t x, int32_t y, int32_t h) {
    bool moved = in.caret.x != x || in.caret.y != y + h / 2;
    in.field = on != 0;
    in.caret = {x, y + h / 2};
    in.caret_h = h;
    if (!on) in.dead = false;
    if (!sp_hwnd || !in.composing) return;
    HIMC c = ImmGetContext(sp_hwnd);
    if (!c) return;
    if (!on) ImmNotifyIME(c, NI_COMPOSITIONSTR, CPS_CANCEL, 0);
    else if (moved) {
        CANDIDATEFORM f = {0, CFS_CANDIDATEPOS, in.caret, {0, 0, 0, 0}};
        ImmSetCandidateWindow(c, &f);
    }
    ImmReleaseContext(sp_hwnd, c);
}

static bool method_text(HIMC c, DWORD what, Bytes *out) {
    LONG n = ImmGetCompositionStringW(c, what, nullptr, 0);
    if (n < 0) return false;
    wchar_t *wide = (wchar_t *)calloc((size_t)n + 2, 1);
    if (!wide) return false;
    ImmGetCompositionStringW(c, what, wide, (DWORD)n);
    bytes_add_wide(out, wide, n / 2);
    free(wide);
    return true;
}

static bool compose(HWND h, LPARAM lp) {
    if (!in.field) return false;
    Bytes text = {0};
    if (lp == 0) {
        tell_text(SP_COMMITTED, 0, &text);
        return true;
    }
    HIMC c = ImmGetContext(h);
    bool done = false;
    if (lp & GCS_COMPSTR && method_text(c, GCS_COMPSTR, &text)) {
        int32_t caret = -1;
        if (text.len && lp & GCS_CURSORPOS) {
            // The caret counts UTF-16; the app wants bytes.
            LONG at = ImmGetCompositionStringW(c, GCS_CURSORPOS, nullptr, 0);
            wchar_t *wide = widen((const char *)text.data, text.len);
            caret = wide && at > 0 ? WideCharToMultiByte(CP_UTF8, 0, wide, at, nullptr, 0, nullptr, nullptr) : 0;
            free(wide);
        }
        tell_text(SP_COMPOSING, caret, &text);
    }
    if (lp & GCS_RESULTSTR) {
        text.len = 0;
        if (method_text(c, GCS_RESULTSTR, &text)) tell_text(SP_COMMITTED, 0, &text);
        done = true;
    }
    ImmReleaseContext(h, c);
    free(text.data);
    return done;
}

bool input_message(HWND h, UINT msg, WPARAM wp, LPARAM lp, LRESULT *out) {
    *out = 0;
    switch (msg) {
    case WM_KEYDOWN:
        if (is_mod(wp)) tell_mods();
        else if (wp == VK_PACKET) {
            MSG m = {h, msg, wp, lp, (DWORD)GetMessageTime()};
            TranslateMessage(&m);
        } else key_event(h, SP_KEY, msg, wp, lp);
        return true;
    case WM_SYSKEYDOWN:
        if (is_mod(wp)) {
            tell_mods();
            return true;
        }
        if (wp != VK_PACKET) key_event(h, SP_KEY, msg, wp, lp);
        // Windows closes on Alt+F4 and opens the window's menu on Alt+Space.
        if (wp == VK_F4 && lp & 1 << 29) return false;
        if (wp == VK_SPACE) {
            MSG m = {h, msg, wp, lp, (DWORD)GetMessageTime()};
            TranslateMessage(&m);
        }
        return true;
    case WM_KEYUP:
    case WM_SYSKEYUP:
        if (is_mod(wp)) tell_mods();
        else key_event(h, SP_KEY_UP, msg, wp, lp);
        return true;
    // Text that comes without a key: from a pen, an emoji panel, or another program.
    case WM_CHAR: {
        Bytes text = {0};
        add_char(&text, (wchar_t)wp);
        if (text.len) tell_text(SP_COMMITTED, 0, &text);
        free(text.data);
        return true;
    }
    case WM_IME_STARTCOMPOSITION: {
        if (!in.field) return false;
        in.composing = true;
        HIMC c = ImmGetContext(h);
        if (!c) return true;
        COMPOSITIONFORM f = {CFS_POINT, in.caret, {0, 0, 0, 0}};
        CANDIDATEFORM l = {0, CFS_CANDIDATEPOS, in.caret, {0, 0, 0, 0}};
        ImmSetCompositionWindow(c, &f);
        ImmSetCandidateWindow(c, &l);
        ImmReleaseContext(h, c);
        return true;
    }
    case WM_IME_COMPOSITION:
        return compose(h, lp);
    case WM_IME_ENDCOMPOSITION:
        in.composing = false;
        return false;
    }
    return false;
}
