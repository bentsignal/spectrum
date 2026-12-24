// Files dragged in, file dialogs, the clipboard, and opening things in other programs.
#include "inside_win.h"
#include <objbase.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>

static void add_path(Bytes *b, const wchar_t *path) {
    bytes_add_wide(b, path, (int)wcslen(path));
    bytes_add(b, "", 1);
}

// ---- Files dragged in ----

static FORMATETC FILES = {CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};

struct DropTarget final : IDropTarget {
    HWND h = nullptr;
    IDropTargetHelper *helper = nullptr;  // draws the picture of what is dragged
    int32_t files = 0;

    // One lives as long as the program, so nobody's count matters.
    STDMETHODIMP QueryInterface(REFIID id, void **out) override {
        if (id == __uuidof(IUnknown) || id == __uuidof(IDropTarget)) {
            *out = this;
            return S_OK;
        }
        *out = nullptr;
        return E_NOINTERFACE;
    }
    STDMETHODIMP_(ULONG) AddRef() override { return 1; }
    STDMETHODIMP_(ULONG) Release() override { return 1; }

    void say(int32_t kind, POINTL at, const Bytes *paths) {
        POINT p = {at.x, at.y};
        ScreenToClient(h, &p);
        SpEvent e = {kind, files, 0, p.x, p.y, mods_now()};
        tell_event(&e, paths ? paths->data : nullptr, paths ? paths->len : 0);
    }

    static int32_t read(IDataObject *data, Bytes *paths) {
        STGMEDIUM got = {};
        if (data->GetData(&FILES, &got) != S_OK) return 0;
        HDROP drop = (HDROP)got.hGlobal;
        UINT n = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
        for (UINT i = 0; paths && i < n; i++) {
            UINT len = DragQueryFileW(drop, i, nullptr, 0) + 1;
            wchar_t *path = (wchar_t *)calloc(len, sizeof *path);
            if (path && DragQueryFileW(drop, i, path, len)) add_path(paths, path);
            free(path);
        }
        ReleaseStgMedium(&got);
        return (int32_t)n;
    }

    STDMETHODIMP DragEnter(IDataObject *data, DWORD, POINTL at, DWORD *effect) override {
        files = data->QueryGetData(&FILES) == S_OK ? read(data, nullptr) : 0;
        *effect = files ? DROPEFFECT_COPY : DROPEFFECT_NONE;
        if (files) say(SP_FILES_OVER, at, nullptr);
        POINT p = {at.x, at.y};
        if (helper) helper->DragEnter(h, data, &p, *effect);
        return S_OK;
    }
    STDMETHODIMP DragOver(DWORD, POINTL at, DWORD *effect) override {
        *effect = files ? DROPEFFECT_COPY : DROPEFFECT_NONE;
        POINT p = {at.x, at.y};
        if (helper) helper->DragOver(&p, *effect);
        if (files) say(SP_FILES_OVER, at, nullptr);
        return S_OK;
    }
    STDMETHODIMP DragLeave() override {
        if (helper) helper->DragLeave();
        if (files) tell(SP_FILES_GONE, 0, 0, 0);
        files = 0;
        return S_OK;
    }
    STDMETHODIMP Drop(IDataObject *data, DWORD, POINTL at, DWORD *effect) override {
        Bytes paths = {};
        files = read(data, &paths);
        *effect = files ? DROPEFFECT_COPY : DROPEFFECT_NONE;
        POINT p = {at.x, at.y};
        if (helper) helper->Drop(data, &p, *effect);
        if (files) say(SP_DROPPED, at, &paths);
        else tell(SP_FILES_GONE, 0, 0, 0);
        free(paths.data);
        files = 0;
        return S_OK;
    }
};

static DropTarget target;

void shell_open(HWND h) {
    DropTarget *d = &target;
    if (FAILED(OleInitialize(nullptr))) return;
    d->h = h;
    if (!d->helper) CoCreateInstance(CLSID_DragDropHelper, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&d->helper));
    RegisterDragDrop(h, d);
}

void shell_close(HWND h) {
    RevokeDragDrop(h);
    OleUninitialize();
}

// ---- File dialogs ----

static struct {
    HANDLE thread;
    int32_t what, many;
    wchar_t *prompt, *folder, *name;
    Bytes paths;
} dialog;

static void add_item(Bytes *to, IShellItem *item) {
    wchar_t *path = nullptr;
    if (item && SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &path))) add_path(to, path);
    CoTaskMemFree(path);
}

static void ask_open(void) {
    IFileOpenDialog *d = nullptr;
    if (FAILED(CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&d)))) return;
    FILEOPENDIALOGOPTIONS how = FOS_FILEMUSTEXIST | (dialog.many ? FOS_ALLOWMULTISELECT : 0) |
                                (dialog.what == SP_PICK_FOLDERS ? FOS_PICKFOLDERS : 0);
    d->SetOptions(how);
    if (*dialog.prompt) d->SetOkButtonLabel(dialog.prompt);
    IShellItemArray *all = nullptr;
    DWORD n = 0;
    if (SUCCEEDED(d->Show(sp_hwnd)) && SUCCEEDED(d->GetResults(&all))) all->GetCount(&n);
    for (DWORD i = 0; i < n; i++) {
        IShellItem *item = nullptr;
        all->GetItemAt(i, &item);
        add_item(&dialog.paths, item);
        release(item);
    }
    release(all);
    release(d);
}

static void ask_save(void) {
    IFileSaveDialog *d = nullptr;
    if (FAILED(CoCreateInstance(CLSID_FileSaveDialog, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&d)))) return;
    IShellItem *folder = nullptr;
    if (*dialog.folder && SUCCEEDED(SHCreateItemFromParsingName(dialog.folder, nullptr, IID_PPV_ARGS(&folder)))) d->SetFolder(folder);
    release(folder);
    if (*dialog.name) d->SetFileName(dialog.name);
    COMDLG_FILTERSPEC every = {L"All files", L"*.*"};
    d->SetFileTypes(1, &every);
    IShellItem *item = nullptr;
    if (SUCCEEDED(d->Show(sp_hwnd)) && SUCCEEDED(d->GetResult(&item))) add_item(&dialog.paths, item);
    release(item);
    release(d);
}

static DWORD WINAPI ask(void *) {
    // A dialog needs a thread of its own kind, and on its own it cannot hold up the window.
    if (FAILED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE))) return 0;
    if (dialog.what == SP_PICK_SAVE) ask_save();
    else ask_open();
    CoUninitialize();
    sp_window_wake();
    return 0;
}

extern "C" int32_t sp_window_pick(int32_t what, int32_t many, const char *prompt, size_t prompt_len, const char *folder,
                                  size_t folder_len, const char *name, size_t name_len) {
    if (dialog.thread || !sp_hwnd) return 0;
    dialog.what = what;
    dialog.many = many;
    dialog.prompt = widen(prompt, prompt_len);
    dialog.folder = widen(folder, folder_len);
    dialog.name = widen(name, name_len);
    dialog.paths.len = 0;
    for (wchar_t *c = dialog.folder; c && *c; c++) {
        if (*c == '/') *c = '\\';
    }
    dialog.thread = CreateThread(nullptr, 0, ask, nullptr, 0, nullptr);
    return dialog.thread != nullptr;
}

void shell_poll(void) {
    if (!dialog.thread || WaitForSingleObject(dialog.thread, 0) != WAIT_OBJECT_0) return;
    CloseHandle(dialog.thread);
    dialog.thread = nullptr;
    free(dialog.prompt);
    free(dialog.folder);
    free(dialog.name);
    SpEvent e = {SP_PICKED};
    tell_event(&e, dialog.paths.data, dialog.paths.len);
}

// ---- The clipboard ----

static bool open_clipboard(void) {
    // Another program may hold it for a moment.
    for (int i = 0; i < 10; i++) {
        if (OpenClipboard(sp_hwnd)) return true;
        Sleep(5);
    }
    return false;
}

extern "C" int32_t sp_window_clipboard(void) {
    sp_text_out.len = 0;
    if (!open_clipboard()) return -1;
    int32_t n = -1;
    HANDLE held = GetClipboardData(CF_UNICODETEXT);
    const wchar_t *text = held ? (const wchar_t *)GlobalLock(held) : nullptr;
    if (text) {
        bytes_add_wide(&sp_text_out, text, (int)wcsnlen(text, GlobalSize(held) / sizeof *text));
        n = (int32_t)sp_text_out.len;
        GlobalUnlock(held);
    }
    CloseClipboard();
    return n;
}

extern "C" int32_t sp_window_set_clipboard(const char *text, size_t len) {
    int n = len ? MultiByteToWideChar(CP_UTF8, 0, text, (int)len, nullptr, 0) : 0;
    HGLOBAL held = GlobalAlloc(GMEM_MOVEABLE, ((size_t)n + 1) * sizeof(wchar_t));
    wchar_t *to = held ? (wchar_t *)GlobalLock(held) : nullptr;
    if (!to) return 0;
    if (n) MultiByteToWideChar(CP_UTF8, 0, text, (int)len, to, n);
    to[n] = 0;
    GlobalUnlock(held);
    if (!open_clipboard()) {
        GlobalFree(held);
        return 0;
    }
    EmptyClipboard();
    bool kept = SetClipboardData(CF_UNICODETEXT, held) != nullptr;
    CloseClipboard();
    if (!kept) GlobalFree(held);
    return kept;
}

// ---- Other programs ----

static DWORD WINAPI open_url(void *url) {
    bool com = SUCCEEDED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE));
    ShellExecuteW(nullptr, L"open", (wchar_t *)url, nullptr, nullptr, SW_SHOWDEFAULT);
    free(url);
    if (com) CoUninitialize();
    return 0;
}

static DWORD WINAPI reveal(void *arg) {
    wchar_t *path = (wchar_t *)arg;
    bool com = SUCCEEDED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE));
    for (wchar_t *c = path; *c; c++) {
        if (*c == '/') *c = '\\';
    }
    PIDLIST_ABSOLUTE item = ILCreateFromPathW(path);
    if (!item || FAILED(SHOpenFolderAndSelectItems(item, 0, nullptr, 0))) {
        // Sometimes Explorer cannot select the file, but its folder still opens.
        wchar_t *cut = wcsrchr(path, '\\');
        if (cut) *cut = 0;
        ShellExecuteW(nullptr, L"open", path, nullptr, nullptr, SW_SHOWDEFAULT);
    }
    if (item) ILFree(item);
    free(path);
    if (com) CoUninitialize();
    return 0;
}

// These can take seconds when another program must start first.
static void apart(LPTHREAD_START_ROUTINE run, const char *text, size_t len) {
    wchar_t *wide = widen(text, len);
    HANDLE t = wide ? CreateThread(nullptr, 0, run, wide, 0, nullptr) : nullptr;
    if (t) CloseHandle(t);
    else free(wide);
}

extern "C" void sp_window_open_url(const char *url, size_t len) { apart(open_url, url, len); }
extern "C" void sp_window_reveal(const char *path, size_t len) { apart(reveal, path, len); }
