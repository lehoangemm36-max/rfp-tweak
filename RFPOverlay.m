//
//  RFPOverlay.m
//  RFPCore  v1.1.0
//
//  A floating "RFP" dot in the top-right corner of the hooked app.
//  Tap it -> panel with:
//      - master switch
//      - pool switch (same screen / any iPhone)
//      - [RANDOM] and [RANDOM + RESTART]
//      - [XOÁ SẠCH DỮ LIỆU APP]  -> container + keychain + app groups, then exit
//      - [KIỂM TRA LẠI]          -> live inventory, proves what is left
//      - live self-check report (real vs fake, per field)
//      - report of the last wipe (read from the keychain, survives the wipe)
//

#import "RFPOverlay.h"
#import "RFPStore.h"
#import "RFPWipe.h"
#import <UIKit/UIKit.h>

static UIWindow *gLauncherWindow = nil;
static UIButton *gLauncherButton = nil;
static UIWindow *gPanelWindow = nil;

static NSString *RFPUIPath(void) {
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/.rfpui.plist"];
}

static UIWindowScene *RFPActiveWindowScene(void) {
    if (@available(iOS 13.0, *)) {
        UIApplication *app = [UIApplication sharedApplication];
        UIWindowScene *fallback = nil;
        for (UIScene *s in app.connectedScenes) {
            if (![s isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)s;
            if (ws.activationState == UISceneActivationStateForegroundActive) return ws;
            if (!fallback) fallback = ws;
        }
        return fallback;
    }
    return nil;
}

static NSString *RFPHumanBytes(unsigned long long b) {
    if (b < 1024) return [NSString stringWithFormat:@"%llu B", b];
    if (b < 1024ULL * 1024ULL) return [NSString stringWithFormat:@"%.1f KB", b / 1024.0];
    if (b < 1024ULL * 1024ULL * 1024ULL) return [NSString stringWithFormat:@"%.1f MB", b / (1024.0 * 1024.0)];
    return [NSString stringWithFormat:@"%.2f GB", b / (1024.0 * 1024.0 * 1024.0)];
}

#pragma mark - launcher root view (must NOT eat the app's touches)

@interface RFPLauncherRootView : UIView
@end

@implementation RFPLauncherRootView

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    // Nothing but the floating button is under the finger: let the touch fall
    // through to the app's own window. Without this the whole app stops
    // responding to taps, which is what the previous build did.
    if (v == self) return nil;
    return v;
}

@end

#pragma mark - panel

@interface RFPanelViewController : UIViewController
@end

@implementation RFPanelViewController {
    UILabel *_title;
    UILabel *_lblMaster;
    UILabel *_lblPool;
    UISwitch *_swMaster;
    UISwitch *_swPool;
    UIButton *_btnRandom;
    UIButton *_btnRestart;
    UIButton *_btnWipe;
    UIButton *_btnVerify;
    UIButton *_btnClose;
    UITextView *_report;
    BOOL _built;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.055 green:0.063 blue:0.078 alpha:0.98];
    [self buildUI];
}

- (void)buildUI {
    if (_built) return;
    _built = YES;

    _title = [[UILabel alloc] init];
    _title.text = @"RFP · Device Randomizer 1.1";
    _title.textColor = [UIColor whiteColor];
    _title.font = [UIFont boldSystemFontOfSize:16];
    [self.view addSubview:_title];

    _btnClose = [UIButton buttonWithType:UIButtonTypeSystem];
    [_btnClose setTitle:@"ĐÓNG" forState:UIControlStateNormal];
    [_btnClose setTitleColor:[UIColor colorWithWhite:0.7 alpha:1] forState:UIControlStateNormal];
    _btnClose.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    [_btnClose addTarget:self action:@selector(closePanel) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_btnClose];

    _lblMaster = [[UILabel alloc] init];
    _lblMaster.text = @"Bật giả lập thiết bị";
    _lblMaster.textColor = [UIColor colorWithWhite:0.9 alpha:1];
    _lblMaster.font = [UIFont systemFontOfSize:14];
    [self.view addSubview:_lblMaster];

    _swMaster = [[UISwitch alloc] init];
    _swMaster.onTintColor = [UIColor colorWithRed:0.12 green:0.71 blue:0.48 alpha:1];
    _swMaster.on = RFPIsEnabled();
    [_swMaster addTarget:self action:@selector(toggleMaster) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:_swMaster];

    _lblPool = [[UILabel alloc] init];
    _lblPool.text = @"Đổi mọi dòng iPhone (UI có thể lệch)";
    _lblPool.textColor = [UIColor colorWithWhite:0.9 alpha:1];
    _lblPool.font = [UIFont systemFontOfSize:14];
    _lblPool.numberOfLines = 2;
    [self.view addSubview:_lblPool];

    _swPool = [[UISwitch alloc] init];
    _swPool.onTintColor = [UIColor colorWithRed:0.95 green:0.55 blue:0.15 alpha:1];
    _swPool.on = [RFPStore shared].allowAnyModel;
    [_swPool addTarget:self action:@selector(togglePool) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:_swPool];

    _btnRandom = [UIButton buttonWithType:UIButtonTypeCustom];
    _btnRandom.backgroundColor = [UIColor colorWithRed:0.12 green:0.71 blue:0.48 alpha:1];
    _btnRandom.layer.cornerRadius = 10;
    [_btnRandom setTitle:@"🎲  RANDOM NGAY" forState:UIControlStateNormal];
    [_btnRandom setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _btnRandom.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    [_btnRandom addTarget:self action:@selector(doRandom) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_btnRandom];

    _btnRestart = [UIButton buttonWithType:UIButtonTypeCustom];
    _btnRestart.backgroundColor = [UIColor colorWithRed:0.95 green:0.55 blue:0.15 alpha:1];
    _btnRestart.layer.cornerRadius = 10;
    [_btnRestart setTitle:@"♻️  RANDOM + RESTART" forState:UIControlStateNormal];
    [_btnRestart setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _btnRestart.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    [_btnRestart addTarget:self action:@selector(doRandomRestart) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_btnRestart];

    _btnWipe = [UIButton buttonWithType:UIButtonTypeCustom];
    _btnWipe.backgroundColor = [UIColor colorWithRed:0.72 green:0.15 blue:0.16 alpha:1];
    _btnWipe.layer.cornerRadius = 10;
    [_btnWipe setTitle:@"🧹  XOÁ SẠCH DỮ LIỆU APP" forState:UIControlStateNormal];
    [_btnWipe setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _btnWipe.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    [_btnWipe addTarget:self action:@selector(confirmWipe) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_btnWipe];

    _btnVerify = [UIButton buttonWithType:UIButtonTypeCustom];
    _btnVerify.backgroundColor = [UIColor colorWithWhite:0.13 alpha:1];
    _btnVerify.layer.cornerRadius = 8;
    _btnVerify.layer.borderWidth = 1;
    _btnVerify.layer.borderColor = [UIColor colorWithWhite:0.28 alpha:1].CGColor;
    [_btnVerify setTitle:@"🔍  KIỂM TRA LẠI DỮ LIỆU + THIẾT BỊ" forState:UIControlStateNormal];
    [_btnVerify setTitleColor:[UIColor colorWithWhite:0.85 alpha:1] forState:UIControlStateNormal];
    _btnVerify.titleLabel.font = [UIFont boldSystemFontOfSize:12];
    [_btnVerify addTarget:self action:@selector(refreshReport) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_btnVerify];

    _report = [[UITextView alloc] init];
    _report.backgroundColor = [UIColor colorWithWhite:0.02 alpha:1];
    _report.textColor = [UIColor colorWithWhite:0.82 alpha:1];
    _report.font = [UIFont fontWithName:@"Menlo" size:9] ?: [UIFont systemFontOfSize:9];
    _report.editable = NO;
    _report.selectable = YES;
    _report.layer.cornerRadius = 8;
    _report.textContainerInset = UIEdgeInsetsMake(8, 8, 8, 8);
    [self.view addSubview:_report];

    [self refreshReport];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];

    CGRect b = self.view.bounds;
    CGFloat W = b.size.width;
    CGFloat pad = 16;
    CGFloat y = 44;
    if (@available(iOS 11.0, *)) {
        y = self.view.safeAreaInsets.top + 6;
    }

    _title.frame = CGRectMake(pad, y, W - 120, 22);
    _btnClose.frame = CGRectMake(W - pad - 64, y - 5, 64, 32);
    y += 38;

    _lblMaster.frame = CGRectMake(pad, y, W - pad * 2 - 70, 24);
    _swMaster.frame = CGRectMake(W - pad - 51, y - 3, 51, 31);
    y += 34;

    _lblPool.frame = CGRectMake(pad, y, W - pad * 2 - 70, 34);
    _swPool.frame = CGRectMake(W - pad - 51, y + 2, 51, 31);
    y += 44;

    CGFloat bw = (W - pad * 2 - 10) / 2.0;
    _btnRandom.frame = CGRectMake(pad, y, bw, 44);
    _btnRestart.frame = CGRectMake(pad + bw + 10, y, bw, 44);
    y += 44 + 10;

    _btnWipe.frame = CGRectMake(pad, y, W - pad * 2, 44);
    y += 44 + 8;

    _btnVerify.frame = CGRectMake(pad, y, W - pad * 2, 34);
    y += 34 + 8;

    CGFloat bottomInset = 0;
    if (@available(iOS 11.0, *)) bottomInset = self.view.safeAreaInsets.bottom;
    CGFloat h = b.size.height - y - bottomInset - 10;
    _report.frame = CGRectMake(pad, y, W - pad * 2, MAX(h, 90));
}

#pragma mark actions

- (void)toggleMaster {
    RFPSetEnabled(_swMaster.isOn);
    [self refreshReport];
}

- (void)togglePool {
    RFPSetAllowAny(_swPool.isOn);
    RFPRandomNow();
    [self refreshReport];
    [self toast:@"Đã đổi pool + random lại. Bấm RANDOM + RESTART để áp dụng."];
}

- (void)doRandom {
    RFPRandomNow();
    [self refreshReport];
    [self toast:@"Đã tạo fingerprint mới. Bấm RANDOM + RESTART để app dùng ngay."];
}

- (void)doRandomRestart {
    [self toast:@"Đang random và khởi động lại app..."];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        RFPRandomAndRestart();
    });
}

- (void)confirmWipe {
    NSString *bundle = [[NSBundle mainBundle] bundleIdentifier] ?: @"?";
    NSDictionary *inv = RFPContainerInventory();

    NSString *msg = [NSString stringWithFormat:
        @"Sẽ xoá VĨNH VIỄN, không hoàn tác được:\n\n"
        @"• Toàn bộ Documents / Library / tmp (%@ mục, %@)\n"
        @"• Toàn bộ Keychain (%ld mục)\n"
        @"• Toàn bộ container App Group dùng chung\n\n"
        @"App sẽ thoát ngay và mở lại như mới cài.\n"
        @"KHÔNG xoá được: dữ liệu trên server (phiên đăng nhập, danh sách thiết bị).\n\n"
        @"%@",
        inv[@"items"], RFPHumanBytes([inv[@"bytes"] unsignedLongLongValue]),
        (long)[inv[@"keychain"] integerValue], bundle];

    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá sạch dữ liệu app?"
                                                              message:msg
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"XOÁ SẠCH"
                                          style:UIAlertActionStyleDestructive
                                        handler:^(UIAlertAction *x) {
        // Wipe and exit in the same turn: nothing is left for the app to write
        // back. The report is already saved in the keychain.
        RFPDoFullWipe();
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)closePanel {
    if (gPanelWindow) {
        gPanelWindow.hidden = YES;
        gPanelWindow = nil;
    }
}

- (void)toast:(NSString *)msg {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"RFP"
                                                              message:msg
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark report

- (void)refreshReport {
    RFPStore *st = [RFPStore shared];
    NSString *bundle = [[NSBundle mainBundle] bundleIdentifier] ?: @"?";
    NSMutableString *s = [NSMutableString string];

    [s appendFormat:@"TRẠNG THÁI : %@\n", RFPIsEnabled() ? @"BẬT" : @"TẮT"];
    [s appendFormat:@"POOL      : %@\n", st.allowAnyModel ? @"mọi dòng iPhone" : @"cùng màn hình 414x736"];
    [s appendFormat:@"APP       : %@\n", bundle];
    [s appendString:@"══════════════════════════════\n"];

    // ---- container + keychain, right now ----
    NSDictionary *inv = RFPContainerInventory();
    [s appendString:@"DỮ LIỆU APP HIỆN TẠI\n"];
    [s appendFormat:@"  container : %@ mục, %@\n", inv[@"items"], RFPHumanBytes([inv[@"bytes"] unsignedLongLongValue])];
    [s appendFormat:@"  keychain  : %ld mục\n", (long)[inv[@"keychain"] integerValue]];
    NSArray *rows = inv[@"rows"];
    if ([rows isKindOfClass:[NSArray class]] && rows.count) {
        NSInteger shown = 0;
        for (NSDictionary *row in rows) {
            if (shown >= 6) { [s appendString:@"  · ...\n"]; break; }
            [s appendFormat:@"  · %@ : %@ mục\n", row[@"name"], row[@"items"]];
            shown++;
        }
    } else {
        [s appendString:@"  (container rỗng)\n"];
    }
    [s appendString:@"══════════════════════════════\n"];

    // ---- last wipe ----
    RFPWipeReport *last = RFPLastWipeReport(bundle);
    if (last) {
        [s appendString:@"LẦN XOÁ GẦN NHẤT\n"];
        [s appendString:[last summaryText]];
    } else {
        [s appendString:@"LẦN XOÁ GẦN NHẤT : chưa xoá lần nào\n"];
    }
    [s appendString:@"══════════════════════════════\n"];

    // ---- device fingerprint, real vs fake ----
    [s appendString:@"TỰ KIỂM TRA THIẾT BỊ\n"];
    NSDictionary *p = RFPProbeAll();
    NSArray *order = @[
        @"ProductType", @"ProductName", @"ModelNumber", @"HardwareModel",
        @"SerialNumber", @"UniqueDeviceID", @"WifiAddress", @"BluetoothAddress",
        @"InternationalMobileEquipmentIdentity", @"MLBSerialNumber",
        @"hw.machine", @"hw.model", @"hw.target",
        @"identifierForVendor", @"UIDevice.name"
    ];

    NSInteger okCount = 0, total = 0;
    for (NSString *k in order) {
        NSDictionary *row = p[k];
        if (![row isKindOfClass:[NSDictionary class]]) continue;
        BOOL ok = [row[@"ok"] boolValue];
        total++;
        if (ok) okCount++;
        [s appendFormat:@"%@ %@\n   real : %@\n   fake : %@\n",
         ok ? @"✅" : @"❌", k, row[@"real"], row[@"fake"]];
    }

    [s appendString:@"══════════════════════════════\n"];
    if (RFPIsEnabled()) {
        [s appendFormat:@"KẾT QUẢ: %ld/%ld trường đã đổi\n", (long)okCount, (long)total];
    } else {
        [s appendFormat:@"KẾT QUẢ: đang TẮT (0/%ld) — bật công tắc trên để áp dụng\n", (long)total];
    }

    _report.text = s;
    [_report setContentOffset:CGPointZero animated:NO];
}

@end

#pragma mark - launcher

@interface RFPOverlay ()
+ (void)scheduleLauncherBuild:(NSInteger)attempt;
+ (void)buildLauncher;
+ (void)handlePan:(UIPanGestureRecognizer *)g;
+ (void)openPanel;
@end

@implementation RFPOverlay

+ (void)installLauncher {
    [self scheduleLauncherBuild:0];
}

// On iOS 13+ a UIWindow without a windowScene simply never appears. Right after
// launch the scene may not be connected yet, so retry instead of giving up.
+ (void)scheduleLauncherBuild:(NSInteger)attempt {
    double delay = (attempt == 0) ? 2.0 : 1.5;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (gLauncherWindow) return;
        if (@available(iOS 13.0, *)) {
            if (!RFPActiveWindowScene() && attempt < 6) {
                [self scheduleLauncherBuild:attempt + 1];
                return;
            }
        }
        [self buildLauncher];
    });
}

+ (void)buildLauncher {
    if (gLauncherWindow) return;

    CGRect full = [UIScreen mainScreen].bounds;
    UIWindow *w = [[UIWindow alloc] initWithFrame:full];
    if (@available(iOS 13.0, *)) {
        UIWindowScene *scene = RFPActiveWindowScene();
        if (scene) w.windowScene = scene;   // required, otherwise the window never shows on iOS 13+
    }
    w.windowLevel = UIWindowLevelAlert + 50;
    w.backgroundColor = [UIColor clearColor];

    RFPLauncherRootView *rootView = [[RFPLauncherRootView alloc] initWithFrame:full];
    rootView.backgroundColor = [UIColor clearColor];

    UIViewController *root = [[UIViewController alloc] init];
    root.view = rootView;
    w.rootViewController = root;

    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(full.size.width - 58, 96, 44, 44);
    b.backgroundColor = [UIColor colorWithRed:0.12 green:0.71 blue:0.48 alpha:0.85];
    b.layer.cornerRadius = 22;
    b.layer.borderWidth = 1.5;
    b.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.9].CGColor;
    b.titleLabel.font = [UIFont boldSystemFontOfSize:12];
    [b setTitle:@"RFP" forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [b addTarget:self action:@selector(openPanel) forControlEvents:UIControlEventTouchUpInside];

    NSDictionary *ui = [NSDictionary dictionaryWithContentsOfFile:RFPUIPath()];
    if (ui[@"x"] && ui[@"y"]) {
        b.center = CGPointMake([ui[@"x"] doubleValue], [ui[@"y"] doubleValue]);
    }

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [b addGestureRecognizer:pan];

    [rootView addSubview:b];
    w.hidden = NO;

    gLauncherWindow = w;
    gLauncherButton = b;
}

+ (void)handlePan:(UIPanGestureRecognizer *)g {
    UIView *v = g.view;
    CGPoint t = [g translationInView:v.superview];
    v.center = CGPointMake(v.center.x + t.x, v.center.y + t.y);
    [g setTranslation:CGPointZero inView:v.superview];

    CGRect bounds = v.superview.bounds;
    CGFloat half = v.bounds.size.width / 2.0;
    CGFloat topSafe = 0;
    if (@available(iOS 11.0, *)) topSafe = v.superview.safeAreaInsets.top;
    CGFloat x = MIN(MAX(v.center.x, half + 4), bounds.size.width - half - 4);
    CGFloat y = MIN(MAX(v.center.y, topSafe + half + 4), bounds.size.height - half - 30);
    v.center = CGPointMake(x, y);

    if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        NSDictionary *ui = @{@"x": @(v.center.x), @"y": @(v.center.y)};
        [ui writeToFile:RFPUIPath() atomically:YES];
    }
}

+ (void)openPanel {
    if (gPanelWindow) {
        gPanelWindow.hidden = NO;
        return;
    }

    UIWindow *w = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    if (@available(iOS 13.0, *)) {
        UIWindowScene *scene = RFPActiveWindowScene();
        if (scene) w.windowScene = scene;
    }
    w.windowLevel = UIWindowLevelAlert + 60;
    w.backgroundColor = [UIColor colorWithRed:0.055 green:0.063 blue:0.078 alpha:0.98];
    w.rootViewController = [[RFPanelViewController alloc] init];
    w.hidden = NO;

    gPanelWindow = w;
}

@end
