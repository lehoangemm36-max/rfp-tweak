//
//  RFPWipe.h
//  RFPCore
//
//  Wipes everything THIS app owns inside its own sandbox:
//    * contents of Documents / Library / tmp  (Preferences, Caches, cookies,
//      WebKit data, databases, media, logs - all of it)
//    * every other item that sits in the app container
//    * all keychain items this app is allowed to see
//    * contents of every App Group container the app is entitled to
//
//  It can NOT touch (no sandbox permission, no API):
//    * the server side of the app  (account sessions, "active devices" list)
//    * another app's container
//    * system snapshots, permissions, notification settings
//
//  The report is stored in the keychain, so it survives the wipe and can be
//  shown on the next launch - that is the proof the wipe really happened.
//

#import <Foundation/Foundation.h>

@interface RFPWipeReport : NSObject
@property (nonatomic, copy)   NSString *bundleID;
@property (nonatomic, assign) NSTimeInterval timestamp;
@property (nonatomic, copy)   NSString *homePath;
@property (nonatomic, assign) BOOL homeTrusted;          // container path sanity check
@property (nonatomic, assign) NSInteger removedItems;    // items deleted from the container
@property (nonatomic, assign) NSInteger remainingItems;  // items still there after the wipe
@property (nonatomic, assign) NSInteger keychainBefore;
@property (nonatomic, assign) NSInteger keychainAfter;
@property (nonatomic, assign) NSInteger keychainClassesDeleted;
@property (nonatomic, assign) NSInteger wipedGroupContainers;
@property (nonatomic, copy)   NSArray<NSString *> *failures;

- (BOOL)ok;
- (NSString *)summaryText;
- (NSDictionary *)dictionaryRepresentation;
+ (instancetype)reportFromDictionary:(NSDictionary *)d;
@end

// Synchronous, safe to call from inside the host app. Returns the report and
// persists it in the keychain.
FOUNDATION_EXPORT RFPWipeReport *RFPWipeAppData(NSString *bundleID);

// The report of the last wipe (survives the wipe), nil if this app never wiped.
FOUNDATION_EXPORT RFPWipeReport *RFPLastWipeReport(NSString *bundleID);

FOUNDATION_EXPORT void RFPClearLastWipeReport(NSString *bundleID);

// Live inventory of the container right now - used to show "what is left".
FOUNDATION_EXPORT NSDictionary *RFPContainerInventory(void);

// How many keychain items this app can currently see.
FOUNDATION_EXPORT NSInteger RFPKeychainItemCount(void);
