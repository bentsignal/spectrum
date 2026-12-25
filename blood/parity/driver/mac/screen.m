// A screen of its own for the comparison on a Mac without one worth the name: a Retina screen of
// WIDE by TALL points, which becomes the main one for as long as this program runs. The classes are
// CoreGraphics' own but not in its headers; Chromium's tests make their screens the same way.
//   clang -fobjc-arc -framework Foundation -framework CoreGraphics screen.m -o screen && ./screen 1920 1200 2
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

@interface CGVirtualDisplayDescriptor : NSObject
@property(nonatomic, strong) dispatch_queue_t queue;
@property(nonatomic, strong) NSString *name;
@property(nonatomic) CGPoint whitePoint, redPrimary, greenPrimary, bluePrimary;
@property(nonatomic) unsigned int maxPixelsWide, maxPixelsHigh, vendorID, productID, serialNum;
@property(nonatomic) CGSize sizeInMillimeters;
@end
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)rate;
@end
@interface CGVirtualDisplaySettings : NSObject
@property(nonatomic, strong) NSArray *modes;
@property(nonatomic) unsigned int hiDPI;
@end
@interface CGVirtualDisplay : NSObject
@property(nonatomic, readonly) CGDirectDisplayID displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        unsigned int wide = argc > 1 ? atoi(argv[1]) : 1920, tall = argc > 2 ? atoi(argv[2]) : 1200;
        unsigned int sharp = argc > 3 ? atoi(argv[3]) : 2;
        CGDirectDisplayID before = CGMainDisplayID();
        CGVirtualDisplayDescriptor *d = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
        d.queue = dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0);
        d.name = @"Comparison";
        // sRGB, so that no colors change on their way.
        d.whitePoint = CGPointMake(0.3127, 0.3290);
        d.redPrimary = CGPointMake(0.64, 0.33);
        d.greenPrimary = CGPointMake(0.30, 0.60);
        d.bluePrimary = CGPointMake(0.15, 0.06);
        d.maxPixelsWide = wide * sharp;
        d.maxPixelsHigh = tall * sharp;
        d.sizeInMillimeters = CGSizeMake(wide * 0.2, tall * 0.2);
        d.vendorID = 0x3456;
        d.productID = 0x1234;
        d.serialNum = 1;
        static CGVirtualDisplay *screen;
        screen = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:d];
        CGVirtualDisplaySettings *s = [NSClassFromString(@"CGVirtualDisplaySettings") new];
        s.hiDPI = sharp > 1;
        s.modes = @[[[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:wide height:tall refreshRate:60]];
        if (!screen || ![screen applySettings:s]) {
            fprintf(stderr, "no screen could be made\n");
            return 1;
        }
        CGDirectDisplayID made = screen.displayID;
        for (int i = 0; i < 50 && !CGDisplayIsActive(made); i++) usleep(100000);
        CGDisplayConfigRef change;
        CGBeginDisplayConfiguration(&change);
        CGConfigureDisplayOrigin(change, made, 0, 0);
        CGConfigureDisplayOrigin(change, before, (int32_t)wide, 0);
        CGError wrong = CGCompleteDisplayConfiguration(change, kCGConfigureForSession);
        sleep(1);
        CGDirectDisplayID all[8];
        uint32_t count = 0;
        CGGetActiveDisplayList(8, all, &count);
        for (uint32_t i = 0; i < count; i++) {
            CGRect r = CGDisplayBounds(all[i]);
            CGDisplayModeRef m = CGDisplayCopyDisplayMode(all[i]);
            printf("screen %u%s at %g,%g, %g by %g points, %zu by %zu pixels\n", all[i],
                   all[i] == CGMainDisplayID() ? " (main)" : "", r.origin.x, r.origin.y, r.size.width, r.size.height,
                   CGDisplayModeGetPixelWidth(m), CGDisplayModeGetPixelHeight(m));
            CGDisplayModeRelease(m);
        }
        printf(wrong || CGMainDisplayID() != made ? "not the main screen: %d\n" : "ready\n", wrong);
        fflush(stdout);
        for (;;) sleep(1000);
    }
}
