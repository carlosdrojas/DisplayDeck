#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <IOKit/IOKitLib.h>

NS_ASSUME_NONNULL_BEGIN

// --- Display connect / disconnect (SkyLight) ---
bool DD_HasDisplayEnableAPI(void);
CGError DD_ConfigureDisplayEnabled(CGDisplayConfigRef config, CGDirectDisplayID display, bool enabled);

// --- Native brightness (DisplayServices: built-in & Apple displays) ---
bool DD_CanChangeBrightness(CGDirectDisplayID display);
bool DD_GetBrightness(CGDirectDisplayID display, float *outValue);
bool DD_SetBrightness(CGDirectDisplayID display, float value);

// --- DDC/CI over IOAVService (Apple Silicon external displays) ---
CFTypeRef _Nullable DD_AVServiceCreate(io_service_t service) CF_RETURNS_RETAINED;
IOReturn DD_AVServiceWriteI2C(CFTypeRef service, uint32_t chip, uint32_t offset, void *buffer, uint32_t length);
IOReturn DD_AVServiceReadI2C(CFTypeRef service, uint32_t chip, uint32_t offset, void *buffer, uint32_t length);

// --- Rotation (MonitorPanel) ---
bool DD_CanRotate(CGDirectDisplayID display);
int DD_GetRotation(CGDirectDisplayID display);
bool DD_SetRotation(CGDirectDisplayID display, int degrees);

// --- Virtual displays (CGVirtualDisplay) ---
@interface DDVirtualDisplay : NSObject
- (nullable instancetype)initWithName:(NSString *)name
                           pixelWidth:(unsigned int)pixelWidth
                          pixelHeight:(unsigned int)pixelHeight
                          refreshRate:(double)refreshRate
                                hiDPI:(BOOL)hiDPI
                               serial:(unsigned int)serial;
@property (nonatomic, readonly) CGDirectDisplayID displayID;
@property (nonatomic, readonly) NSString *name;
@end

NS_ASSUME_NONNULL_END
