//
//  RFPStore.m
//  RFPCore
//

#import "RFPStore.h"
#import <CommonCrypto/CommonDigest.h>
#import <sys/time.h>

static NSString *const kStateRelPath = @"Library/.rfpstate_v1.plist";

#pragma mark - random helpers

static NSString *RFPFill(NSString *set, NSUInteger len) {
    if (set.length == 0) return @"";
    NSMutableString *s = [NSMutableString stringWithCapacity:len];
    for (NSUInteger i = 0; i < len; i++) {
        unichar c = [set characterAtIndex:arc4random_uniform((uint32_t)set.length)];
        [s appendFormat:@"%C", c];
    }
    return s;
}

static NSString *RFPHexFromBytes(const uint8_t *bytes, NSUInteger len, BOOL upper) {
    NSMutableString *s = [NSMutableString stringWithCapacity:len * 2];
    for (NSUInteger i = 0; i < len; i++) {
        [s appendFormat:(upper ? @"%02X" : @"%02x"), bytes[i]];
    }
    return s;
}

static NSString *RFPMac(void) {
    static NSArray<NSString *> *ouis;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        ouis = @[@"a4:83:e7", @"f0:18:98", @"9c:35:eb", @"dc:a9:04",
                 @"70:3e:ac", @"8c:85:90", @"30:63:6b", @"04:d3:cf",
                 @"b8:17:c2", @"3c:15:c2"];
    });
    NSString *oui = ouis[arc4random_uniform((uint32_t)ouis.count)];
    return [NSString stringWithFormat:@"%@:%02x:%02x:%02x", oui,
            arc4random_uniform(256), arc4random_uniform(256), arc4random_uniform(256)];
}

// 15 digits, Luhn-valid (check digit at the end, double every odd index)
static NSString *RFPIMEI(void) {
    NSMutableString *s = [NSMutableString stringWithString:@"35391805"];
    for (int i = 0; i < 6; i++) [s appendFormat:@"%u", arc4random_uniform(10)];
    int sum = 0;
    for (NSUInteger i = 0; i < s.length; i++) {
        int d = (int)([s characterAtIndex:i] - '0');
        if (i % 2 == 1) { d *= 2; if (d > 9) d -= 9; }
        sum += d;
    }
    int cd = (10 - (sum % 10)) % 10;
    [s appendFormat:@"%d", cd];
    return s;
}

#pragma mark - store

@interface RFPStore () {
    NSMutableDictionary *_state;
    NSMutableDictionary<NSString *, NSString *> *_realCache;
}
@end

@implementation RFPStore

+ (instancetype)shared {
    static RFPStore *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[RFPStore alloc] init]; });
    return s;
}

- (instancetype)init {
    if ((self = [super init])) {
        _state = [NSMutableDictionary dictionary];
        _realCache = [NSMutableDictionary dictionary];
        [self reload];
    }
    return self;
}

- (NSString *)statePath {
    return [NSHomeDirectory() stringByAppendingPathComponent:kStateRelPath];
}

- (void)reload {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:[self statePath]];
    if ([d isKindOfClass:[NSDictionary class]] && d.count) {
        _state = [d mutableCopy];
    }
    if (!_state[@"enabled"])    _state[@"enabled"] = @YES;
    if (!_state[@"allowAny"])   _state[@"allowAny"] = @NO;
    [self regenerateIfNeeded];
}

- (void)save {
    @try {
        NSString *p = [self statePath];
        NSString *dir = [p stringByDeletingLastPathComponent];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:NULL];
        [_state writeToFile:p atomically:YES];
    } @catch (__unused NSException *e) {
        // never let persistence break the host app
    }
}

#pragma mark - switches

- (BOOL)enabled { return [_state[@"enabled"] boolValue]; }
- (void)setEnabled:(BOOL)b { _state[@"enabled"] = @(b); [self save]; }

- (BOOL)allowAnyModel { return [_state[@"allowAny"] boolValue]; }
- (void)setAllowAnyModel:(BOOL)b {
    _state[@"allowAny"] = @(b);
    [self save];
    [self regenerate];
}

- (void)withSimulationDisabled:(void (^)(void))block {
    if (!block) return;
    NSNumber *prev = _state[@"enabled"];
    _state[@"enabled"] = @NO;          // memory only, never saved
    @try {
        block();
    } @finally {
        _state[@"enabled"] = prev ?: @YES;
    }
}

- (void)resetAfterWipe {
    // Everything on disk is already gone. Drop it from memory too, without
    // writing a new state file (that would make the container dirty again).
    _state = [NSMutableDictionary dictionary];
    _state[@"enabled"] = @YES;
    _state[@"allowAny"] = @NO;
    [_realCache removeAllObjects];
}

#pragma mark - model pools

// Same-screen pool: every model here uses a 414x736 @3x panel, which is exactly
// what this device really has. Swapping inside this pool keeps hw.machine,
// UIScreen bounds, scale and the marketing name all in agreement - nothing to
// catch. All of them run iOS 15.
- (NSArray<NSDictionary *> *)sameScreenPool {
    return @[
        @{@"pt": @"iPhone9,2",  @"name": @"iPhone 7 Plus",  @"hw": @"N71AP",  @"mem": @(3072), @"cpu": @(2), @"pn": @"MN"},
        @{@"pt": @"iPhone9,4",  @"name": @"iPhone 7 Plus",  @"hw": @"N71MAP", @"mem": @(3072), @"cpu": @(2), @"pn": @"MN"},
        @{@"pt": @"iPhone10,2", @"name": @"iPhone 8 Plus",  @"hw": @"D22AP",  @"mem": @(3072), @"cpu": @(6), @"pn": @"MQ"},
        @{@"pt": @"iPhone8,2",  @"name": @"iPhone 6s Plus", @"hw": @"N66AP",  @"mem": @(2048), @"cpu": @(2), @"pn": @"MK"},
    ];
}

// Wide pool: every recent iPhone. Screen size is NOT faked, so an app that
// cross-checks model vs UIScreen can spot the mismatch. Opt-in only.
- (NSArray<NSDictionary *> *)anyModelPool {
    return @[
        @{@"pt": @"iPhone10,3", @"name": @"iPhone X",          @"hw": @"D22AP",  @"mem": @(3072), @"cpu": @(6), @"pn": @"MQ"},
        @{@"pt": @"iPhone10,6", @"name": @"iPhone X",          @"hw": @"D221AP", @"mem": @(3072), @"cpu": @(6), @"pn": @"MQ"},
        @{@"pt": @"iPhone11,2", @"name": @"iPhone XS",         @"hw": @"D321AP", @"mem": @(4096), @"cpu": @(6), @"pn": @"MT"},
        @{@"pt": @"iPhone11,6", @"name": @"iPhone XS Max",     @"hw": @"D331AP", @"mem": @(4096), @"cpu": @(6), @"pn": @"MT"},
        @{@"pt": @"iPhone11,8", @"name": @"iPhone XR",         @"hw": @"N841AP", @"mem": @(3072), @"cpu": @(6), @"pn": @"MR"},
        @{@"pt": @"iPhone12,1", @"name": @"iPhone 11",         @"hw": @"N104AP", @"mem": @(4096), @"cpu": @(6), @"pn": @"MW"},
        @{@"pt": @"iPhone12,3", @"name": @"iPhone 11 Pro",     @"hw": @"D421AP", @"mem": @(4096), @"cpu": @(6), @"pn": @"MW"},
        @{@"pt": @"iPhone12,5", @"name": @"iPhone 11 Pro Max", @"hw": @"D431AP", @"mem": @(4096), @"cpu": @(6), @"pn": @"MW"},
        @{@"pt": @"iPhone13,2", @"name": @"iPhone 12",         @"hw": @"D53gAP", @"mem": @(4096), @"cpu": @(6), @"pn": @"MG"},
        @{@"pt": @"iPhone13,3", @"name": @"iPhone 12 Pro",     @"hw": @"D53pAP", @"mem": @(6144), @"cpu": @(6), @"pn": @"MG"},
        @{@"pt": @"iPhone14,5", @"name": @"iPhone 13",         @"hw": @"D16AP",  @"mem": @(4096), @"cpu": @(6), @"pn": @"ML"},
        @{@"pt": @"iPhone14,3", @"name": @"iPhone 13 Pro Max", @"hw": @"D63AP",  @"mem": @(6144), @"cpu": @(6), @"pn": @"ML"},
        @{@"pt": @"iPhone15,2", @"name": @"iPhone 14 Pro",     @"hw": @"D73AP",  @"mem": @(6144), @"cpu": @(6), @"pn": @"MP"},
        @{@"pt": @"iPhone16,1", @"name": @"iPhone 15 Pro",     @"hw": @"D83AP",  @"mem": @(8192), @"cpu": @(6), @"pn": @"MU"},
    ];
}

- (NSArray<NSDictionary *> *)modelPool {
    return self.allowAnyModel ? [self anyModelPool] : [self sameScreenPool];
}

#pragma mark - generation

- (void)regenerateIfNeeded {
    if (![_state[@"values"] isKindOfClass:[NSDictionary class]]) {
        [self regenerate];
    }
}

- (void)regenerate {
    NSArray<NSDictionary *> *pool = [self modelPool];
    if (pool.count == 0) return;
    NSDictionary *m = pool[arc4random_uniform((uint32_t)pool.count)];

    NSMutableDictionary *v = [NSMutableDictionary dictionary];

    // --- hardware identity ------------------------------------------------
    v[@"ProductType"]   = m[@"pt"];      // iPhone9,2  (hw.machine)
    v[@"ProductName"]   = m[@"name"];    // iPhone 7 Plus
    v[@"HardwareModel"] = m[@"hw"];      // N71AP       (served as NSData to MobileGestalt)
    v[@"HardwareTarget"] = [(NSString *)m[@"hw"] lowercaseString];   // n71ap (hw.target)
    v[@"Memsize"]       = m[@"mem"];     // MB
    v[@"CPUCount"]      = m[@"cpu"];     // hw.ncpu of that chip

    // --- unit identity ----------------------------------------------------
    NSArray *regions = @[@"ZP", @"LL", @"VN", @"ZA", @"J", @"B", @"X", @"AA"];
    v[@"ModelNumber"] = [NSString stringWithFormat:@"%@%@%@/A",
                         m[@"pn"],
                         RFPFill(@"0123456789ABCDEFGHJKLMNPQRSTUVWXYZ", 3),
                         regions[arc4random_uniform((uint32_t)regions.count)]];

    v[@"SerialNumber"]  = RFPFill(@"ABCDEFGHJKLMNPQRSTUVWXYZ0123456789", 12);
    v[@"MLBSerialNumber"] = RFPFill(@"ABCDEFGHJKLMNPQRSTUVWXYZ0123456789", 17);
    v[@"BatterySerialNumber"] = RFPFill(@"0123456789", 6);

    // UDID string and UDID data MUST come from the same 20 bytes, otherwise
    // an app that asks for both forms sees a contradiction.
    uint8_t raw[20];
    for (int i = 0; i < 20; i++) raw[i] = (uint8_t)arc4random_uniform(256);
    v[@"UniqueDeviceID"] = RFPHexFromBytes(raw, 20, YES);
    v[@"UDIDData"] = [NSData dataWithBytes:raw length:sizeof(raw)];

    v[@"WifiAddress"]        = RFPMac();
    v[@"BluetoothAddress"]   = RFPMac();
    v[@"EthernetMacAddress"] = RFPMac();
    v[@"InternationalMobileEquipmentIdentity"] = RFPIMEI();

    // --- misc -------------------------------------------------------------
    v[@"DeviceName"] = @"iPhone";
    v[@"IDFA"] = [[NSUUID UUID].UUIDString uppercaseString];
    v[@"BootOffset"] = @(3600 + arc4random_uniform(4 * 86400));  // 1h .. 5d
    v[@"CreatedAt"] = @([[NSDate date] timeIntervalSince1970]);

    _state[@"values"] = v;
    [self save];
}

#pragma mark - accessors

- (id)fakeObjectForKey:(NSString *)key {
    if (!key || !self.enabled) return nil;
    NSDictionary *v = _state[@"values"];
    if (![v isKindOfClass:[NSDictionary class]]) return nil;

    if ([key isEqualToString:@"HardwareModel"]) {
        NSString *hw = v[@"HardwareModel"];
        return hw ? [hw dataUsingEncoding:NSASCIIStringEncoding] : nil;
    }
    if ([key isEqualToString:@"UniqueDeviceIDData"]) {
        return v[@"UDIDData"];
    }
    return v[key];
}

- (NSString *)fakeStringForKey:(NSString *)key {
    id v = [self fakeObjectForKey:key];
    if ([v isKindOfClass:[NSString class]]) return v;
    if ([v isKindOfClass:[NSNumber class]]) return [v stringValue];
    return nil;
}

- (NSInteger)fakeIntegerForKey:(NSString *)key {
    id v = [self fakeObjectForKey:key];
    if ([v isKindOfClass:[NSNumber class]]) return [v integerValue];
    if ([v isKindOfClass:[NSString class]]) return [v integerValue];
    return 0;
}

- (CFTypeRef)copyFakeCFValueForKey:(NSString *)key {
    id v = [self fakeObjectForKey:key];
    if (!v) return NULL;
    return CFBridgingRetain(v);      // +1, caller owns
}

- (NSString *)rawHardwareModel {
    // NOTE: read the dictionary directly - fakeObjectForKey: converts the value
    // to NSData for MobileGestalt, and that conversion broke hw.model before.
    NSDictionary *v = _state[@"values"];
    if (![v isKindOfClass:[NSDictionary class]]) return nil;
    id hw = v[@"HardwareModel"];
    return [hw isKindOfClass:[NSString class]] ? hw : nil;
}

- (NSInteger)cpuCount {
    NSInteger n = [self fakeIntegerForKey:@"CPUCount"];
    return n > 0 ? n : 2;
}

#pragma mark - diagnostics

- (void)rememberReal:(CFTypeRef)value forKey:(NSString *)key {
    if (!key || !value) return;
    NSString *desc = [self describeValue:(__bridge id)value];
    if (!desc) return;
    @synchronized (self) {
        _realCache[key] = desc;
    }
}

- (NSString *)realDescriptionForKey:(NSString *)key {
    @synchronized (self) {
        return _realCache[key];
    }
}

- (NSString *)describeValue:(id)value {
    if (!value) return nil;
    if ([value isKindOfClass:[NSData class]]) {
        NSData *d = (NSData *)value;
        const uint8_t *b = d.bytes;
        NSMutableString *s = [NSMutableString stringWithCapacity:d.length * 2];
        for (NSUInteger i = 0; i < d.length && i < 24; i++) [s appendFormat:@"%02X", b[i]];
        if (d.length > 24) [s appendFormat:@"...(%luB)", (unsigned long)d.length];
        return s;
    }
    if ([value isKindOfClass:[NSNumber class]]) {
        return [value stringValue];
    }
    return [value description];
}

#pragma mark - derived

- (NSString *)fakeIDFVForBundle:(NSString *)bundleID {
    NSString *udid = [self fakeStringForKey:@"UniqueDeviceID"];
    if (!udid) return nil;
    NSString *seed = [NSString stringWithFormat:@"%@|%@|rfp1", udid, bundleID ?: @"unknown"];
    NSData *in = [seed dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char d[CC_MD5_DIGEST_LENGTH];
    CC_MD5(in.bytes, (CC_LONG)in.length, d);
    d[6] = (d[6] & 0x0F) | 0x40;   // version 4
    d[8] = (d[8] & 0x3F) | 0x80;   // variant
    return [NSString stringWithFormat:
            @"%02X%02X%02X%02X-%02X%02X-%02X%02X-%02X%02X-%02X%02X%02X%02X%02X%02X",
            d[0],d[1],d[2],d[3], d[4],d[5], d[6],d[7], d[8],d[9],
            d[10],d[11],d[12],d[13],d[14],d[15]];
}

- (NSString *)fakeIDFA { return [self fakeStringForKey:@"IDFA"]; }

- (NSTimeInterval)bootOffset { return (NSTimeInterval)[self fakeIntegerForKey:@"BootOffset"]; }

- (NSArray<NSString *> *)managedMGKeys {
    return @[
        @"ProductType", @"ProductName", @"ModelNumber", @"HardwareModel",
        @"SerialNumber", @"UniqueDeviceID", @"UniqueDeviceIDData",
        @"WifiAddress", @"BluetoothAddress", @"EthernetMacAddress",
        @"InternationalMobileEquipmentIdentity", @"MLBSerialNumber",
        @"BatterySerialNumber"
    ];
}

@end
