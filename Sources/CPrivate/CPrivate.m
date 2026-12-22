#import "CPrivate.h"
#include <dlfcn.h>

__attribute__((constructor)) static void DD_LoadFrameworks(void) {
    dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY);
    dlopen("/System/Library/PrivateFrameworks/MonitorPanel.framework/MonitorPanel", RTLD_LAZY);
    dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
}

#define DD_SYM(type, name) static type fn = NULL; if (!fn) fn = (type)dlsym(RTLD_DEFAULT, name);

// ---------------------------------------------------------------- enable/disable
typedef CGError (*CfgEnabledFn)(CGDisplayConfigRef, CGDirectDisplayID, bool);
bool DD_HasDisplayEnableAPI(void) { DD_SYM(CfgEnabledFn, "CGSConfigureDisplayEnabled"); return fn != NULL; }
CGError DD_ConfigureDisplayEnabled(CGDisplayConfigRef config, CGDirectDisplayID display, bool enabled) {
    DD_SYM(CfgEnabledFn, "CGSConfigureDisplayEnabled");
    return fn ? fn(config, display, enabled) : kCGErrorNotImplemented;
}

// ---------------------------------------------------------------- brightness
typedef bool (*CanFn)(CGDirectDisplayID);
typedef int (*GetFn)(CGDirectDisplayID, float *);
typedef int (*SetFn)(CGDirectDisplayID, float);
bool DD_CanChangeBrightness(CGDirectDisplayID d) { DD_SYM(CanFn, "DisplayServicesCanChangeBrightness"); return fn ? fn(d) : false; }
bool DD_GetBrightness(CGDirectDisplayID d, float *v) { DD_SYM(GetFn, "DisplayServicesGetBrightness"); return fn ? fn(d, v) == 0 : false; }
bool DD_SetBrightness(CGDirectDisplayID d, float v) { DD_SYM(SetFn, "DisplayServicesSetBrightness"); return fn ? fn(d, v) == 0 : false; }

// ---------------------------------------------------------------- DDC
typedef CFTypeRef (*AVCreateFn)(CFAllocatorRef, io_service_t);
typedef IOReturn (*AVI2CFn)(CFTypeRef, uint32_t, uint32_t, void *, uint32_t);
CFTypeRef DD_AVServiceCreate(io_service_t s) { DD_SYM(AVCreateFn, "IOAVServiceCreateWithService"); return fn ? fn(kCFAllocatorDefault, s) : NULL; }
IOReturn DD_AVServiceWriteI2C(CFTypeRef s, uint32_t c, uint32_t o, void *b, uint32_t l) { DD_SYM(AVI2CFn, "IOAVServiceWriteI2C"); return fn ? fn(s, c, o, b, l) : kIOReturnUnsupported; }
IOReturn DD_AVServiceReadI2C(CFTypeRef s, uint32_t c, uint32_t o, void *b, uint32_t l) { DD_SYM(AVI2CFn, "IOAVServiceReadI2C"); return fn ? fn(s, c, o, b, l) : kIOReturnUnsupported; }

// ---------------------------------------------------------------- rotation
@protocol DDMPDisplayMgr <NSObject>
- (id)displayWithID:(int)displayID;
@end
@protocol DDMPDisplay <NSObject>
- (int)orientation;
- (void)setOrientation:(int)orientation;
- (BOOL)canChangeOrientation;
@end

static id DD_MPManager(void) {
    static id mgr = nil;
    if (!mgr) {
        Class c = NSClassFromString(@"MPDisplayMgr");
        if (!c) return nil;
        mgr = [c respondsToSelector:@selector(sharedMgr)] ? [c performSelector:@selector(sharedMgr)] : [[c alloc] init];
    }
    return mgr;
}
static id<DDMPDisplay> DD_MPDisplay(CGDirectDisplayID d) {
    id<DDMPDisplayMgr> m = DD_MPManager();
    if (![m respondsToSelector:@selector(displayWithID:)]) return nil;
    return [m displayWithID:(int)d];
}
bool DD_CanRotate(CGDirectDisplayID d) {
    id<DDMPDisplay> disp = DD_MPDisplay(d);
    return disp && [disp respondsToSelector:@selector(canChangeOrientation)] && [disp canChangeOrientation];
}
int DD_GetRotation(CGDirectDisplayID d) { return (int)CGDisplayRotation(d); }
bool DD_SetRotation(CGDirectDisplayID d, int degrees) {
    id<DDMPDisplay> disp = DD_MPDisplay(d);
    if (!disp || ![disp respondsToSelector:@selector(setOrientation:)]) return false;
    [disp setOrientation:degrees];
    return true;
}

// ---------------------------------------------------------------- virtual displays
@interface CGVirtualDisplayDescriptor : NSObject
@property (retain, nonatomic) dispatch_queue_t queue;
@property (retain, nonatomic) NSString *name;
@property (nonatomic) unsigned int maxPixelsHigh;
@property (nonatomic) unsigned int maxPixelsWide;
@property (nonatomic) CGSize sizeInMillimeters;
@property (nonatomic) unsigned int serialNum;
@property (nonatomic) unsigned int productID;
@property (nonatomic) unsigned int vendorID;
@property (copy, nonatomic) void (^terminationHandler)(id, id);
@end
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)refreshRate;
@end
@interface CGVirtualDisplaySettings : NSObject
@property (nonatomic) unsigned int hiDPI;
@property (retain, nonatomic) NSArray *modes;
@end
@interface CGVirtualDisplay : NSObject
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@property (readonly, nonatomic) unsigned int displayID;
@end

@implementation DDVirtualDisplay {
    id _display; // CGVirtualDisplay; released => display disappears
    NSString *_name;
}
- (instancetype)initWithName:(NSString *)name pixelWidth:(unsigned int)w pixelHeight:(unsigned int)h
                 refreshRate:(double)hz hiDPI:(BOOL)hiDPI serial:(unsigned int)serial {
    Class descC = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class dispC = NSClassFromString(@"CGVirtualDisplay");
    Class setC = NSClassFromString(@"CGVirtualDisplaySettings");
    Class modeC = NSClassFromString(@"CGVirtualDisplayMode");
    if (!descC || !dispC || !setC || !modeC) return nil;
    if ((self = [super init])) {
        _name = [name copy];
        CGVirtualDisplayDescriptor *desc = [[descC alloc] init];
        desc.queue = dispatch_get_main_queue();
        desc.name = name;
        desc.maxPixelsWide = w;
        desc.maxPixelsHigh = h;
        double dpi = hiDPI ? 218.0 : 109.0;
        desc.sizeInMillimeters = CGSizeMake(w / dpi * 25.4, h / dpi * 25.4);
        desc.vendorID = 0xDDDC;
        desc.productID = 0x1000 + serial;
        desc.serialNum = serial;
        desc.terminationHandler = ^(id a, id b) {};
        _display = [[dispC alloc] initWithDescriptor:desc];
        if (!_display) return nil;

        NSMutableArray *modes = [NSMutableArray array];
        [modes addObject:[[modeC alloc] initWithWidth:w height:h refreshRate:hz]];
        if (hiDPI) {
            // Offer common scaled sizes; the system derives HiDPI variants from these.
            double scales[] = {0.5, 0.5625, 0.625, 0.6667, 0.75, 0.8333};
            for (int i = 0; i < 6; i++) {
                unsigned int sw = ((unsigned int)(w * scales[i])) & ~1u, sh = ((unsigned int)(h * scales[i])) & ~1u;
                [modes addObject:[[modeC alloc] initWithWidth:sw height:sh refreshRate:hz]];
            }
        }
        CGVirtualDisplaySettings *settings = [[setC alloc] init];
        settings.hiDPI = hiDPI ? 1 : 0;
        settings.modes = modes;
        if (![_display applySettings:settings]) return nil;
    }
    return self;
}
- (CGDirectDisplayID)displayID { return [_display displayID]; }
- (NSString *)name { return _name; }
@end
