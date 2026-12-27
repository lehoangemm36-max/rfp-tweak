//
//  RFPOverlay.h
//  RFPCore
//

#import <Foundation/Foundation.h>

@interface RFPOverlay : NSObject
+ (void)installLauncher;
@end

// implemented in Tweak.xm
NSDictionary *RFPProbeAll(void);
BOOL RFPIsEnabled(void);
void RFPSetEnabled(BOOL on);
void RFPSetAllowAny(BOOL on);
void RFPRandomNow(void);
void RFPRandomAndRestart(void);
void RFPDoFullWipe(void);      // wipes app data + keychain, then exits
