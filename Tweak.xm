//
//  Tweak.xm
//  RFPCore  v1.1.0
//
//  Layer 1 : MobileGestalt        -> model / serial / UDID / MAC / IMEI / MLB
//  Layer 2 : sysctl + uname       -> hw.machine, hw.model, hw.target, hw.memsize, ncpu, boottime
//  Layer 3 : UIDevice / ASIdentifierManager -> name, IDFV, IDFA
//  Layer 4 : IORegistry           -> IOPlatformSerialNumber / IOPlatformUUID
//  Layer 5 : jailbreak cloaking   -> access/open/fopen/stat/opendir/NSFileManager/_dyld
//  Layer 6 : self-check panel     -> proves the swap really happened
//  Layer 7 : full data wipe       -> erases this app's container + keychain + app groups
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <sys/sysctl.h>
#import <sys/stat.h>
#import <sys/time.h>
#import <sys/utsname.h>
#import <unistd.h>
#import <fcntl.h>
#import <dlfcn.h>
#import <dirent.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#import <errno.h>
#import <CoreFoundation/CoreFoundation.h>
#import <AdSupport/AdSupport.h>

// substrate API (ElleKit provides it on roothide)
#if __has_include(<substrate.h>)
#import <substrate.h>
#else
extern void MSHookFunction(void *symbol, void *hook, void **old);
#endif

// IOKit is present in the iOS SDK, but keep a fallback so the build never breaks
#if __has_include(<IOKit/IOKitLib.h>)
#import <IOKit/IOKitLib.h>
#else
#include <mach/mach.h>
typedef mach_port_t io_registry_entry_t;
typedef uint32_t IOOptionBits;
extern CFTypeRef IORegistryEntryCreateCFProperty(io_registry_entry_t entry,
                                                 CFStringRef key,
                                                 CFAllocatorRef allocator,
                                                 IOOptionBits options);
#endif

#import "RFPStore.h"
#import "RFPOverlay.h"
#import "RFPWipe.h"

#pragma mark - originals

static CFTypeRef (*orig_MGCopyAnswer)(CFStringRef) = NULL;
static CFTypeRef (*orig_MGCopyMultipleAnswers)(CFArrayRef) = NULL;
static int (*orig_sysctlbyname)(const char *, void *, size_t *, void *, size_t) = NULL;
static int (*orig_sysctl_fn)(int *, u_int, void *, size_t *, void *, size_t) = NULL;
static int (*orig_uname)(struct utsname *) = NULL;
static int (*orig_access)(const char *, int) = NULL;
static int (*orig_stat)(const char *, struct stat *) = NULL;
static int (*orig_lstat)(const char *, struct stat *) = NULL;
static int (*orig_fopen)(const char *, const char *) = NULL;
static DIR *(*orig_opendir)(const char *) = NULL;
static int (*orig_open)(const char *, int, ...) = NULL;
static int (*orig_openat)(int, const char *, int, ...) = NULL;
static CFTypeRef (*orig_IORegistryEntryCreateCFProperty)(io_registry_entry_t, CFStringRef, CFAllocatorRef, IOOptionBits) = NULL;
static const char *(*orig_dyld_get_image_name)(uint32_t) = NULL;

// Hot-path cache: stat()/access() are called thousands of times per second by
// a chat app, going through dispatch_once + objc every time is wasteful.
static __unsafe_unretained RFPStore *gStore = nil;
static BOOL gEnabled = NO;

static void RFPRefreshRuntimeCaches(void) {
    gEnabled = gStore ? gStore.enabled : NO;
}

#pragma mark - jailbreak paths to cloak

static const char *kJBPaths[] = {
    "/Applications/Cydia.app",
    "/Applications/Sileo.app",
    "/Applications/Zebra.app",
    "/Applications/Installer.app",
    "/var/jb",
    "/private/var/jb",
    "/private/preboot",
    ".jbroot-",
    "/usr/sbin/sshd",
    "/usr/bin/ssh",
    "/etc/apt",
    "/etc/ssh",
    "/bin/bash",
    "/usr/bin/frida-server",
    "/var/lib/dpkg",
    "/var/lib/cydia",
    "/var/cache/apt",
    "/Library/MobileSubstrate",
    "/usr/lib/libsubstrate.dylib",
    "/usr/lib/libhooker.dylib",
    "/usr/lib/libellekit.dylib",
    "/usr/lib/libjailbreak",
    "/usr/libexec/sftp-server",
    "/usr/lib/TweakInject",
    "/usr/share/jailbreak",
    "/var/containers/Bundle/tweaksupport",
    "/var/mobile/Library/Preferences/com.zaka",
    "cydia://",
    "sileo://",
    "zbra://",
    NULL
};

static BOOL RFPIsJBPath(const char *p) {
    if (!p) return NO;
    for (int i = 0; kJBPaths[i] != NULL; i++) {
        if (strstr(p, kJBPaths[i]) != NULL) return YES;
    }
    return NO;
}

#pragma mark - small helpers

static int RFPCopyBytes(const void *src, size_t len, void *oldp, size_t *oldlenp) {
    if (!oldp) {
        if (oldlenp) *oldlenp = len;
        return 0;
    }
    if (!oldlenp) return -1;          // caller gave no size -> let the real one do it
    if (*oldlenp < len) {
        *oldlenp = len;
        errno = ENOMEM;
        return -1;
    }
    memcpy(oldp, src, len);
    *oldlenp = len;
    return 0;
}

static int RFPCopyCString(NSString *s, void *oldp, size_t *oldlenp) {
    const char *c = s.UTF8String;
    if (!c) return -1;
    return RFPCopyBytes(c, strlen(c) + 1, oldp, oldlenp);
}

#pragma mark - Layer 1 : MobileGestalt

static CFTypeRef RFP_MGCopyAnswer(CFStringRef key) {
    if (!orig_MGCopyAnswer) return NULL;
    CFTypeRef real = orig_MGCopyAnswer(key);
    if (!key) return real;

    NSString *k = (__bridge NSString *)key;
    RFPStore *st = gStore ?: [RFPStore shared];
    [st rememberReal:real forKey:k];

    if (!st.enabled) return real;

    // If the hardware does not answer this key at all, inventing a value would
    // create an impossible combination. Leave it empty, like a real device.
    if (!real) return real;

    CFTypeRef fake = [st copyFakeCFValueForKey:k];
    if (!fake) return real;

    // never change the type an app expects
    if (CFGetTypeID(fake) != CFGetTypeID(real)) {
        CFRelease(fake);
        return real;
    }
    CFRelease(real);
    return fake;
}

static CFTypeRef RFP_MGCopyMultipleAnswers(CFArrayRef keys) {
    if (!orig_MGCopyMultipleAnswers) return NULL;
    CFTypeRef real = orig_MGCopyMultipleAnswers(keys);
    if (!real || CFGetTypeID(real) != CFDictionaryGetTypeID()) return real;

    RFPStore *st = gStore ?: [RFPStore shared];
    if (!st.enabled) return real;

    NSDictionary *dict = (__bridge NSDictionary *)real;
    NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:dict.count];
    BOOL changed = NO;

    for (id k in dict) {
        id cur = dict[k];
        if ([k isKindOfClass:[NSString class]]) {
            CFTypeRef f = [st copyFakeCFValueForKey:(NSString *)k];
            if (f) {
                id fobj = CFBridgingRelease(f);
                if (fobj && CFGetTypeID((__bridge CFTypeRef)fobj) == CFGetTypeID((__bridge CFTypeRef)cur)) {
                    out[k] = fobj;
                    changed = YES;
                    continue;
                }
            }
        }
        out[k] = cur;
    }

    if (!changed) return real;
    CFRelease(real);
    return CFBridgingRetain([out copy]);
}

#pragma mark - Layer 2 : sysctl / uname

static int RFP_sysctlbyname(const char *name, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    RFPStore *st = gStore ?: [RFPStore shared];
    if (name && oldp && oldlenp && st.enabled) {
        if (strcmp(name, "hw.machine") == 0 || strcmp(name, "hw.machinearch") == 0) {
            NSString *v = [st fakeStringForKey:@"ProductType"];
            if (v) return RFPCopyCString(v, oldp, oldlenp);

        } else if (strcmp(name, "hw.model") == 0) {
            // fixed: HardwareModel is stored as NSData for MobileGestalt, asking
            // for the string version used to return nothing here.
            NSString *v = [st rawHardwareModel];
            if (v) return RFPCopyCString(v, oldp, oldlenp);

        } else if (strcmp(name, "hw.target") == 0) {
            NSString *v = [st fakeStringForKey:@"HardwareTarget"];
            if (v) return RFPCopyCString(v, oldp, oldlenp);

        } else if (strcmp(name, "hw.memsize") == 0 || strcmp(name, "hw.memsize_usable") == 0) {
            NSInteger mb = [st fakeIntegerForKey:@"Memsize"];
            if (mb > 0) {
                uint64_t v = (uint64_t)mb * 1024ULL * 1024ULL;
                return RFPCopyBytes(&v, sizeof(v), oldp, oldlenp);
            }

        } else if (strcmp(name, "hw.ncpu") == 0 || strcmp(name, "hw.physicalcpu") == 0 ||
                   strcmp(name, "hw.logicalcpu") == 0 || strcmp(name, "hw.activecpu") == 0 ||
                   strcmp(name, "hw.physicalcpu_max") == 0 || strcmp(name, "hw.logicalcpu_max") == 0) {
            int v = (int)[st cpuCount];
            return RFPCopyBytes(&v, sizeof(v), oldp, oldlenp);

        } else if (strcmp(name, "kern.boottime") == 0) {
            struct timeval tv;
            gettimeofday(&tv, NULL);
            tv.tv_sec -= (time_t)[st bootOffset];
            tv.tv_usec = 0;
            return RFPCopyBytes(&tv, sizeof(tv), oldp, oldlenp);
        }
    }
    return orig_sysctlbyname(name, oldp, oldlenp, newp, newlen);
}

static int RFP_sysctl(int *name, u_int namelen, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    RFPStore *st = gStore ?: [RFPStore shared];
    if (name && oldp && oldlenp && st.enabled && namelen >= 2) {
        if (name[0] == CTL_HW) {
            if (name[1] == HW_MACHINE) {
                NSString *v = [st fakeStringForKey:@"ProductType"];
                if (v) return RFPCopyCString(v, oldp, oldlenp);
            } else if (name[1] == HW_MODEL) {
                NSString *v = [st rawHardwareModel];
                if (v) return RFPCopyCString(v, oldp, oldlenp);
            } else if (name[1] == HW_MEMSIZE) {
                NSInteger mb = [st fakeIntegerForKey:@"Memsize"];
                if (mb > 0) {
                    uint64_t v = (uint64_t)mb * 1024ULL * 1024ULL;
                    return RFPCopyBytes(&v, sizeof(v), oldp, oldlenp);
                }
            } else if (name[1] == HW_NCPU) {
                int v = (int)[st cpuCount];
                return RFPCopyBytes(&v, sizeof(v), oldp, oldlenp);
            }
        } else if (name[0] == CTL_KERN && name[1] == KERN_BOOTTIME) {
            struct timeval tv;
            gettimeofday(&tv, NULL);
            tv.tv_sec -= (time_t)[st bootOffset];
            tv.tv_usec = 0;
            return RFPCopyBytes(&tv, sizeof(tv), oldp, oldlenp);
        }
    }
    if (!orig_sysctl_fn) return -1;
    return orig_sysctl_fn(name, namelen, oldp, oldlenp, newp, newlen);
}

static int RFP_uname(struct utsname *u) {
    int r = orig_uname ? orig_uname(u) : -1;
    RFPStore *st = gStore ?: [RFPStore shared];
    if (r == 0 && u && st.enabled) {
        NSString *pt = [st fakeStringForKey:@"ProductType"];
        if (pt) {
            const char *c = pt.UTF8String;
            if (c) {
                strncpy(u->machine, c, sizeof(u->machine) - 1);
                u->machine[sizeof(u->machine) - 1] = '\0';
            }
        }
    }
    return r;
}

#pragma mark - Layer 4 : IORegistry

static CFTypeRef RFP_IORegistryEntryCreateCFProperty(io_registry_entry_t entry, CFStringRef key,
                                                     CFAllocatorRef alloc, IOOptionBits options) {
    RFPStore *st = gStore ?: [RFPStore shared];
    if (key && st.enabled) {
        NSString *k = (__bridge NSString *)key;
        if ([k isEqualToString:@"IOPlatformSerialNumber"]) {
            NSString *v = [st fakeStringForKey:@"SerialNumber"];
            if (v) return CFBridgingRetain([v copy]);
        } else if ([k isEqualToString:@"IOPlatformUUID"]) {
            NSString *v = [st fakeIDFVForBundle:@"IOPlatformUUID"];
            if (v) return CFBridgingRetain([v copy]);
        }
    }
    return orig_IORegistryEntryCreateCFProperty(entry, key, alloc, options);
}

#pragma mark - Layer 5 : filesystem / image cloaking

static int RFP_access(const char *path, int mode) {
    if (gEnabled && RFPIsJBPath(path)) {
        errno = ENOENT;
        return -1;
    }
    return orig_access ? orig_access(path, mode) : -1;
}

static int RFP_stat(const char *path, struct stat *buf) {
    if (gEnabled && RFPIsJBPath(path)) {
        errno = ENOENT;
        return -1;
    }
    return orig_stat ? orig_stat(path, buf) : -1;
}

static int RFP_lstat(const char *path, struct stat *buf) {
    if (gEnabled && RFPIsJBPath(path)) {
        errno = ENOENT;
        return -1;
    }
    return orig_lstat ? orig_lstat(path, buf) : -1;
}

static FILE *RFP_fopen(const char *path, const char *mode) {
    if (gEnabled && RFPIsJBPath(path)) {
        errno = ENOENT;
        return NULL;
    }
    return orig_fopen ? orig_fopen(path, mode) : NULL;
}

static DIR *RFP_opendir(const char *path) {
    if (gEnabled && RFPIsJBPath(path)) {
        errno = ENOENT;
        return NULL;
    }
    return orig_opendir ? orig_opendir(path) : NULL;
}

static int RFP_open(const char *path, int flags, mode_t mode) {
    if (gEnabled && RFPIsJBPath(path)) {
        errno = ENOENT;
        return -1;
    }
    if (!orig_open) { errno = ENOENT; return -1; }
    // open() is variadic: the third argument only exists with O_CREAT/O_TMPFILE.
    // Passing the register garbage anyway works, but passing it only when it is
    // real avoids any surprise.
    if (flags & (O_CREAT | O_TMPFILE)) return orig_open(path, flags, mode);
    return orig_open(path, flags);
}

static int RFP_openat(int dirfd, const char *path, int flags, mode_t mode) {
    if (gEnabled && RFPIsJBPath(path)) {
        errno = ENOENT;
        return -1;
    }
    if (!orig_openat) { errno = ENOENT; return -1; }
    if (flags & (O_CREAT | O_TMPFILE)) return orig_openat(dirfd, path, flags, mode);
    return orig_openat(dirfd, path, flags);
}

static const char *RFP_dyld_get_image_name(uint32_t idx) {
    if (!orig_dyld_get_image_name) return NULL;
    const char *n = orig_dyld_get_image_name(idx);
    if (!n) return n;
    if (strstr(n, "RFPCore") || strstr(n, "libellekit") || strstr(n, "substrate") ||
        strstr(n, ".jbroot") || strstr(n, "/var/jb") || strstr(n, "TweakInject")) {
        return "/usr/lib/libSystem.B.dylib";
    }
    return n;
}

#pragma mark - objc hooks : identity objects

%hook UIDevice

- (NSString *)name {
    RFPStore *st = gStore ?: [RFPStore shared];
    if (st.enabled) {
        NSString *v = [st fakeStringForKey:@"DeviceName"];
        if (v) return v;
    }
    return %orig;
}

- (NSUUID *)identifierForVendor {
    RFPStore *st = gStore ?: [RFPStore shared];
    if (st.enabled) {
        NSString *s = [st fakeIDFVForBundle:[[NSBundle mainBundle] bundleIdentifier]];
        if (s) {
            NSUUID *u = [[NSUUID alloc] initWithUUIDString:s];
            if (u) return u;
        }
    }
    return %orig;
}

%end

%hook ASIdentifierManager

- (NSUUID *)advertisingIdentifier {
    NSUUID *orig = %orig;
    RFPStore *st = gStore ?: [RFPStore shared];
    if (!st.enabled || !orig) return orig;
    // If ATT is denied the real IDFA is all-zero - keep that, changing it would
    // create an impossible combination.
    if ([[orig UUIDString] isEqualToString:@"00000000-0000-0000-0000-000000000000"]) return orig;
    NSString *f = [st fakeIDFA];
    NSUUID *u = f ? [[NSUUID alloc] initWithUUIDString:f] : nil;
    return u ?: orig;
}

- (BOOL)isAdvertisingTrackingEnabled {
    return %orig;
}

%end

%hook NSFileManager

- (BOOL)fileExistsAtPath:(NSString *)path {
    if (gEnabled && RFPIsJBPath(path.UTF8String)) return NO;
    return %orig;
}

- (BOOL)fileExistsAtPath:(NSString *)path isDirectory:(BOOL *)isDirectory {
    if (gEnabled && RFPIsJBPath(path.UTF8String)) {
        if (isDirectory) *isDirectory = NO;
        return NO;
    }
    return %orig;
}

- (BOOL)isReadableFileAtPath:(NSString *)path {
    if (gEnabled && RFPIsJBPath(path.UTF8String)) return NO;
    return %orig;
}

- (BOOL)isExecutableFileAtPath:(NSString *)path {
    if (gEnabled && RFPIsJBPath(path.UTF8String)) return NO;
    return %orig;
}

- (NSArray<NSString *> *)contentsOfDirectoryAtPath:(NSString *)path error:(NSError **)error {
    if (gEnabled && RFPIsJBPath(path.UTF8String)) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:260 userInfo:nil];
        return nil;
    }
    return %orig;
}

%end

%hook NSURL

+ (BOOL)canOpenURL:(NSURL *)url {
    if (gEnabled && RFPIsJBPath(url.absoluteString.UTF8String)) return NO;
    return %orig;
}

- (BOOL)checkResourceIsReachableAndReturnError:(NSError **)error {
    if (gEnabled && RFPIsJBPath(self.path.UTF8String)) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:260 userInfo:nil];
        return NO;
    }
    return %orig;
}

%end

#pragma mark - hook installation

static void RFPInstallCHooks(void) {
    void *mgHandle = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY);
    if (!mgHandle) mgHandle = dlopen("libMobileGestalt.dylib", RTLD_LAZY);

    void *p = NULL;

    p = mgHandle ? dlsym(mgHandle, "MGCopyAnswer") : NULL;
    if (!p) p = dlsym(RTLD_DEFAULT, "MGCopyAnswer");
    if (p) MSHookFunction(p, (void *)RFP_MGCopyAnswer, (void **)&orig_MGCopyAnswer);

    p = mgHandle ? dlsym(mgHandle, "MGCopyMultipleAnswers") : NULL;
    if (!p) p = dlsym(RTLD_DEFAULT, "MGCopyMultipleAnswers");
    if (p) MSHookFunction(p, (void *)RFP_MGCopyMultipleAnswers, (void **)&orig_MGCopyMultipleAnswers);

    p = dlsym(RTLD_DEFAULT, "sysctlbyname");
    if (p) MSHookFunction(p, (void *)RFP_sysctlbyname, (void **)&orig_sysctlbyname);

    p = dlsym(RTLD_DEFAULT, "sysctl");
    if (p) MSHookFunction(p, (void *)RFP_sysctl, (void **)&orig_sysctl_fn);

    p = dlsym(RTLD_DEFAULT, "uname");
    if (p) MSHookFunction(p, (void *)RFP_uname, (void **)&orig_uname);

    p = dlsym(RTLD_DEFAULT, "access");
    if (p) MSHookFunction(p, (void *)RFP_access, (void **)&orig_access);

    p = dlsym(RTLD_DEFAULT, "stat");
    if (!p) p = dlsym(RTLD_DEFAULT, "stat$INODE64");
    if (p) MSHookFunction(p, (void *)RFP_stat, (void **)&orig_stat);

    p = dlsym(RTLD_DEFAULT, "lstat");
    if (!p) p = dlsym(RTLD_DEFAULT, "lstat$INODE64");
    if (p) MSHookFunction(p, (void *)RFP_lstat, (void **)&orig_lstat);

    p = dlsym(RTLD_DEFAULT, "fopen");
    if (p) MSHookFunction(p, (void *)RFP_fopen, (void **)&orig_fopen);

    p = dlsym(RTLD_DEFAULT, "opendir");
    if (p) MSHookFunction(p, (void *)RFP_opendir, (void **)&orig_opendir);

    p = dlsym(RTLD_DEFAULT, "open");
    if (p) MSHookFunction(p, (void *)RFP_open, (void **)&orig_open);

    p = dlsym(RTLD_DEFAULT, "openat");
    if (p) MSHookFunction(p, (void *)RFP_openat, (void **)&orig_openat);

    p = dlsym(RTLD_DEFAULT, "IORegistryEntryCreateCFProperty");
    if (p) MSHookFunction(p, (void *)RFP_IORegistryEntryCreateCFProperty,
                          (void **)&orig_IORegistryEntryCreateCFProperty);

    p = dlsym(RTLD_DEFAULT, "_dyld_get_image_name");
    if (p) MSHookFunction(p, (void *)RFP_dyld_get_image_name, (void **)&orig_dyld_get_image_name);
}

#pragma mark - self check (used by the panel)

static NSString *RFPRealStringFromSysctl(const char *name) {
    char buf[256] = {0};
    size_t len = sizeof(buf);
    if (!orig_sysctlbyname) return nil;
    if (orig_sysctlbyname(name, buf, &len, NULL, 0) != 0) return nil;
    return [NSString stringWithUTF8String:buf];
}

static NSString *RFPFakeStringFromSysctl(const char *name) {
    char buf[256] = {0};
    size_t len = sizeof(buf);
    if (!orig_sysctlbyname) return nil;
    if (RFP_sysctlbyname(name, buf, &len, NULL, 0) != 0) return nil;
    return [NSString stringWithUTF8String:buf];
}

static NSString *RFPProbeMG(NSString *key, NSMutableDictionary *out) {
    NSString *realS = nil;
    NSString *fakeS = nil;

    if (orig_MGCopyAnswer) {
        CFTypeRef r = orig_MGCopyAnswer((__bridge CFStringRef)key);
        realS = [[RFPStore shared] describeValue:(__bridge id)r];
        if (r) CFRelease(r);
    }
    CFTypeRef f = [[RFPStore shared] copyFakeCFValueForKey:key];
    if (f) {
        fakeS = [[RFPStore shared] describeValue:(__bridge id)f];
        CFRelease(f);
    }

    BOOL enabled = [RFPStore shared].enabled;
    BOOL ok = (enabled && realS.length && fakeS.length && ![realS isEqualToString:fakeS]);

    out[key] = @{
        @"real": realS ?: @"(không có)",
        @"fake": fakeS ?: @"(không có)",
        @"ok": @(ok)
    };
    return fakeS;
}

NSDictionary *RFPProbeAll(void) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    RFPStore *st = [RFPStore shared];

    for (NSString *k in [st managedMGKeys]) {
        RFPProbeMG(k, out);
    }

    // sysctl view - proves the C-level hook is live too, real vs fake side by side
    if (st.enabled && orig_sysctlbyname) {
        NSString *realM = RFPRealStringFromSysctl("hw.machine");
        NSString *fakeM = RFPFakeStringFromSysctl("hw.machine");
        out[@"hw.machine"] = @{
            @"real": realM ?: @"?",
            @"fake": fakeM ?: @"?",
            @"ok": @(realM && fakeM && ![realM isEqualToString:fakeM])
        };

        NSString *realMo = RFPRealStringFromSysctl("hw.model");
        NSString *fakeMo = RFPFakeStringFromSysctl("hw.model");
        out[@"hw.model"] = @{
            @"real": realMo ?: @"?",
            @"fake": fakeMo ?: @"?",
            @"ok": @(realMo && fakeMo && ![realMo isEqualToString:fakeMo])
        };

        NSString *realT = RFPRealStringFromSysctl("hw.target");
        NSString *fakeT = RFPFakeStringFromSysctl("hw.target");
        out[@"hw.target"] = @{
            @"real": realT ?: @"?",
            @"fake": fakeT ?: @"?",
            @"ok": @(realT && fakeT && ![realT isEqualToString:fakeT])
        };
    }

    // UIDevice values: read the real one with the simulation bypassed, so the
    // panel compares real vs fake instead of comparing fake with itself.
    __block NSString *realIDFV = nil;
    __block NSString *realName = nil;
    [st withSimulationDisabled:^{
        realIDFV = [[[UIDevice currentDevice] identifierForVendor] UUIDString];
        realName = [[UIDevice currentDevice] name];
    }];

    NSString *idfv = [[[UIDevice currentDevice] identifierForVendor] UUIDString];
    NSString *expectIDFV = [st fakeIDFVForBundle:[[NSBundle mainBundle] bundleIdentifier]];
    out[@"identifierForVendor"] = @{
        @"real": realIDFV ?: @"(không có)",
        @"fake": idfv ?: @"(không có)",
        @"ok": @(st.enabled && idfv && expectIDFV && [idfv isEqualToString:expectIDFV]
                && realIDFV && ![idfv isEqualToString:realIDFV])
    };

    NSString *nm = [[UIDevice currentDevice] name];
    out[@"UIDevice.name"] = @{
        @"real": realName ?: @"(không có)",
        @"fake": nm ?: @"(không có)",
        @"ok": @(st.enabled && nm && realName && ![nm isEqualToString:realName])
    };

    out[@"__meta"] = @{
        @"enabled": @(st.enabled),
        @"allowAny": @(st.allowAnyModel),
        @"bundle": [[NSBundle mainBundle] bundleIdentifier] ?: @"?"
    };

    return out;
}

BOOL RFPIsEnabled(void) { return [RFPStore shared].enabled; }

void RFPSetEnabled(BOOL on) {
    [RFPStore shared].enabled = on;
    RFPRefreshRuntimeCaches();
}

void RFPSetAllowAny(BOOL on) { [RFPStore shared].allowAnyModel = on; }

void RFPRandomNow(void) { [[RFPStore shared] regenerate]; }

void RFPRandomAndRestart(void) {
    [[RFPStore shared] regenerate];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        exit(0);
    });
}

// Full wipe: container + keychain + app groups, then hard exit so the app does
// not get a chance to write its old data back. The report is already saved in
// the keychain and shows up in the panel on the next launch.
void RFPDoFullWipe(void) {
    NSString *bid = [[NSBundle mainBundle] bundleIdentifier] ?: @"unknown";
    RFPWipeReport *r = RFPWipeAppData(bid);
    NSLog(@"[RFP] wipe %@ -> removed=%ld remaining=%ld failures=%lu",
          bid, (long)r.removedItems, (long)r.remainingItems, (unsigned long)r.failures.count);

    [[RFPStore shared] resetAfterWipe];
    RFPRefreshRuntimeCaches();
    exit(0);
}

#pragma mark - entry point

%ctor {
    @autoreleasepool {
        RFPStore *st = [RFPStore shared];
        gStore = st;
        [st reload];
        RFPRefreshRuntimeCaches();

        RFPInstallCHooks();
        %init;
        [RFPOverlay installLauncher];
    }
}
