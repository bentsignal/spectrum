// Files dragged in, file dialogs, the clipboard, and opening things in other programs, on a Mac.
#include "inside_mac.h"

static void add_path(Bytes *b, NSString *path) {
    const char *utf8 = path.fileSystemRepresentation;
    if (utf8) bytes_add(b, utf8, strlen(utf8) + 1);
}

// ---- Files dragged in ----

static NSString *const FILES = @"NSFilenamesPboardType";

static int32_t dragged;

static NSArray *paths_of(id<NSDraggingInfo> info) {
    id names = [info.draggingPasteboard propertyListForType:FILES];
    return [names isKindOfClass:NSArray.class] ? names : nil;
}

static NSDragOperation over(id<NSDraggingInfo> info) {
    if (!dragged) return NSDragOperationNone;
    tell(SP_FILES_OVER, dragged, 0, info.draggingLocation);
    return NSDragOperationCopy;
}

static void no_files(void) {
    dragged = 0;
    input_files_over(false);
}

@implementation SpWindow (Dragging)
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)info {
    dragged = (int32_t)paths_of(info).count;
    input_files_over(dragged > 0);
    return over(info);
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)info { return over(info); }

- (void)draggingExited:(id<NSDraggingInfo>)info {
    if (dragged) tell(SP_FILES_GONE, 0, 0, NSZeroPoint);
    no_files();
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)info {
    static Bytes paths;
    paths.len = 0;
    int32_t count = 0;
    for (id one in paths_of(info)) {
        if (![one isKindOfClass:NSString.class]) continue;
        add_path(&paths, one);
        count++;
    }
    if (count) {
        SpEvent e = {SP_DROPPED, count};
        put_place(&e, info.draggingLocation);
        e.mods = mods_now();
        tell_event(&e, paths.data, paths.len);
    } else if (dragged) {
        tell(SP_FILES_GONE, 0, 0, NSZeroPoint);
    }
    no_files();
    return count > 0;
}

- (void)concludeDragOperation:(id<NSDraggingInfo>)info { no_files(); }
@end

// ---- Files the system opens with the app ----

void shell_opened(NSArray<NSURL *> *urls) {
    static Bytes paths;
    paths.len = 0;
    for (NSURL *u in urls) {
        if (u.fileURL) add_path(&paths, u.path);
    }
    if (!paths.len) return;
    SpEvent e = {SP_OPENED};
    tell_event(&e, paths.data, paths.len);
    sp_window_wake();
}

// ---- File dialogs ----

static bool asking;

static void answer(NSArray<NSURL *> *urls) {
    static Bytes paths;
    paths.len = 0;
    for (NSURL *u in urls) {
        if (u.fileURL) add_path(&paths, u.path);
    }
    asking = false;
    if (!window_open()) return;
    // The keyboard goes back to the window once the dialog is gone. AppKit does not always see to it.
    window_soon(^{
        if (window_open() && NSApp.active && !NSApp.keyWindow) [sp_window makeKeyWindow];
    });
    SpEvent e = {SP_PICKED};
    tell_event(&e, paths.data, paths.len);
    // The answer may come outside of any event.
    sp_window_wake();
}

static void ask_open(int32_t what, bool many, NSString *prompt) {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseDirectories = what == SP_PICK_FOLDERS || what == SP_PICK_BOTH;
    panel.canChooseFiles = what == SP_PICK_FILES || what == SP_PICK_BOTH;
    panel.allowsMultipleSelection = many;
    panel.canCreateDirectories = YES;
    panel.resolvesAliases = NO;
    if (prompt.length) panel.prompt = prompt;
    [panel beginWithCompletionHandler:^(NSModalResponse r) { answer(r == NSModalResponseOK ? panel.URLs : @[]); }];
}

/// macOS 15 can add part of an ending again: "a.png" becomes "a.png.p".
static NSURL *without_echo(NSURL *u) {
    NSString *name = u.lastPathComponent;
    NSArray<NSString *> *parts = [name componentsSeparatedByString:@"."];
    if (!u.fileURL || parts.count != 3 || (parts[2].length && ![parts[1] hasPrefix:parts[2]])) return u;
    NSString *kept = [NSString stringWithFormat:@"%@.%@", parts[0], parts[1]];
    return [u.URLByDeletingLastPathComponent URLByAppendingPathComponent:kept isDirectory:NO];
}

static void ask_save(NSString *folder, NSString *name) {
    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.directoryURL = [NSURL fileURLWithPath:folder isDirectory:YES];
    if (name.length) panel.nameFieldStringValue = name;
    [panel beginWithCompletionHandler:^(NSModalResponse r) {
        NSURL *u = r == NSModalResponseOK ? panel.URL : nil;
        answer(u ? @[without_echo(u)] : @[]);
    }];
}

extern "C" int32_t sp_window_pick(int32_t what, int32_t many, const char *prompt, size_t prompt_len, const char *folder,
                                  size_t folder_len, const char *name, size_t name_len) {
    if (asking || !sp_window) return 0;
    asking = true;
    @autoreleasepool {
        NSString *button = string_of(prompt, prompt_len), *start = string_of(folder, folder_len);
        NSString *called = string_of(name, name_len);
        // The dialog opens on AppKit's side, once the app waits again.
        window_soon(^{
            if (what == SP_PICK_SAVE) ask_save(start, called);
            else ask_open(what, many != 0, button);
        });
    }
    return 1;
}

// ---- The clipboard ----

extern "C" int32_t sp_window_clipboard(void) {
    sp_text_out.len = 0;
    @autoreleasepool {
        NSPasteboard *board = NSPasteboard.generalPasteboard;
        if (![board.types containsObject:NSPasteboardTypeString]) return -1;
        NSData *data = [board dataForType:NSPasteboardTypeString];
        if (!data) return -1;
        if (data.length) bytes_add(&sp_text_out, data.bytes, data.length);
        return (int32_t)sp_text_out.len;
    }
}

extern "C" int32_t sp_window_set_clipboard(const char *text, size_t len) {
    @autoreleasepool {
        NSPasteboard *board = NSPasteboard.generalPasteboard;
        [board clearContents];
        return [board setData:[NSData dataWithBytes:text length:len] forType:NSPasteboardTypeString];
    }
}

extern "C" int32_t sp_window_steady_bars(void) {
    return [NSScroller preferredScrollerStyle] == NSScrollerStyleOverlay ? 0 : 1;
}

// ---- Other programs ----

extern "C" void sp_window_open_url(const char *url, size_t len) {
    @autoreleasepool {
        NSURL *u = [NSURL URLWithString:string_of(url, len)];
        if (u) [NSWorkspace.sharedWorkspace openURL:u];
    }
}

extern "C" void sp_window_reveal(const char *path, size_t len) {
    @autoreleasepool {
        NSString *file = string_of(path, len);
        // Finder can take seconds to answer when it has to start first.
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            [NSWorkspace.sharedWorkspace selectFile:file inFileViewerRootedAtPath:@""];
        });
    }
}
