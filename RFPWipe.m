//
//  RFPWipe.m
//  RFPCore
//

#import "RFPWipe.h"
#import <Security/Security.h>
#import <dlfcn.h>

static NSString *const kWipeLogService = @"com.zaka.rfp.wipelog";
static const NSInteger kInventoryEntryLimit = 60000;

#pragma mark - report

@implementation RFPWipeReport

- (BOOL)ok {
    if (!self.homeTrusted) return NO;
    return (self.remainingItems == 0 && self.keychainAfter == 0 && self.failures.count == 0);
}

- (NSString *)summaryText {
    NSMutableString *s = [NSMutableString string];
    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    NSString *when = [df stringFromDate:[NSDate dateWithTimeIntervalSince1970:self.timestamp]] ?: @"?";

    [s appendFormat:@"Lúc     : %@\n", when];
    [s appendFormat:@"App     : %@\n", self.bundleID ?: @"?"];
    [s appendString:@"──────────────\n"];

    if (!self.homeTrusted) {
        [s appendString:@"❌ KHÔNG XOÁ: đường dẫn container không hợp lệ\n"];
        [s appendFormat:@"path    : %@\n", self.homePath ?: @"(nil)"];
        for (NSString *f in self.failures) [s appendFormat:@"· %@\n", f];
        return s;
    }

    [s appendFormat:@"Đã xoá  : %ld mục (file + thư mục)\n", (long)self.removedItems];
    [s appendFormat:@"Còn lại : %ld mục\n", (long)self.remainingItems];
    [s appendFormat:@"Keychain: %ld → %ld (đã xoá %ld lớp)\n",
     (long)self.keychainBefore, (long)self.keychainAfter, (long)self.keychainClassesDeleted];
    [s appendFormat:@"AppGroup: %ld container đã xoá\n", (long)self.wipedGroupContainers];

    if (self.failures.count) {
        [s appendString:@"──────────────\n"];
        [s appendFormat:@"⚠️ %ld mục không xoá được:\n", (long)self.failures.count];
        NSInteger shown = 0;
        for (NSString *f in self.failures) {
            if (shown >= 8) { [s appendString:@"· ...\n"]; break; }
            [s appendFormat:@"· %@\n", f];
            shown++;
        }
    }

    [s appendString:@"──────────────\n"];
    [s appendFormat:@"KẾT QUẢ : %@\n", self.ok ? @"✅ SẠCH" : @"⚠️ CHƯA SẠCH HOÀN TOÀN"];
    return s;
}

- (NSDictionary *)dictionaryRepresentation {
    return @{
        @"bundle":    self.bundleID ?: @"",
        @"ts":        @(self.timestamp),
        @"home":      self.homePath ?: @"",
        @"trusted":   @(self.homeTrusted),
        @"removed":   @(self.removedItems),
        @"remaining": @(self.remainingItems),
        @"kcBefore":  @(self.keychainBefore),
        @"kcAfter":   @(self.keychainAfter),
        @"kcClasses": @(self.keychainClassesDeleted),
        @"groups":    @(self.wipedGroupContainers),
        @"failures":  self.failures ?: @[]
    };
}

+ (instancetype)reportFromDictionary:(NSDictionary *)d {
    if (![d isKindOfClass:[NSDictionary class]]) return nil;
    RFPWipeReport *r = [[RFPWipeReport alloc] init];
    r.bundleID      = [d[@"bundle"] isKindOfClass:[NSString class]] ? d[@"bundle"] : nil;
    r.timestamp     = [d[@"ts"] doubleValue];
    r.homePath      = [d[@"home"] isKindOfClass:[NSString class]] ? d[@"home"] : nil;
    r.homeTrusted   = [d[@"trusted"] boolValue];
    r.removedItems  = [d[@"removed"] integerValue];
    r.remainingItems = [d[@"remaining"] integerValue];
    r.keychainBefore = [d[@"kcBefore"] integerValue];
    r.keychainAfter  = [d[@"kcAfter"] integerValue];
    r.keychainClassesDeleted = [d[@"kcClasses"] integerValue];
    r.wipedGroupContainers   = [d[@"groups"] integerValue];
    r.failures = [d[@"failures"] isKindOfClass:[NSArray class]] ? d[@"failures"] : @[];
    return r;
}

@end

#pragma mark - entitlement helper (App Groups)

typedef CFTypeRef (*RFPSecTaskCreateFromSelfFn)(CFAllocatorRef);
typedef CFTypeRef (*RFPSecTaskCopyEntitlementFn)(CFTypeRef, CFStringRef, CFErrorRef *);

static CFTypeRef RFPCopyOwnEntitlement(CFStringRef key) {
    static RFPSecTaskCreateFromSelfFn createSelf = NULL;
    static RFPSecTaskCopyEntitlementFn copyEnt = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *h = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY);
        if (!h) h = dlopen("/usr/lib/libSystem.B.dylib", RTLD_LAZY);
        if (h) {
            createSelf = (RFPSecTaskCreateFromSelfFn)dlsym(h, "SecTaskCreateFromSelf");
            copyEnt    = (RFPSecTaskCopyEntitlementFn)dlsym(h, "SecTaskCopyValueForEntitlement");
        }
    });
    if (!createSelf || !copyEnt) return NULL;

    CFTypeRef task = createSelf(NULL);
    if (!task) return NULL;
    CFTypeRef value = copyEnt(task, key, NULL);
    CFRelease(task);
    return value;
}

#pragma mark - path sanity

static BOOL RFPIsAppContainer(NSString *home) {
    if (home.length == 0) return NO;
    if ([home isEqualToString:@"/"]) return NO;
    if (![home hasPrefix:@"/"]) return NO;
    if ([home rangeOfString:@"/Containers/Data/Application/"].location == NSNotFound) return NO;
    if ([home rangeOfString:@"/Containers/Bundle/"].location != NSNotFound) return NO;
    if ([home rangeOfString:@"../"].location != NSNotFound) return NO;
    return YES;
}

#pragma mark - filesystem

static NSInteger RFPWipeChildren(NSString *dir, NSMutableArray<NSString *> *failures) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:dir error:NULL];
    NSInteger removed = 0;
    for (NSString *name in items) {
        NSString *p = [dir stringByAppendingPathComponent:name];
        NSError *err = nil;
        if ([fm removeItemAtPath:p error:&err]) {
            removed++;
        } else {
            NSString *why = err.localizedDescription ?: err.domain ?: @"unknown";
            [failures addObject:[NSString stringWithFormat:@"%@: %@", p.lastPathComponent, why]];
        }
    }
    return removed;
}

static NSInteger RFPCountTopTwo(NSString *home) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:home error:NULL];
    NSInteger n = (NSInteger)items.count;
    for (NSString *name in items) {
        NSString *p = [home stringByAppendingPathComponent:name];
        NSArray *sub = [fm contentsOfDirectoryAtPath:p error:NULL];
        n += (NSInteger)sub.count;
    }
    return n;
}

static NSInteger RFPWipeAppGroupContainers(NSMutableArray<NSString *> *failures) {
    CFTypeRef groupsRef = RFPCopyOwnEntitlement(CFSTR("com.apple.security.application-groups"));
    if (!groupsRef) return 0;

    NSInteger wiped = 0;
    if (CFGetTypeID(groupsRef) == CFArrayGetTypeID()) {
        NSArray *groups = CFBridgingRelease(groupsRef);
        NSFileManager *fm = [NSFileManager defaultManager];
        for (id g in groups) {
            if (![g isKindOfClass:[NSString class]]) continue;
            NSURL *u = [fm containerURLForSecurityApplicationGroupIdentifier:(NSString *)g];
            if (!u) continue;
            if ([fm fileExistsAtPath:u.path]) {
                RFPWipeChildren(u.path, failures);
                wiped++;
            }
        }
    } else {
        CFRelease(groupsRef);
    }
    return wiped;
}

#pragma mark - keychain

static NSArray *RFPKeychainCountClasses(void) {
    return @[(__bridge id)kSecClassGenericPassword, (__bridge id)kSecClassInternetPassword];
}

NSInteger RFPKeychainItemCount(void) {
    NSInteger n = 0;
    for (id cls in RFPKeychainCountClasses()) {
        NSDictionary *q = @{
            (__bridge id)kSecClass: cls,
            (__bridge id)kSecReturnAttributes: @YES,
            (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitAll
        };
        CFTypeRef res = NULL;
        OSStatus st = SecItemCopyMatching((__bridge CFDictionaryRef)q, &res);
        if (st == errSecSuccess && res) {
            if (CFGetTypeID(res) == CFArrayGetTypeID()) n += (NSInteger)CFArrayGetCount(res);
            CFRelease(res);
        }
    }
    return n;
}

static NSInteger RFPKeychainDeleteAll(NSMutableArray<NSString *> *failures) {
    NSArray *classes = @[
        (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecClassInternetPassword,
        (__bridge id)kSecClassKey,
        (__bridge id)kSecClassCertificate,
        (__bridge id)kSecClassIdentity
    ];
    NSInteger deleted = 0;
    for (id cls in classes) {
        NSDictionary *q = @{(__bridge id)kSecClass: cls};
        OSStatus st = SecItemDelete((__bridge CFDictionaryRef)q);
        if (st == errSecSuccess) {
            deleted++;
        } else if (st != errSecItemNotFound) {
            [failures addObject:[NSString stringWithFormat:@"keychain class %ld: OSStatus %d",
                                 (long)[classes indexOfObject:cls], (int)st]];
        }
    }
    return deleted;
}

#pragma mark - report persistence (keychain, survives the wipe)

static void RFPSaveLastReport(RFPWipeReport *r) {
    if (!r) return;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:[r dictionaryRepresentation]
                                                              format:NSPropertyListBinaryFormat_v1_0
                                                             options:0
                                                               error:NULL];
    if (!data) return;

    NSDictionary *q = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kWipeLogService,
        (__bridge id)kSecAttrAccount: r.bundleID ?: @"unknown"
    };
    SecItemDelete((__bridge CFDictionaryRef)q);

    NSMutableDictionary *add = [q mutableCopy];
    add[(__bridge id)kSecValueData] = data;
    add[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    SecItemAdd((__bridge CFDictionaryRef)add, NULL);
}

RFPWipeReport *RFPLastWipeReport(NSString *bundleID) {
    NSDictionary *q = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kWipeLogService,
        (__bridge id)kSecAttrAccount: bundleID ?: @"unknown",
        (__bridge id)kSecReturnData: @YES,
        (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne
    };
    CFTypeRef res = NULL;
    OSStatus st = SecItemCopyMatching((__bridge CFDictionaryRef)q, &res);
    if (st != errSecSuccess || !res) return nil;

    NSData *data = CFBridgingRelease(res);
    if (![data isKindOfClass:[NSData class]]) return nil;

    id plist = [NSPropertyListSerialization propertyListWithData:data
                                                        options:NSPropertyListImmutable
                                                         format:NULL
                                                          error:NULL];
    return [RFPWipeReport reportFromDictionary:plist];
}

void RFPClearLastWipeReport(NSString *bundleID) {
    NSDictionary *q = @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kWipeLogService,
        (__bridge id)kSecAttrAccount: bundleID ?: @"unknown"
    };
    SecItemDelete((__bridge CFDictionaryRef)q);
}

#pragma mark - main

RFPWipeReport *RFPWipeAppData(NSString *bundleID) {
    RFPWipeReport *r = [[RFPWipeReport alloc] init];
    r.bundleID = bundleID ?: @"unknown";
    r.timestamp = [[NSDate date] timeIntervalSince1970];
    r.failures = @[];

    NSMutableArray<NSString *> *failures = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];

    NSString *home = NSHomeDirectory();
    r.homePath = home ?: @"(nil)";
    r.homeTrusted = RFPIsAppContainer(home);

    if (!r.homeTrusted) {
        [failures addObject:@"container path không hợp lệ → không xoá gì (an toàn)"];
        r.failures = failures;
        RFPSaveLastReport(r);
        return r;
    }

    r.keychainBefore = RFPKeychainItemCount();

    // 1) app container: keep the three standard folders themselves, empty them.
    NSArray<NSString *> *keepFolders = @[@"Documents", @"Library", @"tmp"];
    NSInteger removed = 0;

    NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:home error:NULL];
    for (NSString *name in items) {
        NSString *p = [home stringByAppendingPathComponent:name];
        BOOL isDir = NO;
        BOOL exists = [fm fileExistsAtPath:p isDirectory:&isDir];
        if (!exists) continue;

        if (isDir && [keepFolders containsObject:name]) {
            removed += RFPWipeChildren(p, failures);
        } else {
            NSError *err = nil;
            if ([fm removeItemAtPath:p error:&err]) {
                removed++;
            } else {
                [failures addObject:[NSString stringWithFormat:@"%@: %@",
                                     name, err.localizedDescription ?: @"unknown"]];
            }
        }
    }
    r.removedItems = removed;

    // 2) app group containers (shared data with extensions)
    r.wipedGroupContainers = RFPWipeAppGroupContainers(failures);

    // 3) keychain
    r.keychainClassesDeleted = RFPKeychainDeleteAll(failures);
    r.keychainAfter = RFPKeychainItemCount();

    // 4) verify
    r.remainingItems = RFPCountTopTwo(home);

    r.failures = failures;
    RFPSaveLastReport(r);     // survives the wipe -> shown on next launch
    return r;
}

#pragma mark - inventory

static void RFPMeasurePath(NSString *path, NSInteger *items, unsigned long long *bytes) {
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:path isDirectory:&isDir]) return;

    if (!isDir) {
        *items += 1;
        NSDictionary *attr = [fm attributesOfItemAtPath:path error:NULL];
        *bytes += [attr[NSFileSize] unsignedLongLongValue];
        return;
    }

    NSDirectoryEnumerator *en = [fm enumeratorAtPath:path];
    for (NSString *rel in en) {
        if (*items >= kInventoryEntryLimit) return;
        NSDictionary *attr = [en fileAttributes];
        *items += 1;
        if (![attr[NSFileType] isEqualToString:NSFileTypeDirectory]) {
            *bytes += [attr[NSFileSize] unsignedLongLongValue];
        }
    }
}

NSDictionary *RFPContainerInventory(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *home = NSHomeDirectory();

    NSMutableArray *rows = [NSMutableArray array];
    NSInteger totalItems = 0;
    unsigned long long totalBytes = 0;

    NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:home error:NULL];
    for (NSString *name in items) {
        NSString *p = [home stringByAppendingPathComponent:name];
        NSInteger count = 0;
        unsigned long long bytes = 0;
        RFPMeasurePath(p, &count, &bytes);
        totalItems += count;
        totalBytes += bytes;
        [rows addObject:@{@"name": name, @"items": @(count), @"bytes": @(bytes)}];
    }

    return @{
        @"home": home ?: @"",
        @"rows": rows,
        @"items": @(totalItems),
        @"bytes": @(totalBytes),
        @"keychain": @(RFPKeychainItemCount())
    };
}
