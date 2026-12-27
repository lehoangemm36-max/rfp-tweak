//
//  RFPStore.h
//  RFPCore
//
//  Holds the generated (fake) device fingerprint for the current app process
//  and persists it inside the app's own container so it stays stable between
//  launches. Regenerating = the app sees a "new device" on next launch.
//

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>

@interface RFPStore : NSObject

@property (nonatomic, assign) BOOL enabled;        // master switch (persisted)
@property (nonatomic, assign) BOOL allowAnyModel;  // NO = same-screen pool only

+ (instancetype)shared;

- (void)reload;
- (void)save;
- (void)regenerate;
- (void)regenerateIfNeeded;

// accessors
- (NSString *)fakeStringForKey:(NSString *)key;
- (NSInteger)fakeIntegerForKey:(NSString *)key;
- (id)fakeObjectForKey:(NSString *)key;
- (CFTypeRef)copyFakeCFValueForKey:(NSString *)key;   // returns +1, caller releases

// raw hardware model as a plain string ("N71AP"), no NSData conversion.
// hw.model / hw.target need this, MobileGestalt needs the NSData form.
- (NSString *)rawHardwareModel;
- (NSInteger)cpuCount;

// diagnostics (real value captured the first time the app asks for it)
- (void)rememberReal:(CFTypeRef)value forKey:(NSString *)key;
- (NSString *)realDescriptionForKey:(NSString *)key;
- (NSString *)describeValue:(id)value;

// Reads the real answer while the hooks are momentarily bypassed.
// Used by the self-check panel so "real" is really the real value.
- (void)withSimulationDisabled:(void (^)(void))block;

// derived identities
- (NSString *)fakeIDFVForBundle:(NSString *)bundleID;
- (NSString *)fakeIDFA;
- (NSTimeInterval)bootOffset;

// after a full data wipe: drop everything from memory, no file is written.
- (void)resetAfterWipe;

// list of MobileGestalt keys we manage (used by the self-check panel)
- (NSArray<NSString *> *)managedMGKeys;

@end
