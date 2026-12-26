// The pointer, the keyboard, and input methods on a Mac. Everything goes by GPUI's rules, most of
// which are about two things: which part of the system a key belongs to first, and what a key is
// called on a keyboard that is not American.
#include "inside_mac.h"
#include <Carbon/Carbon.h>
#include <math.h>

constexpr int REPEAT_MOVE_MS = 16;
enum { RECENT_MOST = 256, RECENT_KEPT = 64 };
enum { WHEEL_BEGINS, WHEEL_GOES_ON, WHEEL_ENDS, WHEEL_PIXELS = 2, WHEEL_LINES = 3 };

/// A key as GPUI names it.
struct Key {
    NSString *name;
    NSString *typed;  // null when it types nothing, as with command held
    uint32_t mods;
    bool function, repeat;
};

static struct {
    uint32_t mods;       // of the last event
    int32_t cursor;
    bool field;          // a text field has the keyboard
    int32_t x, y, h;     // its caret
    bool left_down, moves_window;
    bool files_over;
    // Commands come twice, and the second time is passed over.
    bool has_last;
    // While the input method has a key: what it is, should the method hand it back.
    bool lent, handed_back;
    // While text is waited for that the key types.
    bool catching, caught;
} in;
static Key last, lent, catching;
static NSEvent *press, *asked;
static NSTimer *repeat_move;
static SpEvent held_move;
// The text an input method works on, and what was typed right before: the menu of accents that opens
// when a letter is held replaces that letter, and asks for it first.
static NSString *marked;
static NSRange marked_caret;
static NSMutableString *recent;

void input_reset(void) {
    in = {};
    last = lent = catching = {};
    press = nil;
    marked = nil;
    recent = [NSMutableString new];
    [repeat_move invalidate];
    repeat_move = nil;
}

uint32_t mods_now(void) { return in.mods; }

static uint32_t mods_of(NSEventModifierFlags f) {
    return (f & NSEventModifierFlagControl ? SP_CTRL : 0) | (f & NSEventModifierFlagShift ? SP_SHIFT : 0) |
           (f & NSEventModifierFlagOption ? SP_ALT : 0) | (f & NSEventModifierFlagCommand ? SP_META : 0);
}

void mods_refresh(void) { in.mods = mods_of(NSEvent.modifierFlags); }

// ---- The pointer ----

static SpEvent at_pointer(NSEvent *e, int32_t kind, int32_t a, int32_t b) {
    SpEvent out = {kind, a, b};
    put_place(&out, e.locationInWindow);
    in.mods = out.mods = mods_of(e.modifierFlags);
    return out;
}

/// Buttons past the fifth are nobody's.
static int32_t button_of(NSEvent *e) { return e.buttonNumber <= SP_BUTTON_FORWARD ? (int32_t)e.buttonNumber : -1; }

static void put_cursor(void) {
    if (!sp_window) return;
    NSCursor *c = nil;
    switch (in.cursor) {
    case 1: c = NSCursor.pointingHandCursor; break;
    case 2: c = NSCursor.IBeamCursor; break;
    case 3: c = NSCursor.crosshairCursor; break;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    case 4: c = NSCursor.resizeLeftRightCursor; break;
    case 5: c = NSCursor.resizeUpDownCursor; break;
#pragma clang diagnostic pop
    case 6: c = NSCursor.operationNotAllowedCursor; break;
    case 7: [NSCursor setHiddenUntilMouseMoves:YES]; return;
    case 8: c = NSCursor.openHandCursor; break;
    case 9: c = NSCursor.closedHandCursor; break;
    default: c = NSCursor.arrowCursor; break;
    }
    if (c != NSCursor.currentCursor) [c set];
}

extern "C" void sp_window_cursor(int32_t kind) {
    if (kind == in.cursor) return;
    in.cursor = kind;
    @autoreleasepool { put_cursor(); }
}

static void stop_repeating(void) {
    [repeat_move invalidate];
    repeat_move = nil;
}

/// A press that is held keeps saying where it is, so that a list goes on scrolling under it.
static void repeat_from(const SpEvent *e) {
    if (in.files_over) return;
    held_move = *e;
    NSDate *next = [NSDate dateWithTimeIntervalSinceNow:REPEAT_MOVE_MS / 1000.0];
    if (repeat_move) {
        repeat_move.fireDate = next;
        return;
    }
    repeat_move = [NSTimer timerWithTimeInterval:REPEAT_MOVE_MS / 1000.0 repeats:YES block:^(NSTimer *) {
        if (window_open()) tell_event(&held_move, nullptr, 0);
    }];
    repeat_move.fireDate = next;
    [NSRunLoop.mainRunLoop addTimer:repeat_move forMode:NSRunLoopCommonModes];
}

NSEvent *input_press(void) { return press && (NSEvent.pressedMouseButtons & 1) ? press : nil; }

void input_moves_window(void) {
    in.moves_window = true;
    stop_repeating();
}

static void forget_recent(void) { recent.string = @""; }

static void mouse_down(SpView *v, NSEvent *e) {
    int32_t button = button_of(e);
    if (button < 0) return;
    SpEvent out = at_pointer(e, SP_DOWN, button, 0);
    out.u = (uint32_t)e.clickCount;
    if (button == SP_BUTTON_LEFT) {
        if (out.mods & SP_CTRL) {
            // Control makes a left click a right one.
            out.a = SP_BUTTON_RIGHT;
            out.mods &= ~(uint32_t)SP_CTRL;
            out.u = 1;
        } else {
            press = e;
            in.left_down = true;
            in.moves_window = false;
        }
    }
    forget_recent();
    [v.inputContext handleEvent:e];
    tell_event(&out, nullptr, 0);
}

static void mouse_up(NSEvent *e) {
    int32_t button = button_of(e);
    if (button < 0) return;
    SpEvent out = at_pointer(e, SP_UP, button, 0);
    out.u = (uint32_t)e.clickCount;
    stop_repeating();
    if (button == SP_BUTTON_LEFT) {
        press = nil;
        in.left_down = in.moves_window = false;
        if (out.mods & SP_CTRL) {
            out.a = SP_BUTTON_RIGHT;
            out.mods &= ~(uint32_t)SP_CTRL;
            out.u = 1;
        }
    }
    tell_event(&out, nullptr, 0);
}

/// The system kept the end of the press that moved the window.
static void end_window_move(NSEvent *e) {
    if (!in.moves_window) return;
    in.moves_window = false;
    if (!in.left_down) return;
    in.left_down = false;
    press = nil;
    SpEvent up = at_pointer(e, SP_UP, SP_BUTTON_LEFT, 0);
    up.u = 1;
    tell_event(&up, nullptr, 0);
}

static uint32_t bits_of(CGFloat v) {
    float f = (float)v;
    uint32_t out;
    memcpy(&out, &f, sizeof out);
    return out;
}

@interface SpView (Keys)
- (void)take:(NSEvent *)e asCommand:(BOOL)command;
@end

@implementation SpView
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
// Only the app's own strips move the window: AppKit would do it from every place near the top.
- (BOOL)mouseDownCanMoveWindow { return NO; }

- (void)mouseDown:(NSEvent *)e { mouse_down(self, e); }
- (void)rightMouseDown:(NSEvent *)e { mouse_down(self, e); }
- (void)otherMouseDown:(NSEvent *)e { mouse_down(self, e); }
- (void)mouseUp:(NSEvent *)e { mouse_up(e); }
- (void)rightMouseUp:(NSEvent *)e { mouse_up(e); }
- (void)otherMouseUp:(NSEvent *)e { mouse_up(e); }

- (void)mouseMoved:(NSEvent *)e {
    end_window_move(e);
    SpEvent out = at_pointer(e, SP_MOVE, -1, 0);
    tell_event(&out, nullptr, 0);
    put_cursor();
}

- (void)mouseDragged:(NSEvent *)e {
    SpEvent out = at_pointer(e, SP_MOVE, SP_BUTTON_LEFT, 0);
    tell_event(&out, nullptr, 0);
    repeat_from(&out);
    put_cursor();
}

- (void)mouseExited:(NSEvent *)e {
    SpEvent out = at_pointer(e, SP_LEFT, 0, 0);
    tell_event(&out, nullptr, 0);
}

// Some mice say their back and forward buttons this way.
- (void)swipeWithEvent:(NSEvent *)e {
    if (e.phase != NSEventPhaseEnded || e.deltaX == 0) return;
    SpEvent out = at_pointer(e, SP_DOWN, e.deltaX > 0 ? SP_BUTTON_BACK : SP_BUTTON_FORWARD, 0);
    out.u = 1;
    tell_event(&out, nullptr, 0);
}

- (void)scrollWheel:(NSEvent *)e {
    NSEventPhase p = e.phase;
    // What rolls on after the fingers left has no phase here, and goes on like the rest.
    int32_t phase = p == NSEventPhaseMayBegin || p == NSEventPhaseBegan ? WHEEL_BEGINS
                    : p == NSEventPhaseEnded                            ? WHEEL_ENDS
                                                                        : WHEEL_GOES_ON;
    SpEvent out = at_pointer(e, SP_WHEEL, phase, e.hasPreciseScrollingDeltas ? WHEEL_PIXELS : WHEEL_LINES);
    out.u = bits_of(e.scrollingDeltaX);
    out.v = bits_of(e.scrollingDeltaY);
    tell_event(&out, nullptr, 0);
}

- (void)flagsChanged:(NSEvent *)e {
    uint32_t before = in.mods;
    SpEvent out = at_pointer(e, SP_MODS, 0, 0);
    if (out.mods != before) tell_event(&out, nullptr, 0);
}

- (BOOL)performKeyEquivalent:(NSEvent *)e {
    // Nobody having taken it, AppKit asks again with other spellings of the same press: + for =.
    NSEvent *now = NSApp.currentEvent;
    bool again = now && now == asked;
    asked = now;
    if (e.type == NSEventTypeKeyDown && !again) [self take:e asCommand:YES];
    // The app has not answered yet, so this never says that it took the key. AppKit then sends it
    // again as an ordinary one, which `take` passes over.
    return NO;
}

- (void)keyDown:(NSEvent *)e { [self take:e asCommand:NO]; }
@end

// ---- Keys ----

/// What a key types with these modifiers (1 command, 2 shift, 8 option) on the keyboard in use.
static NSString *typed_with(uint16_t code, uint32_t mods) {
    enum { SPACE = 49, MOST = 4 };
    TISInputSourceRef keyboard = TISCopyCurrentKeyboardLayoutInputSource();
    if (!keyboard) return @"";
    CFDataRef layout = (CFDataRef)TISGetInputSourceProperty(keyboard, kTISPropertyUnicodeKeyLayoutData);
    UniChar out[MOST] = {};
    UniCharCount count = 0;
    if (layout) {
        const UCKeyboardLayout *keys = (const UCKeyboardLayout *)CFDataGetBytePtr(layout);
        UInt32 dead = 0, kind = LMGetKbdType();
        UCKeyTranslate(keys, code, kUCKeyActionDown, mods, kind, 0, &dead, MOST, &count, out);
        // An accent that waits for its letter is itself with a space.
        if (dead) UCKeyTranslate(keys, SPACE, kUCKeyActionDown, mods, kind, 0, &dead, MOST, &count, out);
    }
    CFRelease(keyboard);
    return [NSString stringWithCharacters:out length:count <= MOST ? count : MOST];
}

static bool is_ascii(NSString *s) { return [s canBeConvertedToEncoding:NSASCIIStringEncoding]; }

static bool is_lower_ascii(NSString *s) {
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c < 'a' || c > 'z') return false;
    }
    return true;
}

/// Only the 26 letters, as Rust's `to_ascii_uppercase`.
static NSString *upper_ascii(NSString *s) {
    NSMutableString *out = [s mutableCopy];
    for (NSUInteger i = 0; i < out.length; i++) {
        unichar c = [out characterAtIndex:i];
        if (c < 'a' || c > 'z') continue;
        [out replaceCharactersInRange:NSMakeRange(i, 1) withString:[NSString stringWithFormat:@"%c", c - 'a' + 'A']];
    }
    return out;
}

/// The keys whose name does not depend on the keyboard, or null.
static NSString *fixed_name(unichar c, NSString **typed) {
    if (c >= NSF1FunctionKey && c <= NSF35FunctionKey) return [NSString stringWithFormat:@"f%d", c - NSF1FunctionKey + 1];
    switch (c) {
    case ' ': *typed = @" "; return @"space";
    case '\t': *typed = @"\t"; return @"tab";
    case 0x0d: case 0x03: *typed = @"\n"; return @"enter";
    case 0x7f: return @"backspace";
    case 0x1b: return @"escape";
    case 0x19: return @"tab";
    case NSUpArrowFunctionKey: return @"up";
    case NSDownArrowFunctionKey: return @"down";
    case NSLeftArrowFunctionKey: return @"left";
    case NSRightArrowFunctionKey: return @"right";
    case NSPageUpFunctionKey: return @"pageup";
    case NSPageDownFunctionKey: return @"pagedown";
    case NSHomeFunctionKey: return @"home";
    case NSEndFunctionKey: return @"end";
    case NSDeleteFunctionKey: return @"delete";
    case NSHelpFunctionKey: return @"insert";
    }
    return nil;
}

static Key read_key(NSEvent *e) {
    Key k = {};
    NSString *plain = e.charactersIgnoringModifiers;
    unichar first = plain.length ? [plain characterAtIndex:0] : 0;
    k.mods = in.mods = mods_of(e.modifierFlags);
    k.repeat = e.type == NSEventTypeKeyDown && e.ARepeat;
    bool shift = (k.mods & SP_SHIFT) != 0, command = (k.mods & SP_META) != 0;
    // AppKit says "function" for the arrows and such by themselves.
    bool named = plain.length && first >= NSUpArrowFunctionKey && first <= NSModeSwitchFunctionKey;
    k.function = (e.modifierFlags & NSEventModifierFlagFunction) != 0 && !named;
    NSString *typed = nil;
    k.name = plain.length ? fixed_name(first, &typed) : nil;
    k.typed = typed;
    if (k.name) return k;

    enum { NONE = 0, COMMAND = 1, SHIFT = 2, OPTION = 8 };
    uint16_t code = e.keyCode;
    NSString *alone = typed_with(code, NONE), *shifted = typed_with(code, SHIFT);
    // Keyboards of other scripts have Latin letters for commands.
    bool commands = command || (!is_ascii(typed_with(0, NONE)) && is_ascii(typed_with(0, COMMAND)));
    if (commands) {
        NSString *with = typed_with(code, COMMAND), *both = typed_with(code, COMMAND | SHIFT);
        if (![both isEqualToString:with]) shifted = both;
        else if (![upper_ascii(with) isEqualToString:with]) shifted = upper_ascii(with);
        alone = with;
    }
    if (!(k.mods & SP_CTRL) && !command && !k.function) {
        k.typed = typed_with(code, (shift ? SHIFT : NONE) | (k.mods & SP_ALT ? OPTION : NONE));
    }
    if (shift && !is_lower_ascii(alone)) {
        // Shift is part of the name: "!" and not shift and "1".
        k.mods &= ~(uint32_t)SP_SHIFT;
        k.name = shifted;
    } else {
        k.name = alone;
    }
    return k;
}

static bool same(NSString *a, NSString *b) { return a == b || [a isEqualToString:b]; }

static void tell_key(int32_t kind, const Key *k, NSString *typed) {
    static Bytes text;
    text.len = 0;
    // No command has the fn key in it, so its name must not be one that a command has.
    if (k->function) bytes_add(&text, "fn-", 3);
    bytes_add_string(&text, k->name);
    bytes_add(&text, "", 1);
    if (typed) bytes_add_string(&text, typed);
    SpEvent e = {kind, 0, k->repeat};
    e.mods = k->mods;
    tell_event(&e, text.data, text.len);
}

@implementation SpView (Keys)
- (void)take:(NSEvent *)e asCommand:(BOOL)command {
    Key k = read_key(e);
    if (command) {
        last = k;
        in.has_last = true;
    } else if (in.has_last) {
        in.has_last = false;
        if (same(last.name, k.name) && same(last.typed, k.typed) && last.mods == k.mods &&
            last.function == k.function && last.repeat == k.repeat) return;
    }
    bool control = (k.mods & SP_CTRL) != 0;
    if (!in.field) {
        tell_key(SP_KEY, &k, k.typed);
        return;
    }
    if (marked || (!k.typed && !control && !k.function)) {
        // The input method first: it may be composing, or show a menu that arrows move in. What it does
        // not want comes back through doCommandBySelector.
        lent = k;
        in.lent = true;
        in.handed_back = false;
        BOOL taken = [self.inputContext handleEvent:e];
        in.lent = false;
        if (in.handed_back || taken) return;
        forget_recent();
        tell_key(SP_KEY, &k, nil);
        return;
    }
    if (command || control) {
        forget_recent();
        tell_key(SP_KEY, &k, nil);
        return;
    }
    // GPUI asks its key bindings first and the input method for text only when none took the key. The
    // app answers later here, so it gets the key and its text in one, and uses the one it wants.
    catching = k;
    in.catching = true;
    in.caught = false;
    [self.inputContext handleEvent:e];
    if (!in.caught) tell_key(SP_KEY, &k, nil);
    in.catching = false;
}

- (void)keyUp:(NSEvent *)e {
    Key k = read_key(e);
    tell_key(SP_KEY_UP, &k, nil);
}
@end

// ---- Input methods ----

/// The key that text is waited for, now that it is known what the key does.
static void tell_caught(NSString *typed) {
    if (!in.catching || in.caught) return;
    in.caught = true;
    tell_key(SP_KEY, &catching, typed);
}

static NSString *plain_text(id text) {
    if ([text isKindOfClass:NSAttributedString.class]) return ((NSAttributedString *)text).string;
    return [text isKindOfClass:NSString.class] ? text : @"";
}

/// Takes back what was typed right before, for text that stands in its place.
static void take_back(NSRange r) {
    if (marked || r.location == NSNotFound || !r.length || NSMaxRange(r) != recent.length) return;
    __block NSUInteger count = 0;
    [recent enumerateSubstringsInRange:r options:NSStringEnumerationByComposedCharacterSequences
                            usingBlock:^(NSString *, NSRange, NSRange, BOOL *) { count++; }];
    Key back = {};
    back.name = @"backspace";
    while (count--) tell_key(SP_KEY, &back, nil);
    [recent deleteCharactersInRange:r];
}

static void tell_text(int32_t kind, NSString *text, int32_t caret) {
    static Bytes out;
    out.len = 0;
    bytes_add_string(&out, text);
    SpEvent e = {kind, caret};
    e.mods = in.mods;
    tell_event(&e, out.data, out.len);
}

static void remember(NSString *text) {
    [recent appendString:text];
    if (recent.length > RECENT_MOST) [recent deleteCharactersInRange:NSMakeRange(0, recent.length - RECENT_KEPT)];
}

@implementation SpView (InputMethods)
- (void)insertText:(id)text replacementRange:(NSRange)range {
    if (!in.field) return;
    NSString *s = plain_text(text);
    take_back(range);
    marked = nil;
    remember(s);
    if (in.catching && !in.caught) tell_caught(s);
    else tell_text(SP_COMMITTED, s, 0);
}

- (void)setMarkedText:(id)text selectedRange:(NSRange)selected replacementRange:(NSRange)range {
    if (!in.field) return;
    NSString *s = plain_text(text);
    tell_caught(nil);
    take_back(range);
    marked = s.length ? s : nil;
    int32_t caret = -1;
    if (selected.location != NSNotFound) {
        NSUInteger end = MIN(NSMaxRange(selected), s.length);
        marked_caret = NSMakeRange(MIN(selected.location, end), end - MIN(selected.location, end));
        caret = (int32_t)[[s substringToIndex:end] lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    } else {
        marked_caret = NSMakeRange(s.length, 0);
    }
    tell_text(SP_COMPOSING, s, caret);
}

- (void)unmarkText {
    if (!marked) return;
    NSString *s = marked;
    marked = nil;
    remember(s);
    tell_text(SP_COMMITTED, s, 0);
}

- (BOOL)hasMarkedText { return marked != nil; }

- (NSRange)markedRange {
    return marked ? NSMakeRange(recent.length, marked.length) : NSMakeRange(NSNotFound, 0);
}

- (NSRange)selectedRange {
    if (!in.field) return NSMakeRange(NSNotFound, 0);
    return marked ? NSMakeRange(recent.length + marked_caret.location, marked_caret.length) : NSMakeRange(recent.length, 0);
}

- (NSArray<NSAttributedStringKey> *)validAttributesForMarkedText { return @[]; }

- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)range actualRange:(NSRangePointer)actual {
    if (!in.field || range.location == NSNotFound || !range.length) return nil;
    NSString *all = marked ? [recent stringByAppendingString:marked] : recent;
    if (range.location >= all.length) return nil;
    NSRange held = NSMakeRange(range.location, MIN(range.length, all.length - range.location));
    if (actual && !NSEqualRanges(held, range)) *actual = held;
    return [[NSAttributedString alloc] initWithString:[all substringWithRange:held]];
}

- (NSUInteger)characterIndexForPoint:(NSPoint)point { return NSNotFound; }

- (NSRect)firstRectForCharacterRange:(NSRange)range actualRange:(NSRangePointer)actual {
    if (!in.field || !sp_window) return NSZeroRect;
    int32_t wide, tall;
    float s;
    window_size(&wide, &tall, &s);
    NSRect f = sp_window.frame;
    return NSMakeRect(f.origin.x + in.x / s, f.origin.y + f.size.height - (in.y + in.h) / s, 1, in.h / s);
}

- (void)doCommandBySelector:(SEL)command {
    // Which one does not matter: the app has commands of its own for the key.
    if (!in.lent) return;
    in.lent = false;
    in.handed_back = true;
    forget_recent();
    tell_key(SP_KEY, &lent, nil);
}
@end

extern "C" void sp_window_ime(int32_t on, int32_t x, int32_t y, int32_t h) {
    bool moved = on && (x != in.x || y != in.y || h != in.h);
    bool left = in.field && !on;
    in.field = on != 0;
    in.x = x;
    in.y = y;
    in.h = h;
    if (!sp_view) return;
    @autoreleasepool {
        if (left) {
            if (marked) [sp_view.inputContext discardMarkedText];
            marked = nil;
            forget_recent();
        }
        if (moved) window_soon(^{ [NSTextInputContext.currentInputContext invalidateCharacterCoordinates]; });
    }
}

void input_files_over(bool over) {
    in.files_over = over;
    if (over) stop_repeating();
}

// ---- For checks ----

static NSString *name_of_code(uint64_t code, NSString **typed) {
    if ((code >= 'A' && code <= 'Z') || (code >= '0' && code <= '9')) {
        return *typed = [NSString stringWithFormat:@"%c", (char)(code >= 'A' ? code + 32 : code)];
    }
    switch (code) {
    case 0x08: return @"backspace";
    case 0x09: return @"tab";
    case 0x0d: return @"enter";
    case 0x1b: return @"escape";
    case 0x20: *typed = @" "; return @"space";
    case 0x23: return @"end";
    case 0x24: return @"home";
    case 0x25: return @"left";
    case 0x26: return @"up";
    case 0x27: return @"right";
    case 0x28: return @"down";
    case 0x2e: return @"delete";
    }
    return nil;
}

/// The few messages of Windows that checks post, said as this window would.
extern "C" void sp_window_post(uint32_t message, uint64_t a, int64_t b) {
    if (!window_open()) return;
    @autoreleasepool {
        SpEvent e = {};
        e.x = (int16_t)(b & 0xffff);
        e.y = (int16_t)((b >> 16) & 0xffff);
        e.a = -1;
        switch (message) {
        case 0x100: case 0x101: {
            Key k = {};
            NSString *typed = nil;
            k.name = name_of_code(a, &typed);
            k.repeat = message == 0x100 && (b & (1 << 30)) != 0;
            if (k.name) tell_key(message == 0x100 ? SP_KEY : SP_KEY_UP, &k, typed);
            return;
        }
        case 0x102: {
            unichar c = (unichar)a;
            tell_text(SP_COMMITTED, [NSString stringWithCharacters:&c length:1], 0);
            return;
        }
        case 0x200:
            e.kind = SP_MOVE;
            if (a & 1) e.a = SP_BUTTON_LEFT;
            else if (a & 2) e.a = SP_BUTTON_RIGHT;
            else if (a & 16) e.a = SP_BUTTON_MIDDLE;
            break;
        case 0x201: e.kind = SP_DOWN; e.a = SP_BUTTON_LEFT; break;
        case 0x202: e.kind = SP_UP; e.a = SP_BUTTON_LEFT; break;
        case 0x204: e.kind = SP_DOWN; e.a = SP_BUTTON_RIGHT; break;
        case 0x205: e.kind = SP_UP; e.a = SP_BUTTON_RIGHT; break;
        case 0x20b: e.kind = SP_DOWN; e.a = (a >> 16) == 1 ? SP_BUTTON_BACK : SP_BUTTON_FORWARD; break;
        case 0x20c: e.kind = SP_UP; e.a = (a >> 16) == 1 ? SP_BUTTON_BACK : SP_BUTTON_FORWARD; break;
        case 0x20a:
            // Windows' three lines a notch.
            e.kind = SP_WHEEL;
            e.a = WHEEL_GOES_ON;
            e.b = WHEEL_LINES;
            e.v = bits_of((int16_t)((a >> 16) & 0xffff) / 120.0 * 3.0);
            break;
        case 0x10: e.kind = SP_CLOSE; break;
        default: return;
        }
        tell_event(&e, nullptr, 0);
    }
}
