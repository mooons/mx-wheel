// MX Wheel applies a per-service curve without opening any input device.
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/hidsystem/IOHIDEventSystemClient.h>
#import <IOKit/hidsystem/IOHIDServiceClient.h>
#import <IOKit/hid/IOHIDProperties.h>
#import <IOKit/hid/IOHIDKeys.h>
#import <xpc/xpc.h>
#include <sys/sysctl.h>

typedef NS_ENUM(int, Action) { Inspect, Apply, Reset };
static NSString *const curveKey = @kHIDScrollAccelParametricCurvesKey;
static NSString *const scrollType = @kIOHIDMouseScrollAccelerationKey;
static NSString *const pointerType = @kIOHIDMouseAccelerationType;

// IOHIDScrollAccelerator uses gain * (96 / 67) * rate / resolution * ~0.1.
// Use the tested three lines per reported wheel unit. All values are 16.16.
// macOS defaults to 67 Hz when the scroll report rate is missing or zero.
static NSNumber *wheelGain(NSDictionary *d) {
    NSNumber *resolution = d[@"HIDScrollResolutionY"] ?: d[@"HIDScrollResolution"];
    NSNumber *rate = d[@"HIDScrollReportRate"] ?: @0;
    if (![resolution isKindOfClass:NSNumber.class] || ![rate isKindOfClass:NSNumber.class]) return nil;
    double res = resolution.doubleValue, hz = rate.doubleValue;
    if (!(res > 0 && res <= INT32_MAX && hz >= 0 && hz <= INT32_MAX)) return nil;
    if (hz == 0) hz = 67.0 * 65536;
    double gain = -res * (30.0 / 96.0) * (67.0 * 65536 / hz);
    if (gain < -INT32_MAX || gain > -0.5) return nil;
    return @(llround(gain));
}

static NSArray *wheelCurve(NSNumber *gain) {
    return @[@{@"HIDAccelIndex": @0, @"HIDAccelGainLinear": gain}];
}

static BOOL nonempty(id value) {
    return value && ![value isEqual:@[]];
}

// Some built-in trackpads and composite USB receivers both expose mouse usage.
static NSString *excludeReason(NSDictionary *d) {
    if (![d[@"HIDScrollAccelerationType"] isEqual:scrollType]) return @"different scroll driver";
    if ([d[@"Built-In"] boolValue] || [d[@"SupportsGestureScrolling"] boolValue] ||
        [d[@"HIDPointerAccelerationType"] isEqual:@"HIDTrackpadAcceleration"]) return @"trackpad or built-in device";
    BOOL mouse = [d[@"PrimaryUsagePage"] isEqual:@1] && [d[@"PrimaryUsage"] isEqual:@2];
    for (NSDictionary *pair in d[@"DeviceUsagePairs"]) {
        if ([pair[@"DeviceUsagePage"] isEqual:@13] && [pair[@"DeviceUsage"] isEqual:@5]) return @"touchpad";
        if ([pair[@"DeviceUsagePage"] isEqual:@1] && [pair[@"DeviceUsage"] isEqual:@2]) mouse = YES;
    }
    if (!mouse) return @"no mouse collection";
    if ([d[@"HIDSupportsScrollAcceleration"] isEqual:@NO] ||
        [d[@"HIDScrollAccelerationAlgorithm"] isEqual:@(kIOHIDAccelerationAlgorithmTypeTable)])
        return @"driver does not use parametric scrolling";
    if (!wheelGain(d)) return @"unusable scroll resolution or rate";
    return nil;
}

static id setting(IOHIDServiceClientRef service, NSString *key) {
    return CFBridgingRelease(IOHIDServiceClientCopyProperty(service, (__bridge CFStringRef)key));
}

static id registry(io_service_t entry, NSString *key) {
    return CFBridgingRelease(IORegistryEntryCreateCFProperty(entry, (__bridge CFStringRef)key, NULL, 0));
}

static BOOL setNumber(IOHIDServiceClientRef service, NSString *key, NSNumber *n) {
    return IOHIDServiceClientSetProperty(service, (__bridge CFStringRef)key, (__bridge CFNumberRef)n)
        && [setting(service, key) isEqual:n];
}

static BOOL setCurve(IOHIDServiceClientRef service, io_service_t entry, NSArray *curve, NSNumber *speed) {
    if (IORegistryEntrySetCFProperty(entry, (__bridge CFStringRef)curveKey, (__bridge CFArrayRef)curve)
        != KERN_SUCCESS) return NO;
    // Re-submit the existing slider value to reload this service's filter.
    return setNumber(service, scrollType, speed)
        && [registry(entry, @"HIDEventServiceProperties")[curveKey] isEqual:curve];
}

static BOOL configureOne(IOHIDServiceClientRef service, io_service_t entry, NSString *key,
                         NSMutableDictionary *saved, Action action) {
    NSString *product = setting(service, @"Product") ?: @"Mouse";
    const char *name = product.description.UTF8String;
    NSDictionary *properties = registry(entry, @"HIDEventServiceProperties");
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (NSString *field in @[@"HIDScrollAccelerationType", @"HIDPointerAccelerationType", @"Built-In",
                             @"PrimaryUsagePage", @"PrimaryUsage", @"DeviceUsagePairs", @"SupportsGestureScrolling",
                             @"HIDSupportsScrollAcceleration", @"HIDScrollAccelerationAlgorithm",
                             @"HIDScrollResolutionY", @"HIDScrollResolution", @"HIDScrollReportRate"]) {
        d[field] = setting(service, field) ?: properties[field] ?: registry(entry, field);
    }
    NSString *reason = excludeReason(d);
    NSNumber *gain = wheelGain(d);
    NSArray *target = gain ? wheelCurve(gain) : nil;
    NSArray *old = properties[curveKey];
    NSDictionary *prior = saved[key];
    if (prior && (![prior isKindOfClass:NSDictionary.class] ||
                  ![prior[@"gain"] isKindOfClass:NSNumber.class] ||
                  (prior[@"pointer"] && ![prior[@"pointer"] isKindOfClass:NSNumber.class]))) {
        fprintf(stderr, "%s: invalid restore record\n", name);
        return NO;
    }
    // Never claim a pre-existing curve just because it happens to match our gain.
    BOOL ours = prior && [old isEqual:wheelCurve(prior[@"gain"])];
    if (action == Reset && !prior) return YES;
    if (!reason && action != Reset && ((nonempty(old) && !ours) || nonempty(registry(entry, curveKey)) ||
                    nonempty(properties[@"UserScrollAccelCurvesKey"]))) reason = @"existing custom curve";
    if (reason) {
        printf("%s: skipped (%s)\n", name, reason.UTF8String);
        return action != Reset;
    }
    NSNumber *speed = setting(service, scrollType);
    NSNumber *pointer = setting(service, pointerType);
    if (action == Inspect) {
        printf("%s: %s, gain %lld, pointer acceleration %s\n", name,
               [old isEqual:target] ? "inverted, 3 lines per wheel unit" : "inactive",
               gain.longLongValue, pointer.description.UTF8String ?: "unavailable");
        return YES;
    }
    // If another utility replaced our curve, reset only our pointer setting.
    BOOL changeCurve = action == Apply || ours;
    if (changeCurve && (![speed isKindOfClass:NSNumber.class] || speed.intValue < 0)) {
        fprintf(stderr, "%s: scroll acceleration unavailable\n", name);
        return NO;
    }
    BOOL canAdjustPointer = [pointer isKindOfClass:NSNumber.class] &&
                            [d[@"HIDPointerAccelerationType"] isEqual:pointerType];
    NSNumber *desiredPointer = action == Apply ? @(-1) : prior[@"pointer"];
    BOOL changePointer = canAdjustPointer && desiredPointer && ![pointer isEqual:desiredPointer] &&
                         (action == Apply || [pointer isEqual:@(-1)]);
    NSArray *desired = action == Apply ? target : @[];
    BOOL ok = !changeCurve || setCurve(service, entry, desired, speed);
    BOOL pointerAttempted = ok && changePointer;
    if (pointerAttempted) ok = setNumber(service, pointerType, desiredPointer);
    if (!ok) {
        // A failure on one device must not interrupt the others.
        if (pointerAttempted) setNumber(service, pointerType, pointer);
        if (changeCurve && [registry(entry, @"HIDEventServiceProperties")[curveKey] isEqual:desired])
            setCurve(service, entry, old ?: @[], speed);
        fprintf(stderr, "%s: could not verify update\n", name);
        return NO;
    }
    if (action == Apply) {
        NSMutableDictionary *record = [@{@"gain":gain} mutableCopy];
        NSNumber *original = changePointer ? pointer : prior[@"pointer"];
        if (original) record[@"pointer"] = original;
        saved[key] = record;
    } else {
        [saved removeObjectForKey:key];
    }
    printf("%s: %s\n", name, action == Apply ? "inverted, 3 lines per wheel unit" : "MX Wheel settings removed");
    return YES;
}

// Registry IDs are unique within a boot. Remember previous pointer settings
// only for connected services, without saving device names or serial numbers.
static int configure(Action action) {
    char boot[64] = {0};
    size_t length = sizeof boot;
    if (sysctlbyname("kern.bootsessionuuid", boot, &length, NULL, 0)) return 1;
    NSString *folder = NSBundle.mainBundle.executablePath.stringByDeletingLastPathComponent;
    NSString *file = [folder stringByAppendingPathComponent:@"connections.plist"];
    NSDictionary *previous = [NSDictionary dictionaryWithContentsOfFile:file];
    NSFileManager *fs = NSFileManager.defaultManager;
    if (!previous && [fs fileExistsAtPath:file]) {
        fprintf(stderr, "Could not read connections.plist. Leaving devices unchanged.\n");
        return 1;
    }
    if (action != Inspect && ![fs isWritableFileAtPath:folder]) {
        fprintf(stderr, "Cannot save restore settings in %s\n", folder.fileSystemRepresentation);
        return 1;
    }
    if (!previous) previous = @{};
    NSMutableDictionary *saved = [NSMutableDictionary dictionary];
    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreateSimpleClient(NULL);
    if (!client) return 1;
    NSArray *services = CFBridgingRelease(IOHIDEventSystemClientCopyServices(client));
    BOOL ok = services != nil;
    unsigned count = 0;
    for (id obj in services) {
        IOHIDServiceClientRef service = (__bridge IOHIDServiceClientRef)obj;
        NSString *type = setting(service, @"HIDScrollAccelerationType");
        if (![type isEqual:scrollType]) {
            if (action == Inspect && [type isEqual:@"HIDTrackpadScrollAcceleration"])
                printf("%s: skipped (trackpad)\n", [setting(service, @"Product") description].UTF8String ?: "Trackpad");
            continue;
        }
        count++;
        NSNumber *rid = (__bridge NSNumber *)IOHIDServiceClientGetRegistryID(service);
        if (!rid) { ok = NO; continue; }
        NSString *key = [NSString stringWithFormat:@"%s-%@", boot, rid];
        saved[key] = previous[key];
        io_service_t entry = IOServiceGetMatchingService(kIOMainPortDefault,
                                                        IORegistryEntryIDMatching(rid.unsignedLongLongValue));
        if (!entry) { ok = NO; continue; }
        if (!configureOne(service, entry, key, saved, action)) ok = NO;
        IOObjectRelease(entry);
    }
    CFRelease(client);
    if (action != Inspect && services && ![saved isEqual:previous] && ![saved writeToFile:file atomically:YES]) {
        fprintf(stderr, "Could not save mouse restore settings\n");
        ok = NO;
    }
    if (!count && action == Inspect) puts("No mouse scroll services connected.");
    return !ok ? 1 : count ? 0 : 2;
}

#ifndef WHEEL_TEST
int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc == 2 && !strcmp(argv[1], "agent")) {
            dispatch_semaphore_t attached = dispatch_semaphore_create(0);
            xpc_set_event_stream_handler("com.apple.iokit.matching", NULL, ^(xpc_object_t event) {
                dispatch_semaphore_signal(attached);
            });
            // Coalesce arrivals and let the HID service finish setting up.
            int rc = 2;
            for (int attempt = 0; attempt < 5; attempt++) {
                while (!dispatch_semaphore_wait(attached, dispatch_time(DISPATCH_TIME_NOW, 750*NSEC_PER_MSEC))) {}
                rc = configure(Apply);
                if (!rc && dispatch_semaphore_wait(attached, dispatch_time(DISPATCH_TIME_NOW, 150*NSEC_PER_MSEC))) break;
            }
            return rc == 2 ? 0 : rc;
        }
        if (argc == 2 && !strcmp(argv[1], "apply")) return configure(Apply);
        if (argc == 2 && !strcmp(argv[1], "status")) return configure(Inspect);
        if (argc == 2 && !strcmp(argv[1], "reset")) return configure(Reset);
        fprintf(stderr,"Usage: mx-wheel status | apply | reset | agent\n");
        return 64;
    }
}
#endif
