// Run with make test. Only simulated HID services are used.
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/hidsystem/IOHIDEventSystemClient.h>
#import <IOKit/hidsystem/IOHIDServiceClient.h>
#import <IOKit/hid/IOHIDProperties.h>
#import <IOKit/hid/IOHIDKeys.h>
#import <assert.h>

static NSMutableDictionary *device;
static NSMutableDictionary *overrides;
static BOOL rejectPointer;
static unsigned writes;
static CFTypeRef fakeRead(NSString *key) CF_RETURNS_RETAINED {
    return CFBridgingRetain(device[key]);
}
static BOOL fakeSet(NSString *key,id value) {
    if (rejectPointer && [key isEqual:@"HIDMouseAcceleration"] && [value isEqual:@(-1)]) return NO;
    writes++;
    device[key]=value;
    return YES;
}
static IOReturn fakeCurve(NSString *key,id value) {
    writes++;
    overrides[key]=value;
    return KERN_SUCCESS;
}
#define IOHIDServiceClientCopyProperty(s,k) fakeRead((__bridge NSString *)(k))
#define IORegistryEntryCreateCFProperty(e,k,a,b) fakeRead((__bridge NSString *)(k))
#define IOHIDServiceClientSetProperty(s,k,v) fakeSet((__bridge NSString *)(k),(__bridge id)(v))
#define IORegistryEntrySetCFProperty(e,k,v) fakeCurve((__bridge NSString *)(k),(__bridge id)(v))
#define WHEEL_TEST
#import "../src/mx-wheel.m"

int main(void) {
    @autoreleasepool {
        (void)configure;
        // Synthetic 16.16 settings for the simulated device.
        NSNumber *scrollSpeed = @(1 << 15);
        NSNumber *pointerSpeed = @(1 << 16);
        NSDictionary *usb = @{@"PrimaryUsagePage":@1, @"PrimaryUsage":@2, @"Transport":@"USB",
            @"HIDScrollAccelerationType":scrollType, @"HIDPointerAccelerationType":pointerType,
            scrollType:scrollSpeed, pointerType:pointerSpeed, @"Product":@"Simulated mouse",
            @"HIDScrollResolution":@(8<<16)};
        assert(!excludeReason(usb));
        assert([wheelGain(usb) isEqual:@(-163840)]);
        for (int r=1;r<=400;r+=3) {
            for (int hz=20;hz<=1000;hz+=23) {
                NSNumber *g=wheelGain(@{@"HIDScrollResolution":@(r<<16),@"HIDScrollReportRate":@(hz<<16)});
                double lines=g.doubleValue/65536*96/67*hz/r*(6554.0/65536);
                assert(fabs(lines+3) < 0.002);
            }
        }
        assert(!wheelGain(@{}));
        assert(!wheelGain(@{@"HIDScrollResolution":@0}));
        assert(!wheelGain(@{@"HIDScrollResolution":@(-5)}));
        assert(!wheelGain(@{@"HIDScrollResolution":@(8<<16),@"HIDScrollReportRate":@1}));
        assert([wheelGain(@{@"HIDScrollResolution":@(8<<16),@"HIDScrollResolutionY":@(12<<16),
                            @"HIDScrollReportRate":@0}) isEqual:@(-245760)]);
        NSMutableDictionary *saved=[NSMutableDictionary dictionary];
        device=[usb mutableCopy];
        overrides=[NSMutableDictionary dictionary];
        device[@"HIDEventServiceProperties"]=overrides;
        assert(configureOne(NULL,1,@"first",saved,Apply));
        assert([device[pointerType] isEqual:@(-1)]);
        assert([overrides[curveKey] isEqual:wheelCurve(@(-163840))]);
        assert([device[scrollType] isEqual:scrollSpeed]);
        assert(configureOne(NULL,1,@"first",saved,Apply));
        assert(configureOne(NULL,1,@"first",saved,Reset));
        assert([device[pointerType] isEqual:pointerSpeed] && [overrides[curveKey] isEqual:@[]]);
        assert(saved.count==0);
        // Preserve external changes made after installation, independently per setting.
        assert(configureOne(NULL,1,@"first",saved,Apply));
        overrides[curveKey]=wheelCurve(@1234);
        assert(configureOne(NULL,1,@"first",saved,Reset));
        assert([overrides[curveKey] isEqual:wheelCurve(@1234)] && [device[pointerType] isEqual:pointerSpeed]);
        overrides[curveKey]=@[];
        assert(configureOne(NULL,1,@"first",saved,Apply));
        device[pointerType]=@42000;
        assert(configureOne(NULL,1,@"first",saved,Reset));
        assert([device[pointerType] isEqual:@42000] && [overrides[curveKey] isEqual:@[]]);
        writes=0;
        for (NSDictionary *patch in @[@{@"HIDScrollAccelerationType":@"HIDTrackpadScrollAcceleration"},
                 @{@"Built-In":@YES}, @{@"PrimaryUsage":@6}, @{@"HIDSupportsScrollAcceleration":@NO},
                 @{@"HIDPointerAccelerationType":@"HIDTrackpadAcceleration"},
                 @{@"SupportsGestureScrolling":@YES}, @{@"HIDScrollAccelerationAlgorithm":@0},
                 @{@"HIDScrollResolution":@0}, @{@"HIDScrollAccelCurves":@[@{}]},
                 @{@"DeviceUsagePairs":@[@{@"DeviceUsagePage":@13,@"DeviceUsage":@5}]}]) {
            device = [usb mutableCopy];
            [device addEntriesFromDictionary:patch];
            assert(configureOne(NULL,1,@"skip",saved,Apply));
            assert(writes==0);
        }
        device=[usb mutableCopy]; device[@"HIDEventServiceProperties"]=overrides;
        overrides[curveKey]=wheelCurve(@1234);
        assert(configureOne(NULL,1,@"other",saved,Apply));
        assert(configureOne(NULL,1,@"other",saved,Reset));
        assert(writes==0);
        overrides[curveKey]=wheelCurve(@(-163840));
        assert(configureOne(NULL,1,@"same",saved,Apply));
        assert(configureOne(NULL,1,@"same",saved,Reset));
        assert(writes==0 && saved.count==0);
        overrides[curveKey]=@[];
        fprintf(stderr, "Testing rollback after a simulated write failure (one warning expected)\n");
        rejectPointer=YES;
        assert(!configureOne(NULL,1,@"failed",saved,Apply));
        assert([overrides[curveKey] isEqual:@[]] && saved.count==0);
        rejectPointer=NO;
        device[@"PrimaryUsage"]=@6;
        device[@"DeviceUsagePairs"]=@[@{@"DeviceUsagePage":@1,@"DeviceUsage":@2}];
        device[@"HIDScrollResolution"]=@(18<<16);
        assert(configureOne(NULL,1,@"receiver",saved,Apply));
        assert([overrides[curveKey] isEqual:wheelCurve(@(-368640))]);
        device=[usb mutableCopy]; device[@"Transport"]=@"Bluetooth"; device[@"HIDScrollResolution"]=@(6<<16);
        overrides=[NSMutableDictionary dictionary]; device[@"HIDEventServiceProperties"]=overrides;
        assert(configureOne(NULL,1,@"bt",saved,Apply));
        assert([overrides[curveKey] isEqual:wheelCurve(@(-122880))] && saved.count==2);
        puts("All simulated wheel tests passed.");
    }
}
