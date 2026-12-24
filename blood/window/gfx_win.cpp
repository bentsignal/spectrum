// Direct3D 11, set up and driven as GPUI does it (see README.md): 8-bit colors blended as they are,
// a flip-model swap chain that DirectComposition puts on the window, and paths drawn with four
// samples a pixel into a layer of their own. The order of drawing is decided in scene.blood.
#include "inside_win.h"
#include <d3d11_1.h>
#include <dcomp.h>
#include <dxgi1_6.h>
#include "shaders_win.h"

void window_presented(void);

enum { BUFFERS = 3, SAMPLES = 4 };
static const DXGI_FORMAT FORMAT = DXGI_FORMAT_B8G8R8A8_UNORM;
static const UINT CHAIN_FLAGS = DXGI_SWAP_CHAIN_FLAG_FRAME_LATENCY_WAITABLE_OBJECT;

// A buffer the shaders read an array of structs from. It grows and is kept.
struct Items {
    ID3D11Buffer *buffer;
    ID3D11ShaderResourceView *view;
    uint32_t stride;
    size_t room;
};

struct Pipeline {
    ID3D11VertexShader *vs;
    ID3D11PixelShader *ps;
    ID3D11BlendState *blend;
    Items items;
};

struct Texture {
    ID3D11Texture2D *texture;
    ID3D11ShaderResourceView *view;
    int32_t kind;
};

enum { PATH_POINTS = SP_IMAGES + 1, PATH_BOXES, PIPELINES };

static struct {
    HWND h;
    uint32_t age;
    ID3D11Device *device;
    ID3D11DeviceContext *context;
    IDXGISwapChain2 *chain;
    IDCompositionDevice *compose;
    IDCompositionTarget *target;
    IDCompositionVisual *visual;
    HANDLE pace;
    int32_t w, h_;
    ID3D11Texture2D *back;
    ID3D11RenderTargetView *back_view;
    ID3D11Texture2D *path_layer, *path_samples;  // made when the first path is drawn
    ID3D11ShaderResourceView *path_layer_view;
    ID3D11RenderTargetView *path_samples_view;
    ID3D11Buffer *globals;
    ID3D11SamplerState *sampler;
    ID3D11RasterizerState *raster;
    ID3D11BlendState *blend, *blend_paths, *blend_path_layer;
    Pipeline pipes[PIPELINES];
    Items path_styles;
    Texture *textures;
    int32_t texture_count;
    bool drew;
    size_t sent;        // bytes of textures since the driver was last asked to let go
    ULONGLONG sent_at;
} g;
enum { REST_BYTES = 32 << 20, REST_MS = 1000 };

ID3D11Device *gfx_device(void) { return g.device; }
ID3D11DeviceContext *gfx_context(void) { return g.context; }
uint32_t gfx_age(void) { return g.age; }
HANDLE gfx_pace(void) { return g.pace; }

static HRESULT find_device(ID3D11Device **device, ID3D11DeviceContext **context) {
    static const D3D_FEATURE_LEVEL levels[] = {D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_10_1};
    // The first card, and Windows' own software one when no card will do.
    D3D_DRIVER_TYPE kinds[] = {D3D_DRIVER_TYPE_HARDWARE, D3D_DRIVER_TYPE_WARP};
    HRESULT got = E_FAIL;
    for (D3D_DRIVER_TYPE kind : kinds) {
        got = D3D11CreateDevice(nullptr, kind, nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT, levels, 3, D3D11_SDK_VERSION,
                                device, nullptr, context);
        if (FAILED(got)) continue;
        D3D11_FEATURE_DATA_D3D10_X_HARDWARE_OPTIONS has = {};
        (*device)->CheckFeatureSupport(D3D11_FEATURE_D3D10_X_HARDWARE_OPTIONS, &has, sizeof has);
        if (has.ComputeShaders_Plus_RawAndStructuredBuffers_Via_Shader_4_x) return S_OK;
        release(*device);
        release(*context);
        got = DXGI_ERROR_UNSUPPORTED;
    }
    return got;
}

// A device being made ahead of the window.
static struct {
    HANDLE thread;
    ID3D11Device *device;
    ID3D11DeviceContext *context;
    HRESULT got;
} early;

extern "C" void sp_gfx_warm(void) {
    if (early.thread || g.device) return;
    auto find = [](void *) -> DWORD {
        early.got = find_device(&early.device, &early.context);
        return 0;
    };
    early.thread = CreateThread(nullptr, 0, find, nullptr, 0, nullptr);
}

static HRESULT make_device(void) {
    if (!early.thread) return find_device(&g.device, &g.context);
    WaitForSingleObject(early.thread, INFINITE);
    CloseHandle(early.thread);
    g.device = early.device;
    g.context = early.context;
    HRESULT got = early.got;
    early = {};
    return got;
}

static HRESULT make_chain(void) {
    IDXGIDevice1 *dxgi = nullptr;
    IDXGIAdapter *adapter = nullptr;
    IDXGIFactory2 *factory = nullptr;
    IDXGISwapChain1 *chain = nullptr;
    HRESULT r = g.device->QueryInterface(&dxgi);
    if (SUCCEEDED(r)) r = dxgi->GetAdapter(&adapter);
    if (SUCCEEDED(r)) r = adapter->GetParent(IID_PPV_ARGS(&factory));
    if (SUCCEEDED(r)) {
        DXGI_SWAP_CHAIN_DESC1 d = {};
        d.Width = (UINT)g.w;
        d.Height = (UINT)g.h_;
        d.Format = FORMAT;
        d.SampleDesc.Count = 1;
        d.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
        d.BufferCount = BUFFERS;
        d.Scaling = DXGI_SCALING_STRETCH;
        d.SwapEffect = DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL;
        d.AlphaMode = DXGI_ALPHA_MODE_PREMULTIPLIED;
        d.Flags = CHAIN_FLAGS;
        r = factory->CreateSwapChainForComposition(g.device, &d, nullptr, &chain);
    }
    if (SUCCEEDED(r)) r = chain->QueryInterface(&g.chain);
    if (SUCCEEDED(r)) {
        g.chain->SetMaximumFrameLatency(1);
        g.pace = g.chain->GetFrameLatencyWaitableObject();
        r = DCompositionCreateDevice(dxgi, IID_PPV_ARGS(&g.compose));
    }
    if (SUCCEEDED(r)) r = g.compose->CreateTargetForHwnd(g.h, TRUE, &g.target);
    if (SUCCEEDED(r)) r = g.compose->CreateVisual(&g.visual);
    if (SUCCEEDED(r)) r = g.visual->SetContent(g.chain);
    if (SUCCEEDED(r)) r = g.target->SetRoot(g.visual);
    if (SUCCEEDED(r)) r = g.compose->Commit();
    release(chain);
    release(factory);
    release(adapter);
    release(dxgi);
    return r;
}

static HRESULT make_targets(void) {
    HRESULT r = g.chain->GetBuffer(0, IID_PPV_ARGS(&g.back));
    if (SUCCEEDED(r)) r = g.device->CreateRenderTargetView(g.back, nullptr, &g.back_view);
    return r;
}

static void drop_targets(void) {
    g.context->OMSetRenderTargets(0, nullptr, nullptr);
    release(g.back_view);
    release(g.back);
    release(g.path_layer_view);
    release(g.path_layer);
    release(g.path_samples_view);
    release(g.path_samples);
}

static bool make_path_targets(void) {
    if (g.path_samples_view) return true;
    D3D11_TEXTURE2D_DESC d = {(UINT)g.w, (UINT)g.h_, 1, 1, FORMAT, {1, 0}, D3D11_USAGE_DEFAULT,
                              D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE, 0, 0};
    HRESULT r = g.device->CreateTexture2D(&d, nullptr, &g.path_layer);
    if (SUCCEEDED(r)) r = g.device->CreateShaderResourceView(g.path_layer, nullptr, &g.path_layer_view);
    d.SampleDesc = {SAMPLES, (UINT)D3D11_STANDARD_MULTISAMPLE_PATTERN};
    d.BindFlags = D3D11_BIND_RENDER_TARGET;
    if (SUCCEEDED(r)) r = g.device->CreateTexture2D(&d, nullptr, &g.path_samples);
    if (SUCCEEDED(r)) r = g.device->CreateRenderTargetView(g.path_samples, nullptr, &g.path_samples_view);
    return SUCCEEDED(r);
}

static ID3D11BlendState *make_blend(D3D11_BLEND from, D3D11_BLEND to_alpha) {
    D3D11_BLEND_DESC d = {};
    d.RenderTarget[0] = {TRUE, from, D3D11_BLEND_INV_SRC_ALPHA, D3D11_BLEND_OP_ADD, D3D11_BLEND_ONE, to_alpha,
                         D3D11_BLEND_OP_ADD, D3D11_COLOR_WRITE_ENABLE_ALL};
    ID3D11BlendState *b = nullptr;
    g.device->CreateBlendState(&d, &b);
    return b;
}

static HRESULT make_state(void) {
    #define PIPE(at, name, how) \
        if (FAILED(r = g.device->CreateVertexShader(name##_vs, sizeof name##_vs, nullptr, &g.pipes[at].vs))) return r; \
        if (FAILED(r = g.device->CreatePixelShader(name##_ps, sizeof name##_ps, nullptr, &g.pipes[at].ps))) return r; \
        g.pipes[at].blend = how
    HRESULT r;
    g.blend = make_blend(D3D11_BLEND_SRC_ALPHA, D3D11_BLEND_ONE);
    g.blend_paths = make_blend(D3D11_BLEND_ONE, D3D11_BLEND_INV_SRC_ALPHA);
    g.blend_path_layer = make_blend(D3D11_BLEND_ONE, D3D11_BLEND_ONE);
    PIPE(SP_SHADOWS, shadow, g.blend);
    PIPE(SP_QUADS, quad, g.blend);
    PIPE(SP_UNDERLINES, underline, g.blend);
    PIPE(SP_MASKS, monochrome_sprite, g.blend);
    PIPE(SP_IMAGES, polychrome_sprite, g.blend);
    PIPE(PATH_POINTS, path_rasterization, g.blend_paths);
    PIPE(PATH_BOXES, path_sprite, g.blend_path_layer);
    D3D11_BUFFER_DESC b = {32, D3D11_USAGE_DYNAMIC, D3D11_BIND_CONSTANT_BUFFER, D3D11_CPU_ACCESS_WRITE, 0, 0};
    if (FAILED(r = g.device->CreateBuffer(&b, nullptr, &g.globals))) return r;
    D3D11_SAMPLER_DESC s = {};
    s.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR;
    s.AddressU = s.AddressV = s.AddressW = D3D11_TEXTURE_ADDRESS_WRAP;
    s.MaxAnisotropy = 1;
    s.ComparisonFunc = D3D11_COMPARISON_ALWAYS;
    s.MaxLOD = D3D11_FLOAT32_MAX;
    if (FAILED(r = g.device->CreateSamplerState(&s, &g.sampler))) return r;
    D3D11_RASTERIZER_DESC a = {};
    a.FillMode = D3D11_FILL_SOLID;
    a.CullMode = D3D11_CULL_NONE;
    a.DepthClipEnable = TRUE;
    a.MultisampleEnable = TRUE;
    return g.device->CreateRasterizerState(&a, &g.raster);
}

static void drop_items(Items *i) {
    release(i->view);
    release(i->buffer);
    *i = {};
}

static void drop_everything(void) {
    if (g.context) {
        drop_targets();
        g.context->ClearState();
    }
    for (int32_t i = 0; i < g.texture_count; i++) {
        release(g.textures[i].view);
        release(g.textures[i].texture);
    }
    g.texture_count = 0;
    for (Pipeline &p : g.pipes) {
        release(p.vs);
        release(p.ps);
        drop_items(&p.items);
    }
    drop_items(&g.path_styles);
    release(g.blend);
    release(g.blend_paths);
    release(g.blend_path_layer);
    release(g.globals);
    release(g.sampler);
    release(g.raster);
    release(g.visual);
    release(g.target);
    release(g.compose);
    if (g.pace) CloseHandle(g.pace);
    g.pace = nullptr;
    release(g.chain);
    if (g.context) g.context->Flush();
    release(g.context);
    release(g.device);
}

static void window_size(void) {
    RECT r;
    GetClientRect(g.h, &r);
    g.w = r.right > 0 ? r.right : 1;
    g.h_ = r.bottom > 0 ? r.bottom : 1;
}

int32_t gfx_open(HWND h) {
    g.h = h;
    g.age++;
    g.drew = false;
    window_size();
    HRESULT r = make_device();
    if (SUCCEEDED(r)) r = make_chain();
    if (SUCCEEDED(r)) r = make_targets();
    if (SUCCEEDED(r)) r = make_state();
    if (FAILED(r)) drop_everything();
    return SUCCEEDED(r) ? 0 : (int32_t)r;
}

void gfx_close(void) {
    drop_everything();
    free(g.textures);
    g.textures = nullptr;
    g.h = nullptr;
}

// The card was taken out, reset, or its driver replaced: start again, and have the app give its
// pictures again.
static void start_again(void) {
    HWND h = g.h;
    drop_everything();
    if (gfx_open(h) != 0) {
        // The driver may not be back yet.
        Sleep(200);
        if (gfx_open(h) != 0) return;
    }
    tell(SP_LOST, 0, 0, 0);
    tell(SP_REDRAW, 0, 0, 0);
}

// ---- Textures ----

extern "C" int32_t sp_gfx_texture(int32_t kind, int32_t w, int32_t h) {
    if (!g.device || w <= 0 || h <= 0) return -1;
    int32_t at = 0;
    while (at < g.texture_count && g.textures[at].texture) at++;
    if (at == g.texture_count) {
        Texture *more = (Texture *)realloc(g.textures, ((size_t)at + 1) * sizeof *more);
        if (!more) return -1;
        g.textures = more;
        g.texture_count++;
    }
    Texture *t = &g.textures[at];
    *t = {};
    t->kind = kind;
    D3D11_TEXTURE2D_DESC d = {(UINT)w, (UINT)h, 1, 1, kind == SP_ALPHA ? DXGI_FORMAT_R8_UNORM : DXGI_FORMAT_R8G8B8A8_UNORM,
                              {1, 0}, D3D11_USAGE_DEFAULT, D3D11_BIND_SHADER_RESOURCE, 0, 0};
    if (FAILED(g.device->CreateTexture2D(&d, nullptr, &t->texture))) return -1;
    if (FAILED(g.device->CreateShaderResourceView(t->texture, nullptr, &t->view))) {
        release(t->texture);
        return -1;
    }
    return at;
}

static Texture *texture_at(int32_t i) {
    return i >= 0 && i < g.texture_count && g.textures[i].texture ? &g.textures[i] : nullptr;
}

extern "C" void sp_gfx_upload(int32_t texture, int32_t x, int32_t y, int32_t w, int32_t h, const uint8_t *pixels, size_t len) {
    Texture *t = texture_at(texture);
    if (!t || w <= 0 || h <= 0) return;
    UINT row = (UINT)w * (t->kind == SP_ALPHA ? 1 : 4);
    if (len < (size_t)row * (size_t)h) return;
    D3D11_BOX box = {(UINT)x, (UINT)y, 0, (UINT)(x + w), (UINT)(y + h), 1};
    g.context->UpdateSubresource(t->texture, 0, &box, pixels, row, 0);
    g.sent += (size_t)row * (size_t)h;
    g.sent_at = GetTickCount64();
}

// The driver keeps the memory that pictures passed through, up to hundreds of megabytes. It is asked
// to let go once no more have come for a moment.
uint32_t gfx_rest(void) {
    if (!g.device || g.sent < REST_BYTES) return INFINITE;
    ULONGLONG since = GetTickCount64() - g.sent_at;
    if (since < REST_MS) return (uint32_t)(REST_MS - since);
    g.sent = 0;
    IDXGIDevice3 *dxgi = nullptr;
    if (SUCCEEDED(g.device->QueryInterface(&dxgi))) {
        g.context->ClearState();
        dxgi->Trim();
    }
    release(dxgi);
    return INFINITE;
}

extern "C" void sp_gfx_free(int32_t texture) {
    Texture *t = texture_at(texture);
    if (!t) return;
    ID3D11ShaderResourceView *none = nullptr;
    // What the card still has in hand would keep the memory.
    g.context->VSSetShaderResources(0, 1, &none);
    g.context->PSSetShaderResources(0, 1, &none);
    release(t->view);
    release(t->texture);
    g.context->Flush();
}

// ---- Frames ----

static bool put(Items *i, uint32_t stride, const void *data, size_t count) {
    if (i->room < count || i->stride != stride) {
        size_t room = 1;
        while (room < count) room *= 2;
        drop_items(i);
        D3D11_BUFFER_DESC d = {(UINT)(room * stride), D3D11_USAGE_DYNAMIC, D3D11_BIND_SHADER_RESOURCE,
                               D3D11_CPU_ACCESS_WRITE, D3D11_RESOURCE_MISC_BUFFER_STRUCTURED, stride};
        if (FAILED(g.device->CreateBuffer(&d, nullptr, &i->buffer))) return false;
        if (FAILED(g.device->CreateShaderResourceView(i->buffer, nullptr, &i->view))) return false;
        i->room = room;
        i->stride = stride;
    }
    D3D11_MAPPED_SUBRESOURCE at;
    if (FAILED(g.context->Map(i->buffer, 0, D3D11_MAP_WRITE_DISCARD, 0, &at))) return false;
    memcpy(at.pData, data, count * stride);
    g.context->Unmap(i->buffer, 0);
    return true;
}

static void use(const Pipeline *p, D3D11_PRIMITIVE_TOPOLOGY how) {
    g.context->VSSetShaderResources(1, 1, &p->items.view);
    g.context->PSSetShaderResources(1, 1, &p->items.view);
    g.context->IASetPrimitiveTopology(how);
    g.context->VSSetShader(p->vs, nullptr, 0);
    g.context->PSSetShader(p->ps, nullptr, 0);
    g.context->OMSetBlendState(p->blend, nullptr, 0xffffffff);
}

/// The state every draw shares, which drawing an emoji also changes.
static void use_window(void) {
    D3D11_VIEWPORT v = {0, 0, (float)g.w, (float)g.h_, 0, 1};
    g.context->RSSetViewports(1, &v);
    g.context->RSSetState(g.raster);
    g.context->VSSetConstantBuffers(0, 1, &g.globals);
    g.context->PSSetConstantBuffers(0, 1, &g.globals);
    g.context->PSSetSamplers(0, 1, &g.sampler);
    g.context->OMSetRenderTargets(1, &g.back_view, nullptr);
}

extern "C" int32_t sp_gfx_begin(void) {
    if (!g.h) return 0;
    if (!g.device) {
        start_again();
        if (!g.device) return 0;
    }
    int32_t w = g.w, h = g.h_;
    if (!IsIconic(g.h)) window_size();
    if (w != g.w || h != g.h_ || !g.back_view) {
        drop_targets();
        HRESULT r = g.chain->ResizeBuffers(BUFFERS, (UINT)g.w, (UINT)g.h_, FORMAT, CHAIN_FLAGS);
        if (SUCCEEDED(r)) r = make_targets();
        if (FAILED(r)) {
            start_again();
            return 0;
        }
        g.drew = false;
    }
    float all[8] = {};
    float gamma[5];
    text_gamma(gamma);
    memcpy(all, gamma, 4 * sizeof *gamma);
    all[4] = (float)g.w;
    all[5] = (float)g.h_;
    all[6] = gamma[4];
    D3D11_MAPPED_SUBRESOURCE at;
    if (SUCCEEDED(g.context->Map(g.globals, 0, D3D11_MAP_WRITE_DISCARD, 0, &at))) {
        memcpy(at.pData, all, sizeof all);
        g.context->Unmap(g.globals, 0);
    }
    use_window();
    static const float clear[4] = {0, 0, 0, 0};
    g.context->ClearRenderTargetView(g.back_view, clear);
    return 1;
}

extern "C" void sp_gfx_draw(int32_t what, int32_t texture, uint32_t stride, const float *data, size_t len) {
    if (!g.back_view || what < SP_SHADOWS || what > SP_IMAGES || !stride) return;
    size_t count = len * sizeof *data / stride;
    Pipeline *p = &g.pipes[what];
    if (what >= SP_MASKS) {
        Texture *t = texture_at(texture);
        if (!t) return;
        g.context->VSSetShaderResources(0, 1, &t->view);
        g.context->PSSetShaderResources(0, 1, &t->view);
    }
    if (!count || !put(&p->items, stride, data, count)) return;
    use(p, D3D11_PRIMITIVE_TOPOLOGY_TRIANGLESTRIP);
    g.context->DrawInstanced(4, (UINT)count, 0, 0);
}

extern "C" void sp_gfx_paths(const SpPathVertex *points, size_t point_count, uint32_t stride, const float *paths,
                             size_t paths_len, const float *boxes, size_t boxes_len) {
    if (!g.back_view || !point_count || !paths_len || !boxes_len || !make_path_targets()) return;
    Pipeline *fill = &g.pipes[PATH_POINTS], *lay = &g.pipes[PATH_BOXES];
    if (!put(&fill->items, sizeof *points, points, point_count)) return;
    if (!put(&g.path_styles, stride, paths, paths_len * sizeof *paths / stride)) return;
    if (!put(&lay->items, 16, boxes, boxes_len / 4)) return;
    ID3D11ShaderResourceView *none = nullptr;
    static const float clear[4] = {0, 0, 0, 0};
    g.context->PSSetShaderResources(0, 1, &none);
    g.context->VSSetShaderResources(0, 1, &none);
    g.context->ClearRenderTargetView(g.path_samples_view, clear);
    g.context->OMSetRenderTargets(1, &g.path_samples_view, nullptr);
    use(fill, D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    g.context->VSSetShaderResources(2, 1, &g.path_styles.view);
    g.context->PSSetShaderResources(2, 1, &g.path_styles.view);
    g.context->Draw((UINT)point_count, 0);
    g.context->ResolveSubresource(g.path_layer, 0, g.path_samples, 0, FORMAT);
    g.context->OMSetRenderTargets(1, &g.back_view, nullptr);
    use(lay, D3D11_PRIMITIVE_TOPOLOGY_TRIANGLESTRIP);
    g.context->PSSetShaderResources(0, 1, &g.path_layer_view);
    g.context->DrawInstanced(4, (UINT)(boxes_len / 4), 0, 0);
}

extern "C" int32_t sp_gfx_present(void) {
    if (!g.back_view) return DXGI_ERROR_INVALID_CALL;
    HRESULT r = g.chain->Present(0, 0);
    g.context->OMSetRenderTargets(0, nullptr, nullptr);
    if (r == DXGI_ERROR_DEVICE_REMOVED || r == DXGI_ERROR_DEVICE_RESET || g.device->GetDeviceRemovedReason() != S_OK) {
        start_again();
        return (int32_t)r;
    }
    g.drew = SUCCEEDED(r);
    window_presented();
    return SUCCEEDED(r) ? 0 : (int32_t)r;
}

extern "C" size_t sp_gfx_picture(uint8_t *out, size_t room) {
    if (!g.chain || !g.drew) return 0;
    size_t need = (size_t)g.w * (size_t)g.h_ * 4;
    if (room < need) return need;
    // Showing a frame moves its buffer to the back of the line.
    ID3D11Texture2D *shown = nullptr, *copy = nullptr;
    if (FAILED(g.chain->GetBuffer(BUFFERS - 1, IID_PPV_ARGS(&shown)))) return 0;
    D3D11_TEXTURE2D_DESC d = {(UINT)g.w, (UINT)g.h_, 1, 1, FORMAT, {1, 0}, D3D11_USAGE_STAGING, 0, D3D11_CPU_ACCESS_READ, 0};
    D3D11_MAPPED_SUBRESOURCE at;
    bool ok = SUCCEEDED(g.device->CreateTexture2D(&d, nullptr, &copy));
    if (ok) {
        g.context->CopyResource(copy, shown);
        ok = SUCCEEDED(g.context->Map(copy, 0, D3D11_MAP_READ, 0, &at));
    }
    for (int32_t y = 0; ok && y < g.h_; y++) {
        const uint8_t *from = (const uint8_t *)at.pData + (size_t)y * at.RowPitch;
        for (int32_t x = 0; x < g.w; x++, from += 4, out += 4) {
            out[0] = from[2];
            out[1] = from[1];
            out[2] = from[0];
            out[3] = from[3];
        }
    }
    if (ok) g.context->Unmap(copy, 0);
    release(copy);
    release(shown);
    return ok ? need : 0;
}
