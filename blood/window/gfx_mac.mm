// Metal, set up and driven as GPUI does it (see README.md): 8-bit colors blended as they are, a layer
// with three frames, and paths drawn with four samples a pixel into a texture of their own. The order
// of drawing is decided in scene.blood.
//
// Pictures go to the graphics card through buffers that are copied in the order things are drawn, so a
// texture can change while the frame before is still being drawn with what was in it.
#include "inside_mac.h"
#import <Metal/Metal.h>
#include <math.h>

static const char SHADERS[] =
#include "shaders.metal.inc"
#include "shader_common.metal.inc"
    ;

enum { PATH_POINTS = SP_IMAGES + 1, PATH_BOXES, PIPELINES };
enum { SAMPLES = 4, LARGEST_TEXTURE = 16384, KEPT_CHUNKS = 6 };
// As the shaders name them.
enum { UNIT_VERTICES = 0, ITEMS = 1, VIEWPORT_SIZE = 2, ATLAS_SIZE = 3, STYLES = 3, ATLAS_TEXTURE = 0 };
enum : size_t { CHUNK = 2 << 20, ALIGN = 256, SEND_MOST = 64 << 20 };
static const MTLPixelFormat FORMAT = MTLPixelFormatBGRA8Unorm;

/// What stays from one window to the next.
struct Card {
    id<MTLDevice> device;
    id<MTLCommandQueue> queue;
    id<MTLRenderPipelineState> pipes[PIPELINES];
    id<MTLBuffer> corners;
    bool ok;
};
static Card card;
static dispatch_group_t finding;

/// Memory both sides can reach, used up from the front and handed on whole.
struct Chunks {
    id<MTLBuffer> now;
    size_t used;
    NSMutableArray<id<MTLBuffer>> *full;  // of the same frame, `now` included
};
struct Slice {
    id<MTLBuffer> buffer;
    size_t at;
};
struct Texture {
    id<MTLTexture> texture;
    int32_t kind;
};
struct Extent { int32_t w, h; };

static struct {
    bool open, hidden, in_step;
    int32_t w, h;            // of the frame being made
    int32_t shown_w, shown_h;
    int32_t texture_count, texture_room;
    size_t sent;             // bytes of pictures on their way with `upload`
} g;
static CAMetalLayer *layer;
static id<CAMetalDrawable> drawable;
static id<MTLTexture> target;        // what the frame is drawn into
static id<MTLTexture> hidden_frame;  // a hidden window's own
static id<MTLTexture> path_layer, path_samples;
static id<MTLCommandBuffer> frame, upload;
static id<MTLRenderCommandEncoder> pass;
static id<MTLBlitCommandEncoder> copy;
static Chunks items, pictures;
static NSMutableArray<id<MTLBuffer>> *spare;  // guarded by itself: the card gives back on its own thread
static Texture *textures;

// ---- The card ----

static id<MTLDevice> find_device(void) {
    // The last by these two, as GPUI picks it. Apple silicon has only the one.
    id<MTLDevice> best = nil;
    for (id<MTLDevice> d in MTLCopyAllDevices()) {
        if (best) {
            if (d.removable != best.removable ? best.removable : best.lowPower && !d.lowPower) continue;
        }
        best = d;
    }
    return best ? best : MTLCreateSystemDefaultDevice();
}

static id<MTLRenderPipelineState> make_pipe(id<MTLDevice> device, id<MTLLibrary> library, NSString *name, int kind) {
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    d.label = name;
    d.vertexFunction = [library newFunctionWithName:[name stringByAppendingString:@"_vertex"]];
    d.fragmentFunction = [library newFunctionWithName:[name stringByAppendingString:@"_fragment"]];
    if (!d.vertexFunction || !d.fragmentFunction) return nil;
    if (kind == PATH_POINTS) d.rasterSampleCount = SAMPLES;
    MTLRenderPipelineColorAttachmentDescriptor *c = d.colorAttachments[0];
    c.pixelFormat = FORMAT;
    c.blendingEnabled = YES;
    c.rgbBlendOperation = MTLBlendOperationAdd;
    c.alphaBlendOperation = MTLBlendOperationAdd;
    c.sourceRGBBlendFactor = kind >= PATH_POINTS ? MTLBlendFactorOne : MTLBlendFactorSourceAlpha;
    c.sourceAlphaBlendFactor = MTLBlendFactorOne;
    c.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    c.destinationAlphaBlendFactor = kind == PATH_POINTS ? MTLBlendFactorOneMinusSourceAlpha : MTLBlendFactorOne;
    NSError *wrong = nil;
    id<MTLRenderPipelineState> made = [device newRenderPipelineStateWithDescriptor:d error:&wrong];
    if (!made) NSLog(@"Spectrum: %@ could not be made ready: %@", name, wrong);
    return made;
}

static Card make_card(void) {
    Card c = {};
    c.device = find_device();
    if (!c.device) return c;
    NSError *wrong = nil;
    id<MTLLibrary> library = [c.device newLibraryWithSource:@(SHADERS) options:[MTLCompileOptions new] error:&wrong];
    if (!library) {
        NSLog(@"Spectrum: the shaders do not compile: %@", wrong);
        return c;
    }
    static NSString *const names[PIPELINES] = {@"shadow",            @"quad", @"underline", @"monochrome_sprite",
                                               @"polychrome_sprite", @"path_rasterization", @"path_sprite"};
    for (int i = 0; i < PIPELINES; i++) {
        c.pipes[i] = make_pipe(c.device, library, names[i], i);
        if (!c.pipes[i]) return c;
    }
    // Two triangles.
    static const float corners[12] = {0, 0, 1, 0, 0, 1, 0, 1, 1, 0, 1, 1};
    c.corners = [c.device newBufferWithBytes:corners length:sizeof corners options:MTLResourceStorageModeShared];
    c.queue = [c.device newCommandQueue];
    c.ok = c.corners && c.queue;
    return c;
}

extern "C" void sp_gfx_warm(void) {
    if (finding || card.ok) return;
    finding = dispatch_group_create();
    dispatch_group_async(finding, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        @autoreleasepool { card = make_card(); }
    });
}

static bool have_card(void) {
    sp_gfx_warm();
    if (finding) dispatch_group_wait(finding, DISPATCH_TIME_FOREVER);
    finding = nil;
    return card.ok;
}

// ---- Opening ----

int32_t gfx_open(bool hidden) {
    if (!have_card()) return -10;
    g = {};
    g.open = true;
    g.hidden = hidden;
    if (!spare) spare = [NSMutableArray new];
    if (hidden) return 0;
    layer = [CAMetalLayer layer];
    layer.device = card.device;
    layer.pixelFormat = FORMAT;
    layer.opaque = NO;
    layer.maximumDrawableCount = 3;
    layer.allowsNextDrawableTimeout = NO;
    layer.needsDisplayOnBoundsChange = YES;
    layer.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
    return 0;
}

static void drop_frame(void) {
    if (pass) [pass endEncoding];
    pass = nil;
    frame = nil;
    target = nil;
    drawable = nil;
    items = {};
}

void gfx_close(void) {
    drop_frame();
    if (copy) [copy endEncoding];
    copy = nil;
    upload = nil;
    pictures = {};
    hidden_frame = path_layer = path_samples = nil;
    for (int32_t i = 0; i < g.texture_count; i++) textures[i] = {};
    delete[] textures;
    textures = nullptr;
    layer = nil;
    g = {};
}

CALayer *gfx_layer(void) { return layer; }

void gfx_resized(void) {
    if (!layer) return;
    int32_t w, h;
    float scale;
    window_size(&w, &h, &scale);
    layer.contentsScale = scale;
    layer.drawableSize = CGSizeMake(w, h);
}

void gfx_in_step(bool on) {
    g.in_step = on;
    layer.presentsWithTransaction = on;
}

// ---- Memory on its way to the card ----

static void give_back(NSArray<id<MTLBuffer>> *used) {
    @synchronized(spare) {
        for (id<MTLBuffer> b in used) {
            if (b.length == CHUNK && spare.count < KEPT_CHUNKS) [spare addObject:b];
        }
    }
}

/// Room for `len` bytes, or an empty slice.
static Slice take(Chunks *c, size_t len) {
    size_t at = (c->used + ALIGN - 1) / ALIGN * ALIGN;
    if (!c->now || at + len > c->now.length) {
        id<MTLBuffer> b = nil;
        if (len <= CHUNK) {
            @synchronized(spare) {
                b = spare.lastObject;
                if (b) [spare removeLastObject];
            }
        }
        if (!b) b = [card.device newBufferWithLength:len > CHUNK ? len : CHUNK options:MTLResourceStorageModeShared];
        if (!b) return {};
        if (!c->full) c->full = [NSMutableArray new];
        [c->full addObject:b];
        c->now = b;
        at = 0;
    }
    c->used = at + len;
    return {c->now, at};
}

static Slice put(Chunks *c, const void *data, size_t len) {
    Slice s = take(c, len);
    if (s.buffer) memcpy((uint8_t *)s.buffer.contents + s.at, data, len);
    return s;
}

/// Has the card give the memory back once it is through with `b`.
static void hand_over(Chunks *c, id<MTLCommandBuffer> b) {
    NSArray<id<MTLBuffer>> *used = c->full;
    *c = {};
    if (used) [b addCompletedHandler:^(id<MTLCommandBuffer>) { give_back(used); }];
}

static void send_pictures(void) {
    if (!upload) return;
    [copy endEncoding];
    hand_over(&pictures, upload);
    [upload commit];
    copy = nil;
    upload = nil;
    g.sent = 0;
}

void gfx_rest(void) {
    if (!upload) return;
    @autoreleasepool { send_pictures(); }
}

// ---- Textures ----

static id<MTLTexture> make_texture(MTLPixelFormat format, int32_t w, int32_t h, MTLTextureUsage usage, int samples) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor new];
    d.textureType = samples > 1 ? MTLTextureType2DMultisample : MTLTextureType2D;
    d.pixelFormat = format;
    d.width = (NSUInteger)w;
    d.height = (NSUInteger)h;
    d.sampleCount = (NSUInteger)samples;
    d.storageMode = MTLStorageModePrivate;
    d.usage = usage;
    return [card.device newTextureWithDescriptor:d];
}

extern "C" int32_t sp_gfx_texture(int32_t kind, int32_t w, int32_t h) {
    // Metal ends the program over a texture that is too large.
    if (!g.open || w <= 0 || h <= 0 || w > LARGEST_TEXTURE || h > LARGEST_TEXTURE) return -1;
    @autoreleasepool {
        int32_t at = 0;
        while (at < g.texture_count && textures[at].texture) at++;
        if (at == g.texture_room) {
            int32_t room = g.texture_room ? g.texture_room * 2 : 32;
            Texture *more = new Texture[(size_t)room]();
            for (int32_t i = 0; i < g.texture_count; i++) more[i] = textures[i];
            delete[] textures;
            textures = more;
            g.texture_room = room;
        }
        MTLPixelFormat format = kind == SP_ALPHA ? MTLPixelFormatA8Unorm : MTLPixelFormatRGBA8Unorm;
        id<MTLTexture> t = make_texture(format, w, h, MTLTextureUsageShaderRead, 1);
        if (!t) return -1;
        textures[at].texture = t;
        textures[at].kind = kind;
        if (at == g.texture_count) g.texture_count++;
        return at;
    }
}

static Texture *texture_at(int32_t i) {
    return i >= 0 && i < g.texture_count && textures[i].texture ? &textures[i] : nullptr;
}

extern "C" void sp_gfx_upload(int32_t texture, int32_t x, int32_t y, int32_t w, int32_t h, const uint8_t *pixels, size_t len) {
    Texture *t = texture_at(texture);
    if (!t || w <= 0 || h <= 0 || x < 0 || y < 0) return;
    size_t row = (size_t)w * (t->kind == SP_ALPHA ? 1 : 4), need = row * (size_t)h;
    // Metal ends the program over pixels outside of the texture.
    if (len < need || (size_t)x + (size_t)w > t->texture.width || (size_t)y + (size_t)h > t->texture.height) return;
    @autoreleasepool {
        Slice s = put(&pictures, pixels, need);
        if (!s.buffer) return;
        if (!upload) {
            upload = [card.queue commandBuffer];
            copy = [upload blitCommandEncoder];
        }
        [copy copyFromBuffer:s.buffer sourceOffset:s.at sourceBytesPerRow:row sourceBytesPerImage:need
                  sourceSize:MTLSizeMake((NSUInteger)w, (NSUInteger)h, 1) toTexture:t->texture destinationSlice:0
            destinationLevel:0 destinationOrigin:MTLOriginMake((NSUInteger)x, (NSUInteger)y, 0)];
        g.sent += need;
        if (g.sent >= SEND_MOST) send_pictures();
    }
}

extern "C" void sp_gfx_free(int32_t texture) {
    Texture *t = texture_at(texture);
    // Frames under way keep it until they are done.
    if (t) *t = {};
}

// ---- Frames ----

static void start_pass(bool clear) {
    MTLRenderPassDescriptor *d = [MTLRenderPassDescriptor renderPassDescriptor];
    d.colorAttachments[0].texture = target;
    d.colorAttachments[0].loadAction = clear ? MTLLoadActionClear : MTLLoadActionLoad;
    d.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
    d.colorAttachments[0].storeAction = MTLStoreActionStore;
    pass = [frame renderCommandEncoderWithDescriptor:d];
    [pass setViewport:(MTLViewport){0, 0, (double)g.w, (double)g.h, 0, 1}];
}

extern "C" int32_t sp_gfx_begin(void) {
    if (!g.open) return 0;
    @autoreleasepool {
        drop_frame();
        if (g.hidden) {
            float scale;
            window_size(&g.w, &g.h, &scale);
            if (!hidden_frame || (int32_t)hidden_frame.width != g.w || (int32_t)hidden_frame.height != g.h) {
                hidden_frame = make_texture(FORMAT, g.w, g.h, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, 1);
            }
            target = hidden_frame;
        } else {
            // A window learns which screen it is on after it is made, and AppKit does not always say so.
            int32_t wide, tall;
            float scale;
            window_size(&wide, &tall, &scale);
            CGSize size = layer.drawableSize;
            if (layer.contentsScale != scale || size.width != wide || size.height != tall) {
                gfx_resized();
                size = layer.drawableSize;
            }
            if (size.width < 1 || size.height < 1) return 0;
            drawable = [layer nextDrawable];
            target = drawable.texture;
            g.w = (int32_t)target.width;
            g.h = (int32_t)target.height;
        }
        if (!target) {
            drop_frame();
            return 0;
        }
        frame = [card.queue commandBuffer];
        start_pass(true);
        return 1;
    }
}

static void bind(int pipe, Slice s) {
    Extent size = {g.w, g.h};
    [pass setRenderPipelineState:card.pipes[pipe]];
    [pass setVertexBuffer:card.corners offset:0 atIndex:UNIT_VERTICES];
    [pass setVertexBuffer:s.buffer offset:s.at atIndex:ITEMS];
    [pass setFragmentBuffer:s.buffer offset:s.at atIndex:ITEMS];
    [pass setVertexBytes:&size length:sizeof size atIndex:VIEWPORT_SIZE];
}

extern "C" void sp_gfx_draw(int32_t what, int32_t texture, uint32_t stride, const float *data, size_t len) {
    if (!pass || what < SP_SHADOWS || what > SP_IMAGES || !stride) return;
    size_t count = len * sizeof *data / stride;
    Texture *t = what >= SP_MASKS ? texture_at(texture) : nullptr;
    if (!count || (what >= SP_MASKS && !t)) return;
    @autoreleasepool {
        Slice s = put(&items, data, count * stride);
        if (!s.buffer) return;
        bind(what, s);
        if (t) {
            Extent size = {(int32_t)t->texture.width, (int32_t)t->texture.height};
            [pass setVertexBytes:&size length:sizeof size atIndex:ATLAS_SIZE];
            [pass setFragmentTexture:t->texture atIndex:ATLAS_TEXTURE];
        }
        [pass drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6 instanceCount:count];
    }
}

static bool make_path_textures(void) {
    if (path_layer && (int32_t)path_layer.width == g.w && (int32_t)path_layer.height == g.h) return path_samples != nil;
    path_layer = make_texture(FORMAT, g.w, g.h, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, 1);
    path_samples = make_texture(FORMAT, g.w, g.h, MTLTextureUsageRenderTarget, SAMPLES);
    return path_layer && path_samples;
}

extern "C" void sp_gfx_paths(const SpPathVertex *points, size_t point_count, uint32_t stride, const float *paths,
                             size_t paths_len, const float *boxes, size_t boxes_len) {
    enum { BOX = 4 };
    if (!pass || !point_count || !paths_len || boxes_len < BOX) return;
    (void)stride;
    @autoreleasepool {
        if (!make_path_textures()) return;
        Slice at = put(&items, points, point_count * sizeof *points);
        Slice styles = put(&items, paths, paths_len * sizeof *paths);
        Slice where = put(&items, boxes, boxes_len * sizeof *boxes);
        if (!at.buffer || !styles.buffer || !where.buffer) return;
        [pass endEncoding];
        MTLRenderPassDescriptor *d = [MTLRenderPassDescriptor renderPassDescriptor];
        d.colorAttachments[0].texture = path_samples;
        d.colorAttachments[0].resolveTexture = path_layer;
        d.colorAttachments[0].loadAction = MTLLoadActionClear;
        d.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
        d.colorAttachments[0].storeAction = MTLStoreActionMultisampleResolve;
        pass = [frame renderCommandEncoderWithDescriptor:d];
        bind(PATH_POINTS, at);
        [pass setVertexBuffer:styles.buffer offset:styles.at atIndex:STYLES];
        [pass setFragmentBuffer:styles.buffer offset:styles.at atIndex:STYLES];
        [pass drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:point_count];
        [pass endEncoding];
        start_pass(false);
        bind(PATH_BOXES, where);
        [pass setFragmentTexture:path_layer atIndex:ATLAS_TEXTURE];
        [pass drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6 instanceCount:boxes_len / BOX];
    }
}

extern "C" int32_t sp_gfx_present(void) {
    if (!pass) return -11;
    @autoreleasepool {
        [pass endEncoding];
        pass = nil;
        // The pictures it shows were given before it, and arrive before it.
        send_pictures();
        hand_over(&items, frame);
        if (drawable && !g.in_step) [frame presentDrawable:drawable];
        [frame commit];
        if (drawable && g.in_step) {
            // Shown by the same change that gives the window its new size.
            [frame waitUntilScheduled];
            [drawable present];
        }
        g.shown_w = g.w;
        g.shown_h = g.h;
        drop_frame();
        window_presented();
    }
    return 0;
}

extern "C" size_t sp_gfx_picture(uint8_t *out, size_t room) {
    // What is on a screen cannot be read back; only hidden windows are looked at.
    if (!hidden_frame || !g.shown_w) return 0;
    size_t row = (size_t)g.shown_w * 4, need = row * (size_t)g.shown_h;
    if (room < need) return need;
    @autoreleasepool {
        id<MTLBuffer> back = [card.device newBufferWithLength:need options:MTLResourceStorageModeShared];
        if (!back) return 0;
        id<MTLCommandBuffer> b = [card.queue commandBuffer];
        id<MTLBlitCommandEncoder> read = [b blitCommandEncoder];
        [read copyFromTexture:hidden_frame sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
                   sourceSize:MTLSizeMake((NSUInteger)g.shown_w, (NSUInteger)g.shown_h, 1) toBuffer:back
            destinationOffset:0 destinationBytesPerRow:row destinationBytesPerImage:need];
        [read endEncoding];
        [b commit];
        [b waitUntilCompleted];
        if (b.status != MTLCommandBufferStatusCompleted) return 0;
        const uint8_t *from = (const uint8_t *)back.contents;
        for (size_t i = 0; i < need; i += 4) {
            out[i] = from[i + 2];
            out[i + 1] = from[i + 1];
            out[i + 2] = from[i];
            out[i + 3] = from[i + 3];
        }
    }
    return need;
}
