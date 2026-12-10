/*
 * Agrypnia — On-Demand Closed-Lid Virtual Display & Panel Disconnect Controller
 *
 * Copyright (c) 2026 AotianNeo. MIT License.
 */

#import "agrypnia_vdisp.h"
#import <CoreGraphics/CoreGraphics.h>
#include <dlfcn.h>

/* Runtime-resolved CoreGraphics private classes (zero private header dependency) */
@interface AgrypniaCGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)width
                       height:(unsigned int)height
                  refreshRate:(double)refreshRate;
@end

@interface AgrypniaCGVirtualDisplaySettings : NSObject
@property (nonatomic) unsigned int hiDPI;
@property (nonatomic, copy) NSArray *modes;
@end

@interface AgrypniaCGVirtualDisplayDescriptor : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic) uint32_t vendorID;
@property (nonatomic) uint32_t productID;
@property (nonatomic) uint32_t serialNum;
@property (nonatomic) CGSize sizeInMillimeters;
@property (nonatomic) uint32_t maxPixelsWide;
@property (nonatomic) uint32_t maxPixelsHigh;
@property (nonatomic) CGPoint redPrimary;
@property (nonatomic) CGPoint greenPrimary;
@property (nonatomic) CGPoint bluePrimary;
@property (nonatomic) CGPoint whitePoint;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, copy) void (^terminationHandler)(id display, id error);
@end

@interface AgrypniaCGVirtualDisplay : NSObject
@property (nonatomic, readonly) CGDirectDisplayID displayID;
- (instancetype)initWithDescriptor:(id)descriptor;
- (BOOL)applySettings:(id)settings;
@end

typedef CGError (*CGSConfigureDisplayEnabled_fn)(
    CGDisplayConfigRef config, CGDirectDisplayID display, bool enabled);
typedef CGError (*CGSGetDisplayList_fn)(
    uint32_t maxDisplays, CGDirectDisplayID *displays, uint32_t *count);
typedef CGError (*SLSDetectDisplays_fn)(void);
typedef CFDictionaryRef (*CoreDisplay_DisplayCreateInfoDictionary_fn)(CGDirectDisplayID display);

static CGSConfigureDisplayEnabled_fn resolve_cgs_configure_display_enabled(void) {
    static CGSConfigureDisplayEnabled_fn fn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *h = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW);
        if (h) {
            fn = (CGSConfigureDisplayEnabled_fn)dlsym(h, "CGSConfigureDisplayEnabled");
        }
        if (!fn) {
            void *sl = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW);
            if (sl) {
                fn = (CGSConfigureDisplayEnabled_fn)dlsym(sl, "CGSConfigureDisplayEnabled");
            }
        }
    });
    return fn;
}

static CGSGetDisplayList_fn resolve_cgs_get_display_list(void) {
    static CGSGetDisplayList_fn fn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *h = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW);
        if (h) {
            fn = (CGSGetDisplayList_fn)dlsym(h, "CGSGetDisplayList");
        }
    });
    return fn;
}

static SLSDetectDisplays_fn resolve_sls_detect_displays(void) {
    static SLSDetectDisplays_fn fn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *sl = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW);
        if (sl) {
            fn = (SLSDetectDisplays_fn)dlsym(sl, "SLSDetectDisplays");
        }
    });
    return fn;
}

static CoreDisplay_DisplayCreateInfoDictionary_fn resolve_coredisplay_info(void) {
    static CoreDisplay_DisplayCreateInfoDictionary_fn fn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *cd = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_NOW);
        if (cd) {
            fn = (CoreDisplay_DisplayCreateInfoDictionary_fn)dlsym(
                cd, "CoreDisplay_DisplayCreateInfoDictionary");
        }
    });
    return fn;
}

/* Returns true for macOS's internal headless placeholder display
 * (vendor='unkn' 0x756e6b6e, model='virt' 0x76697274, or unnamed virtual device)
 * that WindowServer creates temporarily when closed with zero displays. */
static bool is_macos_headless_placeholder(CGDirectDisplayID d) {
    if (CGDisplayVendorNumber(d) == 0x756e6b6eU &&
        CGDisplayModelNumber(d) == 0x76697274U) {
        return true;
    }
    CoreDisplay_DisplayCreateInfoDictionary_fn infoFn = resolve_coredisplay_info();
    if (infoFn) {
        NSDictionary *info = CFBridgingRelease(infoFn(d));
        if ([info isKindOfClass:[NSDictionary class]] &&
            [info[@"kCGDisplayIsVirtualDevice"] boolValue]) {
            NSDictionary *names = info[@"DisplayProductName"];
            NSString *en = [names isKindOfClass:[NSDictionary class]] ? names[@"en_US"] : nil;
            if (!en || en.length == 0) {
                return true;
            }
        }
    }
    return false;
}

int agrypnia_vdisp_force_restore_builtin(uint32_t *out_last_display_id) {
    CGSConfigureDisplayEnabled_fn enable_fn = resolve_cgs_configure_display_enabled();
    CGSGetDisplayList_fn list_fn = resolve_cgs_get_display_list();
    SLSDetectDisplays_fn detect_fn = resolve_sls_detect_displays();

    CGDirectDisplayID candidates[32];
    uint32_t cnt = 0;
    if (list_fn && list_fn(32, candidates, &cnt) == kCGErrorSuccess && cnt > 0) {
        /* Includes offline / soft-disconnected built-in displays */
    } else {
        CGGetOnlineDisplayList(32, candidates, &cnt);
    }

    int restored = 0;
    uint32_t last_id = kCGNullDirectDisplay;

    if (enable_fn) {
        CGDisplayConfigRef cfg = NULL;
        if (CGBeginDisplayConfiguration(&cfg) == kCGErrorSuccess && cfg) {
            for (uint32_t i = 0; i < cnt; i++) {
                CGDirectDisplayID d = candidates[i];
                if (CGDisplayIsBuiltin(d)) {
                    if (enable_fn(cfg, d, true) == kCGErrorSuccess) {
                        CGConfigureDisplayOrigin(cfg, d, 0, 0);
                        restored++;
                        last_id = d;
                    }
                }
            }
            if (restored == 0) {
                /* Fallback for Apple Silicon primary panel slot 0x1 */
                if (CGDisplayIsBuiltin((CGDirectDisplayID)1) &&
                    enable_fn(cfg, (CGDirectDisplayID)1, true) == kCGErrorSuccess) {
                    CGConfigureDisplayOrigin(cfg, (CGDirectDisplayID)1, 0, 0);
                    restored = 1;
                    last_id = 1;
                }
            }
            if (restored > 0) {
                CGCompleteDisplayConfiguration(cfg, kCGConfigureForSession);
            } else {
                CGCancelDisplayConfiguration(cfg);
            }
        }
    }

    if (detect_fn) {
        detect_fn();
    }

    /* Wake panel backlight immediately if WindowServer put display to sleep */
    IOPMAssertionID actID = kIOPMNullAssertionID;
    IOPMAssertionDeclareUserActivity(
        CFSTR("Agrypnia emergency built-in display restore"),
        kIOPMUserActiveLocal, &actID);

    if (out_last_display_id) {
        *out_last_display_id = last_id;
    }
    return restored;
}

static bool can_safely_disconnect_builtin(void) {
#if defined(__arm64__)
    return resolve_cgs_configure_display_enabled() != NULL;
#else
    /* Intel Macs do not power down backlights on soft-disconnect and can
     * lose display recovery across lid events; keep built-in enabled there. */
    return false;
#endif
}

void agrypnia_vdisp_check_support(bool *out_has_vdisp, bool *out_has_disconnect) {
    Class descCls = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class modeCls = NSClassFromString(@"CGVirtualDisplayMode");
    Class setCls  = NSClassFromString(@"CGVirtualDisplaySettings");
    Class dispCls = NSClassFromString(@"CGVirtualDisplay");
    bool has_vd = (descCls != Nil && modeCls != Nil && setCls != Nil && dispCls != Nil);
    bool has_dc = can_safely_disconnect_builtin();
    if (out_has_vdisp) *out_has_vdisp = has_vd;
    if (out_has_disconnect) *out_has_disconnect = has_dc;
}

void agrypnia_vdisp_print_active_displays(void) {
    CGDirectDisplayID ds[16];
    uint32_t cnt = 0;
    if (CGGetOnlineDisplayList(16, ds, &cnt) != kCGErrorSuccess || cnt == 0) {
        printf("  Active Display                 : none\n");
        return;
    }
    CoreDisplay_DisplayCreateInfoDictionary_fn infoFn = resolve_coredisplay_info();
    for (uint32_t i = 0; i < cnt; i++) {
        CGDirectDisplayID d = ds[i];
        bool is_builtin = CGDisplayIsBuiltin(d);
        bool is_virt = false;
        NSString *name = nil;
        if (infoFn) {
            NSDictionary *info = CFBridgingRelease(infoFn(d));
            if ([info isKindOfClass:[NSDictionary class]]) {
                is_virt = [info[@"kCGDisplayIsVirtualDevice"] boolValue];
                NSDictionary *names = info[@"DisplayProductName"];
                if ([names isKindOfClass:[NSDictionary class]]) {
                    name = names[@"en_US"] ?: names[@"en"];
                }
            }
        }
        const char *kind = is_builtin ? "Built-in" : (is_virt ? "Virtual" : "External");
        CGDisplayModeRef m = CGDisplayCopyDisplayMode(d);
        if (m) {
            size_t lw = CGDisplayModeGetWidth(m);
            size_t lh = CGDisplayModeGetHeight(m);
            size_t pw = CGDisplayModeGetPixelWidth(m);
            size_t ph = CGDisplayModeGetPixelHeight(m);
            double hz = CGDisplayModeGetRefreshRate(m);
            bool hidpi = (pw > lw);
            NSString *label = (name.length > 0)
                ? [NSString stringWithFormat:@" \"%@\"", name]
                : @"";
            printf("  Active Display                 : 0x%x %s%s · %zux%zu%s (%zux%zu px) @ %.0f Hz\n",
                   d, kind, label.UTF8String,
                   lw, lh,
                   hidpi ? " HiDPI" : "",
                   pw, ph,
                   hz);
            CGDisplayModeRelease(m);
        } else {
            printf("  Active Display                 : 0x%x %s\n", d, kind);
        }
    }
}

static NSString *const kPrefHighRefreshPromoted = @"AgrypniaHighRefreshPromotedV1";

@interface AgrypniaVirtualDisplayController ()
@property (nonatomic, copy) AgrypniaVDispLogBlock logHandler;
@property (nonatomic, copy) AgrypniaVDispChangeBlock changeHandler;
@property (nonatomic, strong) id virtualDisplay;
@property (nonatomic) CGDirectDisplayID virtualDisplayID;
@property (nonatomic) CGDirectDisplayID builtinDisplayID;
@property (nonatomic) uint32_t builtinW;
@property (nonatomic) uint32_t builtinH;
@property (nonatomic) CGSize builtinMM;
@property (nonatomic) uint32_t virtualW;
@property (nonatomic) uint32_t virtualH;
@property (nonatomic) uint32_t virtualHz;
@property (nonatomic) bool supported;
@property (nonatomic) bool canDisconnect;
@property (nonatomic) bool builtinDisconnected;
@property (nonatomic) bool hasPhysicalExternal;
@property (nonatomic) bool pendingSmoothTeardown;
@property (nonatomic) bool recoveryLockout;
@property (nonatomic) bool reconfigRegistered;
@property (nonatomic) bool hasLastSnap;
@property (nonatomic) agrypnia_snapshot_t lastSnap;
@property (nonatomic) uint64_t generation;
@property (nonatomic) int reassertAttempts;
- (void)handleDisplayReconfigurationCompleted;
@end

static void on_cg_display_reconfig(CGDirectDisplayID display,
                                   CGDisplayChangeSummaryFlags flags,
                                   void *userInfo) {
    (void)display;
    if (flags & kCGDisplayBeginConfigurationFlag) {
        return;
    }
    AgrypniaVirtualDisplayController *ctrl =
        (__bridge AgrypniaVirtualDisplayController *)userInfo;
    if (!ctrl) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [ctrl handleDisplayReconfigurationCompleted];
    });
}

@implementation AgrypniaVirtualDisplayController

- (instancetype)initWithLogHandler:(AgrypniaVDispLogBlock)logHandler
                     changeHandler:(AgrypniaVDispChangeBlock)changeHandler {
    self = [super init];
    if (self) {
        _logHandler = [logHandler copy];
        _changeHandler = [changeHandler copy];
        _enabled = true;
        _virtualDisplayID = kCGNullDirectDisplay;
        _builtinDisplayID = kCGNullDirectDisplay;
        _builtinW = 1728;
        _builtinH = 1117;
        _builtinMM = CGSizeMake(345.0, 223.0);

        bool has_vd = false, has_dc = false;
        agrypnia_vdisp_check_support(&has_vd, &has_dc);
        _supported = has_vd;
        _canDisconnect = has_dc;

        [self refreshDisplayTopology];

        if (CGDisplayRegisterReconfigurationCallback(
                on_cg_display_reconfig, (__bridge void *)self) == kCGErrorSuccess) {
            _reconfigRegistered = true;
        }
    }
    return self;
}

- (void)dealloc {
    [self shutdown];
}

- (void)emitLog:(NSString *)msg {
    if (self.logHandler && msg.length > 0) {
        self.logHandler(msg);
    }
}

- (void)emitChange {
    if (self.changeHandler) {
        self.changeHandler([self currentStatus]);
    }
}

- (agrypnia_vdisp_status_t)currentStatus {
    agrypnia_vdisp_status_t st;
    memset(&st, 0, sizeof(st));
    st.supported = self.supported;
    st.can_disconnect_builtin = self.canDisconnect;
    st.active = (self.virtualDisplay != nil && self.virtualDisplayID != kCGNullDirectDisplay);
    st.builtin_disconnected = self.builtinDisconnected;
    st.has_physical_external = self.hasPhysicalExternal;
    st.virtual_display_id = self.virtualDisplayID;
    st.builtin_display_id = self.builtinDisplayID;
    st.width = st.active ? self.virtualW : self.builtinW;
    st.height = st.active ? self.virtualH : self.builtinH;
    st.refresh_hz = st.active ? (self.virtualHz > 0 ? self.virtualHz : 120) : 0;
    return st;
}

- (void)refreshDisplayTopology {
    CGDirectDisplayID ds[16];
    uint32_t cnt = 0;
    if (CGGetOnlineDisplayList(16, ds, &cnt) != kCGErrorSuccess) {
        return;
    }

    bool extFound = false;
    for (uint32_t i = 0; i < cnt; i++) {
        CGDirectDisplayID d = ds[i];
        if (CGDisplayIsBuiltin(d)) {
            self.builtinDisplayID = d;
            size_t lw = CGDisplayPixelsWide(d);
            size_t lh = CGDisplayPixelsHigh(d);
            if (lw >= 800 && lh >= 600) {
                self.builtinW = (uint32_t)lw;
                self.builtinH = (uint32_t)lh;
            }
            CGSize mm = CGDisplayScreenSize(d);
            if (mm.width >= 150.0 && mm.height >= 100.0) {
                self.builtinMM = mm;
            }
        } else if (d == self.virtualDisplayID) {
            CGDisplayModeRef curMode = CGDisplayCopyDisplayMode(d);
            if (curMode) {
                size_t cw = CGDisplayModeGetWidth(curMode);
                size_t ch = CGDisplayModeGetHeight(curMode);
                double hz = CGDisplayModeGetRefreshRate(curMode);
                if (cw >= 800 && ch >= 600) {
                    self.virtualW = (uint32_t)cw;
                    self.virtualH = (uint32_t)ch;
                }
                if (hz > 1.0) {
                    self.virtualHz = (uint32_t)(hz + 0.5);
                }
                CGDisplayModeRelease(curMode);
            }
        } else if (!is_macos_headless_placeholder(d)) {
            extFound = true;
        }
    }
    self.hasPhysicalExternal = extFound;
}

- (bool)setBuiltinDisplayEnabled:(bool)enable makeOrigin:(CGDirectDisplayID)originID outErr:(CGError *)outErr {
    CGSConfigureDisplayEnabled_fn fn = resolve_cgs_configure_display_enabled();
    if (!fn || self.builtinDisplayID == kCGNullDirectDisplay) {
        if (outErr) *outErr = kCGErrorNotImplemented;
        return false;
    }

    CGDisplayConfigRef cfg = NULL;
    CGError err = CGBeginDisplayConfiguration(&cfg);
    if (err != kCGErrorSuccess || !cfg) {
        if (outErr) *outErr = err;
        return false;
    }

    if (originID != kCGNullDirectDisplay) {
        CGConfigureDisplayOrigin(cfg, originID, 0, 0);
    }

    err = fn(cfg, self.builtinDisplayID, enable);
    if (err != kCGErrorSuccess) {
        CGCancelDisplayConfiguration(cfg);
        if (outErr) *outErr = err;
        return false;
    }

    /* Strictly kCGConfigureForSession: never persist disabled built-in across reboots */
    err = CGCompleteDisplayConfiguration(cfg, kCGConfigureForSession);
    if (outErr) *outErr = err;
    return (err == kCGErrorSuccess);
}

- (void)restoreBuiltinIfNeededWithReason:(NSString *)reason {
    if (!self.builtinDisconnected) {
        return;
    }
    CGError err = kCGErrorSuccess;
    bool ok = [self setBuiltinDisplayEnabled:true
                                  makeOrigin:self.builtinDisplayID
                                      outErr:&err];
    self.builtinDisconnected = false;
    if (ok) {
        [self emitLog:[NSString stringWithFormat:@"Built-in panel 0x%x restored [%@]",
                       self.builtinDisplayID, reason]];
    } else {
        [self emitLog:[NSString stringWithFormat:@"Built-in panel restore err=%d [%@]",
                       (int)err, reason]];
    }
}

- (void)promoteFromLegacy60HzIfNeeded {
    if ([[NSUserDefaults standardUserDefaults] boolForKey:kPrefHighRefreshPromoted]) {
        return;
    }
    if (self.virtualDisplayID == kCGNullDirectDisplay ||
        !CGDisplayIsOnline(self.virtualDisplayID) ||
        CGDisplayIsAsleep(self.virtualDisplayID)) {
        return;
    }

    CGDisplayModeRef cur = CGDisplayCopyDisplayMode(self.virtualDisplayID);
    if (!cur) {
        return;
    }
    double curHz = CGDisplayModeGetRefreshRate(cur);
    size_t targetW = CGDisplayModeGetWidth(cur);
    size_t targetH = CGDisplayModeGetHeight(cur);
    CGDisplayModeRelease(cur);

    if (targetW < 800 || targetH < 600) {
        targetW = self.virtualW > 0 ? self.virtualW : 1728;
        targetH = self.virtualH > 0 ? self.virtualH : 1117;
    }

    /* Already running high refresh (e.g. fresh 120Hz or user-chosen 144Hz):
     * record migration complete and never override user preferences. */
    if (curHz >= 90.0) {
        self.virtualHz = (uint32_t)(curHz + 0.5);
        [[NSUserDefaults standardUserDefaults] setBool:YES forKey:kPrefHighRefreshPromoted];
        return;
    }

    /* One-time migration for users upgrading from v1.3.0/v1.3.1 whose
     * WindowServer persistent store saved a 60Hz-only mode: promote to 120Hz
     * HiDPI permanently so future launches keep high refresh automatically,
     * while respecting any explicit 60Hz/120Hz/144Hz choice the user makes later. */
    NSDictionary *opts = @{
        (__bridge NSString *)kCGDisplayShowDuplicateLowResolutionModes: @YES
    };
    CFArrayRef modes = CGDisplayCopyAllDisplayModes(
        self.virtualDisplayID, (__bridge CFDictionaryRef)opts);
    if (!modes || CFArrayGetCount(modes) == 0) {
        if (modes) CFRelease(modes);
        return;
    }

    CGDisplayModeRef best = NULL;
    double bestScore = -1.0;
    CFIndex n = CFArrayGetCount(modes);
    for (CFIndex i = 0; i < n; i++) {
        CGDisplayModeRef m = (CGDisplayModeRef)CFArrayGetValueAtIndex(modes, i);
        size_t mw = CGDisplayModeGetWidth(m);
        size_t mh = CGDisplayModeGetHeight(m);
        if (mw != targetW || mh != targetH) continue;

        double hz = CGDisplayModeGetRefreshRate(m);
        if (hz < 90.0) continue;

        bool hidpi = (CGDisplayModeGetPixelWidth(m) > mw);
        /* Prefer 120Hz HiDPI first so ProMotion / remote desktop matches cleanly */
        double score = (hidpi ? 1000.0 : 0.0) +
                       ((hz >= 119.0 && hz <= 121.0) ? 500.0 : hz);
        if (score > bestScore) {
            bestScore = score;
            best = m;
        }
    }

    if (best) {
        CGDisplayConfigRef cfg = NULL;
        if (CGBeginDisplayConfiguration(&cfg) == kCGErrorSuccess && cfg) {
            if (CGConfigureDisplayWithDisplayMode(cfg, self.virtualDisplayID, best, NULL) == kCGErrorSuccess &&
                CGCompleteDisplayConfiguration(cfg, kCGConfigurePermanently) == kCGErrorSuccess) {
                double newHz = CGDisplayModeGetRefreshRate(best);
                self.virtualHz = (uint32_t)(newHz + 0.5);
                [[NSUserDefaults standardUserDefaults] setBool:YES forKey:kPrefHighRefreshPromoted];
                [self emitLog:[NSString stringWithFormat:@"Upgraded virtual display 0x%x to %uHz HiDPI",
                               self.virtualDisplayID, self.virtualHz]];
                [self emitChange];
            } else {
                CGCancelDisplayConfiguration(cfg);
            }
        }
    }
    CFRelease(modes);
}

- (void)waitForVirtualOnlineAndDisconnect:(uint64_t)gen attempt:(int)attempt {
    if (self.generation != gen || !self.virtualDisplay) {
        return;
    }

    if (!CGDisplayIsOnline(self.virtualDisplayID)) {
        if (attempt < 15) {
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(100 * NSEC_PER_MSEC)),
                           dispatch_get_main_queue(), ^{
                [weakSelf waitForVirtualOnlineAndDisconnect:gen attempt:(attempt + 1)];
            });
        } else {
            [self emitLog:[NSString stringWithFormat:@"Virtual display 0x%x did not come online in time",
                           self.virtualDisplayID]];
            [self emitChange];
        }
        return;
    }

    [self promoteFromLegacy60HzIfNeeded];
    [self refreshDisplayTopology];
    if (self.hasPhysicalExternal) {
        [self teardownImmediate:@"external-display-detected"];
        return;
    }

    uint32_t hz = self.virtualHz > 0 ? self.virtualHz : 120;
    if (self.canDisconnect && self.builtinDisplayID != kCGNullDirectDisplay) {
        /* With CGVirtualDisplay online and lid closed, WindowServer/IOMFB enters
         * native Clamshell DesktopMode (DesktopMode=1) and powers off display_id=1
         * automatically. Only invoke CGSConfigureDisplayEnabled(false) if the
         * built-in display is STILL online after 400ms (belt-and-suspenders). */
        if (!CGDisplayIsOnline(self.builtinDisplayID) || CGDisplayIsAsleep(self.builtinDisplayID)) {
            [self emitLog:[NSString stringWithFormat:@"Virtual %ux%u@%uHz (0x%x) · IOMFB OFF",
                           self.virtualW, self.virtualH, hz, self.virtualDisplayID]];
        } else if (attempt < 4) {
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(150 * NSEC_PER_MSEC)),
                           dispatch_get_main_queue(), ^{
                [weakSelf waitForVirtualOnlineAndDisconnect:gen attempt:(attempt + 1)];
            });
            return;
        } else {
            CGError err = kCGErrorSuccess;
            if ([self setBuiltinDisplayEnabled:false
                                    makeOrigin:self.virtualDisplayID
                                        outErr:&err]) {
                self.builtinDisconnected = true;
                [self emitLog:[NSString stringWithFormat:@"Virtual %ux%u@%uHz (0x%x) · panel OFF",
                               self.virtualW, self.virtualH, hz, self.virtualDisplayID]];
            } else {
                [self emitLog:[NSString stringWithFormat:@"Virtual %ux%u@%uHz (0x%x) · err=%d",
                               self.virtualW, self.virtualH, hz, self.virtualDisplayID, (int)err]];
            }
        }
    } else {
        [self emitLog:[NSString stringWithFormat:@"Virtual %ux%u@%uHz online (0x%x)",
                       self.virtualW, self.virtualH, hz, self.virtualDisplayID]];
    }

    [self emitChange];
}

- (void)activateVirtualDisplay {
    if (!self.supported) {
        return;
    }

    if (self.virtualDisplay != nil) {
        if (self.pendingSmoothTeardown) {
            self.generation++;
            self.pendingSmoothTeardown = false;
            [self waitForVirtualOnlineAndDisconnect:self.generation attempt:0];
        }
        return;
    }

    [self refreshDisplayTopology];
    if (self.hasPhysicalExternal) {
        return;
    }

    Class descCls = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class modeCls = NSClassFromString(@"CGVirtualDisplayMode");
    Class setCls  = NSClassFromString(@"CGVirtualDisplaySettings");
    Class dispCls = NSClassFromString(@"CGVirtualDisplay");
    if (!descCls || !modeCls || !setCls || !dispCls) {
        return;
    }

    self.generation++;
    uint64_t gen = self.generation;
    self.pendingSmoothTeardown = false;
    self.reassertAttempts = 0;

    uint32_t w = self.builtinW >= 800 ? self.builtinW : 1728;
    uint32_t h = self.builtinH >= 600 ? self.builtinH : 1117;

    AgrypniaCGVirtualDisplayDescriptor *desc = [[descCls alloc] init];
    desc.name = @"Agrypnia Virtual Display";
    desc.vendorID = 0x4147;
    desc.productID = 0x0001;
    desc.serialNum = 0x0001;
    desc.maxPixelsWide = (w * 2 > 5120) ? (w * 2) : 5120;
    desc.maxPixelsHigh = (h * 2 > 3200) ? (h * 2) : 3200;
    desc.sizeInMillimeters = (self.builtinMM.width >= 150.0 && self.builtinMM.height >= 100.0)
        ? self.builtinMM
        : CGSizeMake(345.0, 223.0);
    desc.redPrimary   = CGPointMake(0.680, 0.320);
    desc.greenPrimary = CGPointMake(0.265, 0.690);
    desc.bluePrimary  = CGPointMake(0.150, 0.060);
    desc.whitePoint   = CGPointMake(0.3127, 0.3290);
    desc.queue = dispatch_get_main_queue();

    __weak typeof(self) weakSelf = self;
    desc.terminationHandler = ^(id display, id error) {
        (void)display;
        (void)error;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.virtualDisplay = nil;
            strongSelf.virtualDisplayID = kCGNullDirectDisplay;
            [strongSelf restoreBuiltinIfNeededWithReason:@"vdisp-terminated"];
            [strongSelf emitChange];
        });
    };

    AgrypniaCGVirtualDisplay *vd = [[dispCls alloc] initWithDescriptor:desc];
    if (!vd || vd.displayID == kCGNullDirectDisplay) {
        [self emitLog:@"Failed to instantiate CGVirtualDisplay"];
        return;
    }

    const uint32_t presetModes[][2] = {
        { w, h },
        { 1920, 1200 },
        { 1920, 1080 },
        { 2560, 1600 },
        { 2560, 1440 },
        { 1440, 900  }
    };
    const CGFloat refreshRates[] = { 120.0, 144.0, 60.0 };
    NSMutableArray *modes = [NSMutableArray array];
    for (size_t i = 0; i < sizeof(presetModes) / sizeof(presetModes[0]); i++) {
        uint32_t mw = presetModes[i][0];
        uint32_t mh = presetModes[i][1];
        bool dup = false;
        for (size_t j = 0; j < i; j++) {
            if (presetModes[j][0] == mw && presetModes[j][1] == mh) {
                dup = true;
                break;
            }
        }
        if (dup) continue;
        for (size_t r = 0; r < sizeof(refreshRates) / sizeof(refreshRates[0]); r++) {
            id m = [[modeCls alloc] initWithWidth:mw height:mh refreshRate:refreshRates[r]];
            if (m) [modes addObject:m];
        }
    }

    AgrypniaCGVirtualDisplaySettings *settings = [[setCls alloc] init];
    settings.hiDPI = 1;
    settings.modes = modes;
    if (![vd applySettings:settings]) {
        [self emitLog:@"CGVirtualDisplay applySettings failed"];
        return;
    }

    self.virtualDisplay = vd;
    self.virtualDisplayID = vd.displayID;
    self.virtualW = w;
    self.virtualH = h;
    self.virtualHz = 120;
    [self emitChange];

    [self waitForVirtualOnlineAndDisconnect:gen attempt:0];

    /* Backup post-sync check after WindowServer completes kCGSDisplayDidReconfigure2 */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(450 * NSEC_PER_MSEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.generation != gen || !strongSelf.virtualDisplay) return;
        [strongSelf promoteFromLegacy60HzIfNeeded];
        [strongSelf refreshDisplayTopology];
        [strongSelf emitChange];
    });
}

- (void)finishSmoothTeardown:(uint64_t)gen attempt:(int)attempt {
    if (self.generation != gen) {
        return;
    }

    if (self.builtinDisplayID != kCGNullDirectDisplay &&
        !CGDisplayIsOnline(self.builtinDisplayID) &&
        attempt < 4) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(200 * NSEC_PER_MSEC)),
                       dispatch_get_main_queue(), ^{
            [weakSelf finishSmoothTeardown:gen attempt:(attempt + 1)];
        });
        return;
    }

    self.pendingSmoothTeardown = false;
    if (self.virtualDisplay) {
        CGDirectDisplayID oldID = self.virtualDisplayID;
        self.virtualDisplay = nil;
        self.virtualDisplayID = kCGNullDirectDisplay;
        [self emitLog:[NSString stringWithFormat:@"Lid open · virtual 0x%x released", oldID]];
    }
    [self emitChange];
}

- (void)deactivateSmoothForLidOpen {
    if (!self.virtualDisplay && !self.builtinDisconnected) {
        return;
    }
    if (self.pendingSmoothTeardown) {
        return;
    }

    self.generation++;
    uint64_t gen = self.generation;
    self.pendingSmoothTeardown = true;

    [self restoreBuiltinIfNeededWithReason:@"lid-open"];

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(350 * NSEC_PER_MSEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf finishSmoothTeardown:gen attempt:0];
    });
}

- (void)teardownImmediate:(NSString *)reason {
    self.generation++;
    self.pendingSmoothTeardown = false;

    [self restoreBuiltinIfNeededWithReason:reason];

    if (self.virtualDisplay) {
        CGDirectDisplayID oldID = self.virtualDisplayID;
        self.virtualDisplay = nil;
        self.virtualDisplayID = kCGNullDirectDisplay;
        [self emitLog:[NSString stringWithFormat:@"Virtual 0x%x released [%@]", oldID, reason]];
    }
    [self emitChange];
}

- (int)emergencyRestoreDisplay {
    self.generation++;
    self.pendingSmoothTeardown = false;
    /* Prevent immediate re-disconnect if lid sensor is stuck closed;
     * clears automatically once lid is seen open again. */
    if (self.hasLastSnap && self.lastSnap.lid_closed) {
        self.recoveryLockout = true;
    }

    uint32_t restoredID = kCGNullDirectDisplay;
    int restored = agrypnia_vdisp_force_restore_builtin(&restoredID);
    self.builtinDisconnected = false;
    if (restoredID != kCGNullDirectDisplay) {
        self.builtinDisplayID = restoredID;
    }

    if (self.virtualDisplay) {
        self.virtualDisplay = nil;
        self.virtualDisplayID = kCGNullDirectDisplay;
    }

    [self refreshDisplayTopology];
    [self emitLog:[NSString stringWithFormat:@"Emergency restore (⌃⌥⌘R): panel 0x%x online",
                   restoredID != kCGNullDirectDisplay ? restoredID : self.builtinDisplayID]];
    [self emitChange];
    return restored;
}

- (void)handleDisplayReconfigurationCompleted {
    [self refreshDisplayTopology];

    if (self.virtualDisplay != nil) {
        if (self.hasPhysicalExternal) {
            [self teardownImmediate:@"physical-monitor-attached"];
            return;
        }

        [self promoteFromLegacy60HzIfNeeded];

        /* WindowServer can try to reconnect the built-in display after wake;
         * re-disconnect it if the lid is still closed on AC in FullWake. */
        if (self.canDisconnect &&
            self.builtinDisconnected &&
            !self.pendingSmoothTeardown &&
            self.hasLastSnap &&
            self.lastSnap.lid_closed &&
            self.lastSnap.ac_attached &&
            !self.lastSnap.dark_wake &&
            self.builtinDisplayID != kCGNullDirectDisplay &&
            CGDisplayIsOnline(self.builtinDisplayID) &&
            self.reassertAttempts < 4) {
            self.reassertAttempts++;
            uint64_t gen = self.generation;
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(250 * NSEC_PER_MSEC)),
                           dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf || strongSelf.generation != gen || !strongSelf.virtualDisplay) return;
                if (strongSelf.hasLastSnap &&
                    strongSelf.lastSnap.lid_closed &&
                    strongSelf.lastSnap.ac_attached &&
                    !strongSelf.lastSnap.dark_wake &&
                    !strongSelf.hasPhysicalExternal &&
                    CGDisplayIsOnline(strongSelf.virtualDisplayID) &&
                    CGDisplayIsOnline(strongSelf.builtinDisplayID)) {
                    CGError err = kCGErrorSuccess;
                    if ([strongSelf setBuiltinDisplayEnabled:false
                                                  makeOrigin:strongSelf.virtualDisplayID
                                                      outErr:&err]) {
                        [strongSelf emitLog:[NSString stringWithFormat:
                                             @"Re-disconnected built-in panel 0x%x after display event",
                                             strongSelf.builtinDisplayID]];
                    }
                }
            });
        }
    } else if (self.hasLastSnap) {
        /* If a physical external display was unplugged while closed on AC,
         * evaluate whether we should now bring up the virtual display. */
        [self updateForSnapshot:self.lastSnap];
    }

    [self emitChange];
}

- (void)updateForSnapshot:(agrypnia_snapshot_t)snap {
    self.lastSnap = snap;
    self.hasLastSnap = true;

    [self refreshDisplayTopology];

    if (!self.enabled || !self.supported) {
        if (self.virtualDisplay || self.builtinDisconnected) {
            [self teardownImmediate:@"disabled"];
        }
        return;
    }

    /* Lid open: clear any recovery lockout, smoothly re-enable built-in, then drop virtual */
    if (!snap.lid_closed) {
        self.recoveryLockout = false;
        [self deactivateSmoothForLidOpen];
        return;
    }

    if (self.recoveryLockout) {
        return;
    }

    /* Physical external monitor present: let macOS native Clamshell Mode handle it */
    if (self.hasPhysicalExternal) {
        if (self.virtualDisplay || self.builtinDisconnected) {
            [self teardownImmediate:@"external-monitor"];
        }
        return;
    }

    /* User explicitly paused vigil */
    if (snap.phase == AGRYPNIA_PHASE_PAUSED) {
        if (self.virtualDisplay || self.builtinDisconnected) {
            [self teardownImmediate:@"vigil-paused"];
        }
        return;
    }

    /* Keep an already-active virtual display alive across closed-lid AC unplug
     * and brief DarkWake transitions: WindowServer sets DesktopModeAppliesOnBatteryPower=0
     * so battery sleep proceeds cleanly with zero 10s WindowServer sleep delay, and
     * re-plugging AC wakes into FullWake in ~8ms with DesktopMode=1 already armed. */
    if (self.virtualDisplay != nil) {
        return;
    }

    /* Spin up virtual display immediately on closed-lid + AC (even during brief
     * initial DarkWake transition so WindowServer sets DesktopMode=1 right away). */
    if (snap.holding_assertion && snap.ac_attached && snap.lid_closed) {
        [self activateVirtualDisplay];
    }
}

- (void)shutdown {
    if (self.reconfigRegistered) {
        CGDisplayRemoveReconfigurationCallback(on_cg_display_reconfig, (__bridge void *)self);
        self.reconfigRegistered = false;
    }
    [self teardownImmediate:@"shutdown"];
}

@end
