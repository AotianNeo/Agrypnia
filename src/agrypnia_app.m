/*
 * Agrypnia — Native AppKit Menu-Bar & Frosted HUD Control Surface
 *
 * Unified single binary:
 *   - Default launch (.app): Runs pure-C Agrypnia core directly on the main
 *     CFRunLoop + custom frosted-glass AppKit control panel & live status item.
 *   - CLI flags (--daemon / --status / --check): Pure headless C11 path without
 *     initializing NSApplication.
 *
 * Copyright (c) 2026 AotianNeo. MIT License.
 */

#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#include "agrypnia_core.h"

#include <getopt.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static NSString *const kPrefEnabled        = @"AgrypniaEnabled";
static NSString *const kPrefAcGrace        = @"AgrypniaAcGraceSec";
static NSString *const kPrefDisplaySleep   = @"AgrypniaDisplaySleep";
static NSString *const kPrefDisplaySettle  = @"AgrypniaDisplaySettleSec";
static NSString *const kLoginAgentLabel    = @"com.aotianneo.agrypnia.app";

static const CGFloat kPanelW = 364.0;
static const CGFloat kPanelH = 540.0;

/* -------------------------------------------------------------------------- */
/* Color Palette Helpers                                                      */
/* -------------------------------------------------------------------------- */

static NSColor *color_phase_accent(agrypnia_phase_t p) {
    switch (p) {
        case AGRYPNIA_PHASE_VIGIL_ARMED:
            return [NSColor colorWithSRGBRed:0.20 green:0.88 blue:0.68 alpha:1.0]; /* luminous emerald */
        case AGRYPNIA_PHASE_VIGIL_CLOSED:
            return [NSColor colorWithSRGBRed:0.22 green:0.78 blue:0.98 alpha:1.0]; /* crisp cyan */
        case AGRYPNIA_PHASE_EXTERNAL_DAEMON:
            return [NSColor colorWithSRGBRed:0.42 green:0.84 blue:0.98 alpha:1.0]; /* sky cyan */
        case AGRYPNIA_PHASE_PD_DEBOUNCE:
            return [NSColor colorWithSRGBRed:0.98 green:0.72 blue:0.24 alpha:1.0]; /* warm amber */
        case AGRYPNIA_PHASE_ENTITLEMENT_ERROR:
            return [NSColor colorWithSRGBRed:0.98 green:0.36 blue:0.38 alpha:1.0]; /* alert coral */
        case AGRYPNIA_PHASE_STANDBY_BATTERY:
        case AGRYPNIA_PHASE_PAUSED:
        default:
            return [NSColor colorWithSRGBRed:0.56 green:0.64 blue:0.76 alpha:1.0]; /* cool slate */
    }
}

static NSString *phase_title(agrypnia_phase_t p, int grace_rem) {
    switch (p) {
        case AGRYPNIA_PHASE_VIGIL_ARMED:       return @"VIGIL ARMED";
        case AGRYPNIA_PHASE_VIGIL_CLOSED:      return @"CLOSED · LUCID";
        case AGRYPNIA_PHASE_EXTERNAL_DAEMON:   return @"DAEMON VIGIL";
        case AGRYPNIA_PHASE_PD_DEBOUNCE:       return [NSString stringWithFormat:@"PD DEBOUNCE · %ds", grace_rem];
        case AGRYPNIA_PHASE_STANDBY_BATTERY:   return @"BATTERY STANDBY";
        case AGRYPNIA_PHASE_ENTITLEMENT_ERROR: return @"ENTITLEMENT DENIED";
        case AGRYPNIA_PHASE_PAUSED:
        default:                               return @"VIGIL PAUSED";
    }
}

/* -------------------------------------------------------------------------- */
/* Programmatic Retina Status Bar Glyph                                       */
/* -------------------------------------------------------------------------- */

static NSImage *make_menubar_icon(agrypnia_phase_t phase) {
    NSSize sz = NSMakeSize(18.0, 18.0);
    NSImage *img = [NSImage imageWithSize:sz flipped:NO drawingHandler:^BOOL(NSRect rect) {
        (void)rect;
        CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
        CGContextSetShouldAntialias(ctx, true);

        bool active = (phase == AGRYPNIA_PHASE_VIGIL_ARMED ||
                       phase == AGRYPNIA_PHASE_VIGIL_CLOSED ||
                       phase == AGRYPNIA_PHASE_EXTERNAL_DAEMON ||
                       phase == AGRYPNIA_PHASE_PD_DEBOUNCE);

        CGFloat alpha = (phase == AGRYPNIA_PHASE_PAUSED) ? 0.42 : 1.0;
        [[NSColor colorWithWhite:0.0 alpha:alpha] setStroke];
        [[NSColor colorWithWhite:0.0 alpha:alpha] setFill];

        /* Closed clamshell horizon arc */
        CGContextSetLineWidth(ctx, 1.65);
        CGContextSetLineCap(ctx, kCGLineCapRound);
        CGContextMoveToPoint(ctx, 2.2, 9.8);
        CGContextAddQuadCurveToPoint(ctx, 9.0, 15.8, 15.8, 9.8);
        CGContextStrokePath(ctx);

        /* Subtle lower eyelid horizon line */
        CGContextSetLineWidth(ctx, 1.15);
        CGContextMoveToPoint(ctx, 3.6, 8.8);
        CGContextAddQuadCurveToPoint(ctx, 9.0, 11.4, 14.4, 8.8);
        CGContextStrokePath(ctx);

        /* Central lucid core dot beneath canopy */
        if (active) {
            CGRect dot = CGRectMake(6.7, 3.6, 4.6, 4.6);
            CGContextFillEllipseInRect(ctx, dot);
        } else {
            CGContextSetLineWidth(ctx, 1.3);
            CGRect ring = CGRectMake(7.0, 3.9, 4.0, 4.0);
            CGContextStrokeEllipseInRect(ctx, ring);
        }

        if (phase == AGRYPNIA_PHASE_PAUSED) {
            CGContextSetLineWidth(ctx, 1.4);
            CGContextMoveToPoint(ctx, 3.5, 3.2);
            CGContextAddLineToPoint(ctx, 14.5, 14.8);
            CGContextStrokePath(ctx);
        }
        return YES;
    }];
    img.template = YES;
    return img;
}

/* -------------------------------------------------------------------------- */
/* Custom View: Header Eclipse Emblem                                         */
/* -------------------------------------------------------------------------- */

@interface AgrypniaEmblemView : NSView
@property (nonatomic) agrypnia_phase_t phase;
@end

@implementation AgrypniaEmblemView
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    CGContextSetShouldAntialias(ctx, true);

    CGRect b = self.bounds;
    CGFloat w = b.size.width;
    CGFloat h = b.size.height;
    NSColor *acc = color_phase_accent(self.phase);

    /* Rounded mini dark plate */
    NSBezierPath *plate = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(b, 0.5, 0.5)
                                                          xRadius:6.0 yRadius:6.0];
    [[NSColor colorWithSRGBRed:0.08 green:0.10 blue:0.16 alpha:0.95] setFill];
    [plate fill];
    [[acc colorWithAlphaComponent:0.35] setStroke];
    plate.lineWidth = 1.0;
    [plate stroke];

    /* Closed canopy arc */
    CGContextSetLineWidth(ctx, 1.6);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetRGBStrokeColor(ctx, 0.90, 0.94, 0.99, 0.92);
    CGContextMoveToPoint(ctx, w * 0.20, h * 0.55);
    CGContextAddQuadCurveToPoint(ctx, w * 0.50, h * 0.84, w * 0.80, h * 0.55);
    CGContextStrokePath(ctx);

    /* Core dot */
    [acc setFill];
    CGFloat r = w * 0.14;
    CGContextFillEllipseInRect(ctx, CGRectMake(w * 0.5 - r, h * 0.34 - r, r * 2.0, r * 2.0));
}
@end

/* -------------------------------------------------------------------------- */
/* Custom View: Hero Vigil Telemetry Ring & Status Card                       */
/* -------------------------------------------------------------------------- */

@interface AgrypniaHeroCard : NSView
@property (nonatomic) agrypnia_snapshot_t snap;
@property (nonatomic) int acGraceTotal;
@end

@implementation AgrypniaHeroCard

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    CGContextSetShouldAntialias(ctx, true);

    NSColor *acc = color_phase_accent(self.snap.phase);
    CGFloat ar = 0, ag = 0, ab = 0, aa = 1;
    [[acc colorUsingColorSpace:[NSColorSpace sRGBColorSpace]] getRed:&ar green:&ag blue:&ab alpha:&aa];

    CGRect bounds = self.bounds;

    /* Inset frosted card plate */
    NSBezierPath *card = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(bounds, 0.5, 0.5)
                                                         xRadius:13.0 yRadius:13.0];
    [[NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.048] setFill];
    [card fill];

    /* Subtle accent top-left ambient wash inside card */
    CGContextSaveGState(ctx);
    [card addClip];
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGFloat washCols[] = { ar, ag, ab, 0.16, ar, ag, ab, 0.0 };
    CGFloat washLocs[] = { 0.0, 1.0 };
    CGGradientRef wg = CGGradientCreateWithColorComponents(cs, washCols, washLocs, 2);
    CGPoint ringCenter = CGPointMake(44.0, bounds.size.height * 0.5);
    CGContextDrawRadialGradient(ctx, wg, ringCenter, 2.0, ringCenter, 130.0, 0);
    CGGradientRelease(wg);
    CGContextRestoreGState(ctx);

    [[acc colorWithAlphaComponent:0.28] setStroke];
    card.lineWidth = 1.0;
    [card stroke];

    /* Precision Telemetry Ring (left side) */
    CGFloat outerR = 23.0;
    for (int i = 0; i < 24; i++) {
        CGFloat ang = (CGFloat)i * (2.0 * M_PI / 24.0);
        bool major = (i % 6 == 0);
        CGFloat r1 = outerR - (major ? 4.2 : 2.2);
        CGContextSetLineWidth(ctx, major ? 1.1 : 0.7);
        CGContextSetRGBStrokeColor(ctx, 0.72, 0.80, 0.92, major ? 0.36 : 0.14);
        CGContextMoveToPoint(ctx, ringCenter.x + cos(ang) * r1, ringCenter.y + sin(ang) * r1);
        CGContextAddLineToPoint(ctx, ringCenter.x + cos(ang) * outerR, ringCenter.y + sin(ang) * outerR);
        CGContextStrokePath(ctx);
    }

    /* Track ring */
    CGFloat arcR = 16.5;
    CGContextSetLineWidth(ctx, 2.6);
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.10);
    CGContextAddArc(ctx, ringCenter.x, ringCenter.y, arcR, 0, 2.0 * M_PI, 0);
    CGContextStrokePath(ctx);

    /* Active vigil / countdown arc */
    CGFloat sweepFrac = 0.0;
    if (self.snap.phase == AGRYPNIA_PHASE_VIGIL_ARMED ||
        self.snap.phase == AGRYPNIA_PHASE_VIGIL_CLOSED ||
        self.snap.phase == AGRYPNIA_PHASE_EXTERNAL_DAEMON) {
        sweepFrac = 1.0;
    } else if (self.snap.phase == AGRYPNIA_PHASE_PD_DEBOUNCE && self.acGraceTotal > 0) {
        sweepFrac = (CGFloat)self.snap.grace_remaining_sec / (CGFloat)self.acGraceTotal;
        if (sweepFrac < 0.05) sweepFrac = 0.05;
        if (sweepFrac > 1.0) sweepFrac = 1.0;
    } else if (self.snap.phase == AGRYPNIA_PHASE_ENTITLEMENT_ERROR) {
        sweepFrac = 0.25;
    }

    if (sweepFrac > 0.0) {
        CGContextSaveGState(ctx);
        CGFloat shCol[4] = { ar, ag, ab, 0.65 };
        CGColorRef sh = CGColorCreate(cs, shCol);
        CGContextSetShadowWithColor(ctx, CGSizeZero, 6.0, sh);
        CGContextSetLineWidth(ctx, 2.8);
        CGContextSetLineCap(ctx, kCGLineCapRound);
        CGContextSetRGBStrokeColor(ctx, ar, ag, ab, 0.98);
        CGFloat startAng = M_PI * 0.5;
        CGFloat endAng = startAng - sweepFrac * 2.0 * M_PI;
        CGContextAddArc(ctx, ringCenter.x, ringCenter.y, arcR, startAng, endAng, 1);
        CGContextStrokePath(ctx);
        CGColorRelease(sh);
        CGContextRestoreGState(ctx);
    }

    /* Inner clamshell canopy + core dot */
    CGContextSetLineWidth(ctx, 1.5);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetRGBStrokeColor(ctx, 0.92, 0.96, 1.0, 0.90);
    CGContextMoveToPoint(ctx, ringCenter.x - 7.5, ringCenter.y + 1.0);
    CGContextAddQuadCurveToPoint(ctx, ringCenter.x, ringCenter.y + 8.5, ringCenter.x + 7.5, ringCenter.y + 1.0);
    CGContextStrokePath(ctx);

    CGContextSetRGBFillColor(ctx, ar, ag, ab, 1.0);
    CGContextFillEllipseInRect(ctx, CGRectMake(ringCenter.x - 3.2, ringCenter.y - 6.8, 6.4, 6.4));

    CGColorSpaceRelease(cs);

    /* Right side typography */
    CGFloat tx = 82.0;
    CGFloat tw = bounds.size.width - tx - 14.0;

    NSMutableParagraphStyle *truncStyle = [[NSMutableParagraphStyle alloc] init];
    truncStyle.lineBreakMode = NSLineBreakByTruncatingTail;

    NSString *title = phase_title(self.snap.phase, self.snap.grace_remaining_sec);
    NSDictionary *titleAttr = @{
        NSFontAttributeName: [NSFont systemFontOfSize:14.5 weight:NSFontWeightBold],
        NSForegroundColorAttributeName: [NSColor colorWithSRGBRed:0.96 green:0.98 blue:1.0 alpha:1.0],
        NSKernAttributeName: @0.7,
        NSParagraphStyleAttributeName: truncStyle
    };
    [title drawInRect:NSMakeRect(tx, bounds.size.height - 28.0, tw, 20.0) withAttributes:titleAttr];

    NSString *midLine = nil;
    if (self.snap.holding_assertion) {
        midLine = [NSString stringWithFormat:@"powerd #%u · AppliesOnLidClose", self.snap.assertion_id];
    } else if (self.snap.external_assertion) {
        midLine = [NSString stringWithFormat:@"Daemon pid=%d · AppliesOnLidClose", self.snap.external_pid];
    } else if (self.snap.phase == AGRYPNIA_PHASE_ENTITLEMENT_ERROR) {
        midLine = @"Denied (0xe00002c1) · Check SIP & AMFI";
    } else if (self.snap.phase == AGRYPNIA_PHASE_PAUSED) {
        midLine = @"Assertion released · Native lid sleep";
    } else {
        midLine = @"On battery · Native kernel lid sleep";
    }
    NSDictionary *midAttr = @{
        NSFontAttributeName: [NSFont monospacedSystemFontOfSize:10.0 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: [acc colorWithAlphaComponent:0.98],
        NSParagraphStyleAttributeName: truncStyle
    };
    [midLine drawInRect:NSMakeRect(tx, bounds.size.height - 47.0, tw, 15.0) withAttributes:midAttr];

    NSString *subLine = self.snap.sleep_disabled
        ? @"WARNING: Global SleepDisabled=1"
        : @"SleepDisabled=0 · Manual & idle sleep intact";
    NSColor *subCol = self.snap.sleep_disabled
        ? [NSColor colorWithSRGBRed:0.98 green:0.46 blue:0.44 alpha:1.0]
        : [NSColor colorWithSRGBRed:0.62 green:0.70 blue:0.80 alpha:0.95];
    NSDictionary *subAttr = @{
        NSFontAttributeName: [NSFont systemFontOfSize:10.3 weight:NSFontWeightRegular],
        NSForegroundColorAttributeName: subCol,
        NSParagraphStyleAttributeName: truncStyle
    };
    [subLine drawInRect:NSMakeRect(tx, 13.0, tw, 15.0) withAttributes:subAttr];
}
@end

/* -------------------------------------------------------------------------- */
/* Custom View: Precision Hardware Telemetry Metric Tile                      */
/* -------------------------------------------------------------------------- */

@interface AgrypniaMetricTile : NSView
@property (nonatomic, copy) NSString *label;
@property (nonatomic, copy) NSString *value;
@property (nonatomic, copy) NSString *caption;
@property (nonatomic, strong) NSColor *dotColor;
@end

@implementation AgrypniaMetricTile

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    CGRect b = self.bounds;
    NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(b, 0.5, 0.5)
                                                       xRadius:11.0 yRadius:11.0];
    [[NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.040] setFill];
    [bg fill];
    [[NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.085] setStroke];
    bg.lineWidth = 0.75;
    [bg stroke];

    /* Top label */
    NSDictionary *lblAttr = @{
        NSFontAttributeName: [NSFont systemFontOfSize:9.0 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: [NSColor colorWithSRGBRed:0.48 green:0.56 blue:0.67 alpha:1.0],
        NSKernAttributeName: @1.1
    };
    [self.label drawInRect:NSMakeRect(12.0, b.size.height - 19.0, b.size.width - 34.0, 12.0)
            withAttributes:lblAttr];

    /* Status indicator dot */
    if (self.dotColor) {
        CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
        CGContextSaveGState(ctx);
        [self.dotColor setFill];
        CGContextFillEllipseInRect(ctx, CGRectMake(b.size.width - 18.0, b.size.height - 16.5, 6.0, 6.0));
        CGContextRestoreGState(ctx);
    }

    /* Main value */
    NSDictionary *valAttr = @{
        NSFontAttributeName: [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: [NSColor colorWithSRGBRed:0.94 green:0.96 blue:0.99 alpha:1.0]
    };
    [self.value drawInRect:NSMakeRect(12.0, 21.0, b.size.width - 20.0, 18.0)
            withAttributes:valAttr];

    /* Technical sub-caption */
    NSDictionary *capAttr = @{
        NSFontAttributeName: [NSFont monospacedSystemFontOfSize:9.2 weight:NSFontWeightRegular],
        NSForegroundColorAttributeName: [NSColor colorWithSRGBRed:0.44 green:0.52 blue:0.63 alpha:0.95]
    };
    [self.caption drawInRect:NSMakeRect(12.0, 7.0, b.size.width - 20.0, 13.0)
              withAttributes:capAttr];
}
@end

/* -------------------------------------------------------------------------- */
/* Custom View: Frosted Section Container                                     */
/* -------------------------------------------------------------------------- */

@interface AgrypniaCardBox : NSView
@property (nonatomic) CGFloat radius;
@property (nonatomic, strong) NSColor *fillTint;
@end

@implementation AgrypniaCardBox
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0.5, 0.5)
                                                      xRadius:self.radius > 0 ? self.radius : 12.0
                                                      yRadius:self.radius > 0 ? self.radius : 12.0];
    [(self.fillTint ?: [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.040]) setFill];
    [p fill];
    [[NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.085] setStroke];
    p.lineWidth = 0.75;
    [p stroke];
}
@end

/* -------------------------------------------------------------------------- */
/* Custom Panel: Borderless Frosted HUD Window                                */
/* -------------------------------------------------------------------------- */

@interface AgrypniaPanel : NSPanel
@end

@implementation AgrypniaPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

/* -------------------------------------------------------------------------- */
/* Login Item Helper (~/Library/LaunchAgents/com.aotianneo.agrypnia.app.plist)*/
/* -------------------------------------------------------------------------- */

static NSString *login_agent_plist_path(void) {
    NSString *home = NSHomeDirectory();
    return [home stringByAppendingPathComponent:
            [NSString stringWithFormat:@"Library/LaunchAgents/%@.plist", kLoginAgentLabel]];
}

static bool is_launch_at_login_enabled(void) {
    return [[NSFileManager defaultManager] fileExistsAtPath:login_agent_plist_path()];
}

static bool set_launch_at_login(bool enable) {
    NSString *path = login_agent_plist_path();
    NSFileManager *fm = [NSFileManager defaultManager];
    if (!enable) {
        if ([fm fileExistsAtPath:path]) {
            return [fm removeItemAtPath:path error:nil];
        }
        return true;
    }

    NSString *dir = [path stringByDeletingLastPathComponent];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];

    NSString *execPath = [[NSBundle mainBundle] executablePath];
    if (!execPath || execPath.length == 0) {
        execPath = [[[NSProcessInfo processInfo] arguments] firstObject];
    }

    NSDictionary *plist = @{
        @"Label": kLoginAgentLabel,
        @"ProgramArguments": @[execPath],
        @"RunAtLoad": @YES,
        @"KeepAlive": @NO,
        @"ProcessType": @"Interactive"
    };
    return [plist writeToFile:path atomically:YES];
}

/* -------------------------------------------------------------------------- */
/* Main AppKit Controller & Delegate                                          */
/* -------------------------------------------------------------------------- */

@interface AgrypniaAppDelegate : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property (nonatomic, strong) NSStatusItem *statusItem;
@property (nonatomic, strong) AgrypniaPanel *panel;
@property (nonatomic, strong) NSView *panelRoot;
@property (nonatomic, strong) AgrypniaEmblemView *emblemView;
@property (nonatomic, strong) NSSwitch *masterSwitch;
@property (nonatomic, strong) AgrypniaHeroCard *heroCard;
@property (nonatomic, strong) AgrypniaMetricTile *tilePower;
@property (nonatomic, strong) AgrypniaMetricTile *tileLid;
@property (nonatomic, strong) AgrypniaMetricTile *tileSleep;
@property (nonatomic, strong) AgrypniaMetricTile *tileDisplay;
@property (nonatomic, strong) NSSegmentedControl *graceSeg;
@property (nonatomic, strong) NSSegmentedControl *displaySeg;
@property (nonatomic, strong) NSSwitch *loginSwitch;
@property (nonatomic, strong) NSTextField *eventConsole;
@property (nonatomic, strong) NSButton *checkBtn;
@property (nonatomic, strong) NSMutableArray<NSString *> *logRing;
@property (nonatomic, strong) id globalClickMonitor;
@property (nonatomic) int acGraceSec;
@property (nonatomic) bool sleepInternalDisplay;
@property (nonatomic) int displaySettleSec;
@property (nonatomic) bool showPanelOnLaunch;
@property (nonatomic, copy) NSString *previewOutputPath;
- (void)applySnapshot:(agrypnia_snapshot_t)s;
- (void)appendEventLine:(NSString *)line;
@end

static void on_core_state_trampoline(const agrypnia_snapshot_t *snap, void *ctx) {
    AgrypniaAppDelegate *del = (__bridge AgrypniaAppDelegate *)ctx;
    agrypnia_snapshot_t copy = *snap;
    dispatch_async(dispatch_get_main_queue(), ^{
        [del applySnapshot:copy];
    });
}

static void on_core_log_trampoline(const char *ts, const char *msg, void *ctx) {
    AgrypniaAppDelegate *del = (__bridge AgrypniaAppDelegate *)ctx;
    NSString *line = [NSString stringWithFormat:@"%s  %s", ts, msg];
    dispatch_async(dispatch_get_main_queue(), ^{
        [del appendEventLine:line];
    });
}

@implementation AgrypniaAppDelegate

- (instancetype)init {
    self = [super init];
    if (self) {
        _logRing = [NSMutableArray array];
    }
    return self;
}

- (void)loadPreferences {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud registerDefaults:@{
        kPrefEnabled: @YES,
        kPrefAcGrace: @10,
        kPrefDisplaySleep: @YES,
        kPrefDisplaySettle: @3
    }];
    self.acGraceSec = (int)[ud integerForKey:kPrefAcGrace];
    self.sleepInternalDisplay = [ud boolForKey:kPrefDisplaySleep];
    self.displaySettleSec = (int)[ud integerForKey:kPrefDisplaySettle];
}

- (NSInteger)graceSegmentForSeconds:(int)sec {
    if (sec <= 0) return 0;
    if (sec <= 5) return 1;
    if (sec <= 10) return 2;
    return 3;
}

- (NSInteger)displaySegmentForPolicy:(bool)enabled sec:(int)sec {
    if (!enabled) return 0;
    if (sec <= 0) return 1;
    if (sec <= 3) return 2;
    return 3;
}

- (NSTextField *)makeLabel:(NSString *)text size:(CGFloat)sz weight:(NSFontWeight)w color:(NSColor *)col {
    NSTextField *tf = [NSTextField labelWithString:text];
    tf.font = [NSFont systemFontOfSize:sz weight:w];
    tf.textColor = col;
    tf.drawsBackground = NO;
    tf.bezeled = NO;
    tf.editable = NO;
    tf.selectable = NO;
    return tf;
}

- (void)buildPanelUI {
    NSRect frame = NSMakeRect(0, 0, kPanelW, kPanelH);
    self.panel = [[AgrypniaPanel alloc]
        initWithContentRect:frame
                  styleMask:(NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel)
                    backing:NSBackingStoreBuffered
                      defer:NO];
    self.panel.opaque = NO;
    self.panel.backgroundColor = [NSColor clearColor];
    self.panel.hasShadow = YES;
    self.panel.level = NSStatusWindowLevel;
    self.panel.collectionBehavior = (NSWindowCollectionBehaviorCanJoinAllSpaces |
                                     NSWindowCollectionBehaviorFullScreenAuxiliary);
    self.panel.movableByWindowBackground = YES;
    self.panel.delegate = self;

    /* Root frosted glass surface */
    NSVisualEffectView *vev = [[NSVisualEffectView alloc] initWithFrame:frame];
    vev.material = NSVisualEffectMaterialHUDWindow;
    vev.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    vev.state = NSVisualEffectStateActive;
    vev.appearance = [NSAppearance appearanceNamed:NSAppearanceNameVibrantDark];
    vev.wantsLayer = YES;
    vev.layer.cornerRadius = 18.0;
    vev.layer.masksToBounds = YES;
    vev.layer.borderWidth = 1.0;
    vev.layer.borderColor = [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.13].CGColor;

    /* Obsidian translucent glaze so contrast is razor-sharp on any wallpaper */
    NSView *glaze = [[NSView alloc] initWithFrame:frame];
    glaze.wantsLayer = YES;
    glaze.layer.backgroundColor = [NSColor colorWithSRGBRed:0.038 green:0.048 blue:0.082 alpha:0.80].CGColor;
    [vev addSubview:glaze];

    self.panel.contentView = vev;
    self.panelRoot = vev;

    CGFloat pad = 16.0;
    CGFloat innerW = kPanelW - 2.0 * pad;

    /* 1. Header Bar */
    CGFloat headerY = kPanelH - 46.0;
    self.emblemView = [[AgrypniaEmblemView alloc] initWithFrame:NSMakeRect(pad, headerY + 3.0, 26.0, 26.0)];
    [vev addSubview:self.emblemView];

    NSTextField *brand = [self makeLabel:@"AGRYPNIA"
                                    size:13.5
                                  weight:NSFontWeightBold
                                   color:[NSColor colorWithSRGBRed:0.95 green:0.97 blue:1.0 alpha:1.0]];
    NSMutableAttributedString *bStr = [[NSMutableAttributedString alloc]
        initWithString:@"AGRYPNIA"
            attributes:@{
                NSFontAttributeName: [NSFont systemFontOfSize:13.5 weight:NSFontWeightBold],
                NSForegroundColorAttributeName: [NSColor colorWithSRGBRed:0.95 green:0.97 blue:1.0 alpha:1.0],
                NSKernAttributeName: @1.8
            }];
    brand.attributedStringValue = bStr;
    brand.frame = NSMakeRect(pad + 34.0, headerY + 7.0, 108.0, 18.0);
    [vev addSubview:brand];

    NSTextField *verBadge = [self makeLabel:@"v1.0"
                                       size:9.5
                                     weight:NSFontWeightMedium
                                      color:[NSColor colorWithSRGBRed:0.46 green:0.84 blue:0.98 alpha:0.95]];
    verBadge.font = [NSFont monospacedSystemFontOfSize:9.5 weight:NSFontWeightMedium];
    verBadge.alignment = NSTextAlignmentCenter;
    verBadge.wantsLayer = YES;
    verBadge.layer.backgroundColor = [NSColor colorWithSRGBRed:0.22 green:0.74 blue:0.97 alpha:0.13].CGColor;
    verBadge.layer.cornerRadius = 5.0;
    verBadge.frame = NSMakeRect(pad + 132.0, headerY + 8.5, 36.0, 15.5);
    [vev addSubview:verBadge];

    self.masterSwitch = [[NSSwitch alloc] initWithFrame:NSMakeRect(kPanelW - pad - 40.0, headerY + 4.0, 40.0, 24.0)];
    self.masterSwitch.controlSize = NSControlSizeSmall;
    self.masterSwitch.target = self;
    self.masterSwitch.action = @selector(onMasterSwitchChanged:);
    [vev addSubview:self.masterSwitch];

    /* 2. Hero Vigil Telemetry Card */
    CGFloat heroY = headerY - 94.0;
    self.heroCard = [[AgrypniaHeroCard alloc] initWithFrame:NSMakeRect(pad, heroY, innerW, 84.0)];
    self.heroCard.acGraceTotal = self.acGraceSec;
    [vev addSubview:self.heroCard];

    /* 3. 2x2 Hardware Telemetry Grid */
    CGFloat tileGap = 10.0;
    CGFloat tileW = (innerW - tileGap) * 0.5;
    CGFloat tileH = 56.0;
    CGFloat row1Y = heroY - tileH - 12.0;
    CGFloat row2Y = row1Y - tileH - tileGap;

    self.tilePower = [[AgrypniaMetricTile alloc] initWithFrame:NSMakeRect(pad, row1Y, tileW, tileH)];
    self.tilePower.label = @"POWER";
    [vev addSubview:self.tilePower];

    self.tileLid = [[AgrypniaMetricTile alloc] initWithFrame:NSMakeRect(pad + tileW + tileGap, row1Y, tileW, tileH)];
    self.tileLid.label = @"CLAMSHELL";
    [vev addSubview:self.tileLid];

    self.tileSleep = [[AgrypniaMetricTile alloc] initWithFrame:NSMakeRect(pad, row2Y, tileW, tileH)];
    self.tileSleep.label = @"SLEEP GATE";
    [vev addSubview:self.tileSleep];

    self.tileDisplay = [[AgrypniaMetricTile alloc] initWithFrame:NSMakeRect(pad + tileW + tileGap, row2Y, tileW, tileH)];
    self.tileDisplay.label = @"TOPOLOGY";
    [vev addSubview:self.tileDisplay];

    /* 4. Policy Controls Card */
    CGFloat ctrlH = 114.0;
    CGFloat ctrlY = row2Y - ctrlH - 12.0;
    AgrypniaCardBox *ctrlBox = [[AgrypniaCardBox alloc] initWithFrame:NSMakeRect(pad, ctrlY, innerW, ctrlH)];
    ctrlBox.radius = 12.0;
    [vev addSubview:ctrlBox];

    NSColor *rowTextCol = [NSColor colorWithSRGBRed:0.86 green:0.90 blue:0.96 alpha:1.0];
    NSColor *divCol = [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.065];

    /* Row 1: USB-C PD Debounce */
    NSTextField *r1Lbl = [self makeLabel:@"USB-C PD Debounce" size:11.5 weight:NSFontWeightMedium color:rowTextCol];
    r1Lbl.frame = NSMakeRect(12.0, ctrlH - 29.0, 140.0, 16.0);
    [ctrlBox addSubview:r1Lbl];

    self.graceSeg = [NSSegmentedControl segmentedControlWithLabels:@[@"0s", @"5s", @"10s", @"20s"]
                                                      trackingMode:NSSegmentSwitchTrackingSelectOne
                                                            target:self
                                                            action:@selector(onGraceChanged:)];
    self.graceSeg.controlSize = NSControlSizeSmall;
    self.graceSeg.segmentStyle = NSSegmentStyleRounded;
    self.graceSeg.frame = NSMakeRect(innerW - 156.0, ctrlH - 31.0, 144.0, 22.0);
    self.graceSeg.selectedSegment = [self graceSegmentForSeconds:self.acGraceSec];
    [ctrlBox addSubview:self.graceSeg];

    NSView *div1 = [[NSView alloc] initWithFrame:NSMakeRect(12.0, ctrlH - 38.0, innerW - 24.0, 0.75)];
    div1.wantsLayer = YES;
    div1.layer.backgroundColor = divCol.CGColor;
    [ctrlBox addSubview:div1];

    /* Row 2: Closed-Lid Internal Display Sleep */
    NSTextField *r2Lbl = [self makeLabel:@"Closed-Lid Panel" size:11.5 weight:NSFontWeightMedium color:rowTextCol];
    r2Lbl.frame = NSMakeRect(12.0, ctrlH - 67.0, 130.0, 16.0);
    [ctrlBox addSubview:r2Lbl];

    self.displaySeg = [NSSegmentedControl segmentedControlWithLabels:@[@"Off", @"0s", @"3s", @"8s"]
                                                        trackingMode:NSSegmentSwitchTrackingSelectOne
                                                              target:self
                                                              action:@selector(onDisplayPolicyChanged:)];
    self.displaySeg.controlSize = NSControlSizeSmall;
    self.displaySeg.segmentStyle = NSSegmentStyleRounded;
    self.displaySeg.frame = NSMakeRect(innerW - 156.0, ctrlH - 69.0, 144.0, 22.0);
    self.displaySeg.selectedSegment = [self displaySegmentForPolicy:self.sleepInternalDisplay sec:self.displaySettleSec];
    [ctrlBox addSubview:self.displaySeg];

    NSView *div2 = [[NSView alloc] initWithFrame:NSMakeRect(12.0, ctrlH - 76.0, innerW - 24.0, 0.75)];
    div2.wantsLayer = YES;
    div2.layer.backgroundColor = divCol.CGColor;
    [ctrlBox addSubview:div2];

    /* Row 3: Launch at Login */
    NSTextField *r3Lbl = [self makeLabel:@"Launch at Login" size:11.5 weight:NSFontWeightMedium color:rowTextCol];
    r3Lbl.frame = NSMakeRect(12.0, 11.0, 150.0, 16.0);
    [ctrlBox addSubview:r3Lbl];

    self.loginSwitch = [[NSSwitch alloc] initWithFrame:NSMakeRect(innerW - 48.0, 8.0, 38.0, 22.0)];
    self.loginSwitch.controlSize = NSControlSizeMini;
    self.loginSwitch.state = is_launch_at_login_enabled() ? NSControlStateValueOn : NSControlStateValueOff;
    self.loginSwitch.target = self;
    self.loginSwitch.action = @selector(onLoginSwitchChanged:);
    [ctrlBox addSubview:self.loginSwitch];

    /* 5. Live Kernel Event Console */
    CGFloat logH = 72.0;
    CGFloat logY = ctrlY - logH - 12.0;
    AgrypniaCardBox *logBox = [[AgrypniaCardBox alloc] initWithFrame:NSMakeRect(pad, logY, innerW, logH)];
    logBox.radius = 11.0;
    logBox.fillTint = [NSColor colorWithSRGBRed:0.01 green:0.015 blue:0.03 alpha:0.46];
    [vev addSubview:logBox];

    NSTextField *logHdr = [self makeLabel:@"KERNEL EVENT STREAM"
                                     size:8.5
                                   weight:NSFontWeightSemibold
                                    color:[NSColor colorWithSRGBRed:0.48 green:0.56 blue:0.68 alpha:0.95]];
    logHdr.frame = NSMakeRect(11.0, logH - 18.0, innerW - 22.0, 11.0);
    [logBox addSubview:logHdr];

    self.eventConsole = [self makeLabel:@"Awaiting IOKit power notifications..."
                                   size:9.2
                                 weight:NSFontWeightRegular
                                  color:[NSColor colorWithSRGBRed:0.78 green:0.85 blue:0.94 alpha:0.95]];
    self.eventConsole.font = [NSFont monospacedSystemFontOfSize:9.2 weight:NSFontWeightRegular];
    self.eventConsole.maximumNumberOfLines = 3;
    self.eventConsole.lineBreakMode = NSLineBreakByTruncatingTail;
    self.eventConsole.frame = NSMakeRect(11.0, 7.0, innerW - 22.0, 44.0);
    [logBox addSubview:self.eventConsole];

    /* 6. Footer Bar */
    CGFloat footY = 14.0;
    NSTextField *cpuLbl = [self makeLabel:@"0.0% CPU · CFRunLoop · C11"
                                     size:9.5
                                   weight:NSFontWeightRegular
                                    color:[NSColor colorWithSRGBRed:0.50 green:0.58 blue:0.70 alpha:0.95]];
    cpuLbl.font = [NSFont monospacedSystemFontOfSize:9.5 weight:NSFontWeightRegular];
    cpuLbl.frame = NSMakeRect(pad + 2.0, footY + 4.0, 186.0, 14.0);
    [vev addSubview:cpuLbl];

    self.checkBtn = [NSButton buttonWithTitle:@"Self-Check" target:self action:@selector(onSelfCheck:)];
    self.checkBtn.bordered = NO;
    self.checkBtn.wantsLayer = YES;
    self.checkBtn.layer.backgroundColor = [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.08].CGColor;
    self.checkBtn.layer.borderColor = [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.14].CGColor;
    self.checkBtn.layer.borderWidth = 0.75;
    self.checkBtn.layer.cornerRadius = 7.0;
    self.checkBtn.attributedTitle = [[NSAttributedString alloc]
        initWithString:@"Self-Check"
            attributes:@{
                NSFontAttributeName: [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium],
                NSForegroundColorAttributeName: [NSColor colorWithSRGBRed:0.88 green:0.93 blue:0.98 alpha:1.0]
            }];
    self.checkBtn.frame = NSMakeRect(kPanelW - pad - 134.0, footY, 76.0, 23.0);
    [vev addSubview:self.checkBtn];

    NSButton *quitBtn = [NSButton buttonWithTitle:@"Quit" target:self action:@selector(onQuit:)];
    quitBtn.bordered = NO;
    quitBtn.wantsLayer = YES;
    quitBtn.layer.backgroundColor = [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.06].CGColor;
    quitBtn.layer.borderColor = [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.12].CGColor;
    quitBtn.layer.borderWidth = 0.75;
    quitBtn.layer.cornerRadius = 7.0;
    quitBtn.attributedTitle = [[NSAttributedString alloc]
        initWithString:@"Quit"
            attributes:@{
                NSFontAttributeName: [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium],
                NSForegroundColorAttributeName: [NSColor colorWithSRGBRed:0.78 green:0.84 blue:0.92 alpha:0.95]
            }];
    quitBtn.frame = NSMakeRect(kPanelW - pad - 50.0, footY, 50.0, 23.0);
    [vev addSubview:quitBtn];
}

- (void)setupStatusItem {
    self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    NSStatusBarButton *btn = self.statusItem.button;
    btn.image = make_menubar_icon(AGRYPNIA_PHASE_STANDBY_BATTERY);
    btn.imagePosition = NSImageLeft;
    btn.target = self;
    btn.action = @selector(onStatusBarClicked:);
    [btn sendActionOn:(NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp)];
}

- (void)positionPanelUnderStatusItem {
    NSStatusBarButton *btn = self.statusItem.button;
    NSRect btnWinRect = btn.window ? btn.window.frame : NSZeroRect;
    NSScreen *scr = btn.window.screen ?: [NSScreen mainScreen];
    NSRect vf = scr.visibleFrame;

    CGFloat x = NSMidX(btnWinRect) - kPanelW * 0.5;
    CGFloat y = NSMinY(btnWinRect) - kPanelH - 6.0;

    if (NSIsEmptyRect(btnWinRect)) {
        x = NSMaxX(vf) - kPanelW - 18.0;
        y = NSMaxY(vf) - kPanelH - 12.0;
    }

    if (x + kPanelW > NSMaxX(vf) - 10.0) x = NSMaxX(vf) - kPanelW - 10.0;
    if (x < NSMinX(vf) + 10.0) x = NSMinX(vf) + 10.0;
    if (y < NSMinY(vf) + 10.0) y = NSMinY(vf) + 10.0;

    [self.panel setFrameOrigin:NSMakePoint(round(x), round(y))];
}

- (void)showPanel {
    agrypnia_engine_refresh();
    [self positionPanelUnderStatusItem];
    [self.panel makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];

    if (!self.globalClickMonitor) {
        __weak typeof(self) weakSelf = self;
        self.globalClickMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:
            (NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown)
            handler:^(NSEvent *ev) {
                (void)ev;
                [weakSelf hidePanel];
            }];
    }
}

- (void)hidePanel {
    [self.panel orderOut:nil];
    if (self.globalClickMonitor) {
        [NSEvent removeMonitor:self.globalClickMonitor];
        self.globalClickMonitor = nil;
    }
}

- (void)onStatusBarClicked:(id)sender {
    (void)sender;
    NSEvent *ev = [NSApp currentEvent];
    if (ev.type == NSEventTypeRightMouseUp) {
        NSMenu *menu = [[NSMenu alloc] init];
        [menu addItemWithTitle:(self.panel.isVisible ? @"Hide Control Surface" : @"Open Control Surface")
                        action:@selector(togglePanelAction:)
                 keyEquivalent:@""];
        [menu addItem:[NSMenuItem separatorItem]];
        [menu addItemWithTitle:@"Run Self-Check" action:@selector(onSelfCheck:) keyEquivalent:@""];
        [menu addItem:[NSMenuItem separatorItem]];
        [menu addItemWithTitle:@"Quit Agrypnia" action:@selector(onQuit:) keyEquivalent:@"q"];
        self.statusItem.menu = menu;
        [self.statusItem.button performClick:nil];
        self.statusItem.menu = nil;
        return;
    }

    if (self.panel.isVisible) {
        [self hidePanel];
    } else {
        [self showPanel];
    }
}

- (void)togglePanelAction:(id)sender {
    (void)sender;
    if (self.panel.isVisible) [self hidePanel];
    else [self showPanel];
}

- (void)onMasterSwitchChanged:(NSSwitch *)sw {
    bool en = (sw.state == NSControlStateValueOn);
    [[NSUserDefaults standardUserDefaults] setBool:en forKey:kPrefEnabled];
    agrypnia_engine_set_enabled(en);
}

- (void)onGraceChanged:(NSSegmentedControl *)seg {
    const int vals[4] = {0, 5, 10, 20};
    NSInteger idx = seg.selectedSegment;
    if (idx < 0 || idx > 3) idx = 2;
    self.acGraceSec = vals[idx];
    self.heroCard.acGraceTotal = self.acGraceSec;
    [[NSUserDefaults standardUserDefaults] setInteger:self.acGraceSec forKey:kPrefAcGrace];
    agrypnia_engine_set_ac_grace(self.acGraceSec);
}

- (void)onDisplayPolicyChanged:(NSSegmentedControl *)seg {
    NSInteger idx = seg.selectedSegment;
    if (idx == 0) {
        self.sleepInternalDisplay = false;
        self.displaySettleSec = 0;
    } else {
        const int vals[4] = {0, 0, 3, 8};
        self.sleepInternalDisplay = true;
        self.displaySettleSec = (idx >= 1 && idx <= 3) ? vals[idx] : 3;
    }
    [[NSUserDefaults standardUserDefaults] setBool:self.sleepInternalDisplay forKey:kPrefDisplaySleep];
    [[NSUserDefaults standardUserDefaults] setInteger:self.displaySettleSec forKey:kPrefDisplaySettle];
    agrypnia_engine_set_display_policy(self.sleepInternalDisplay, self.displaySettleSec);
}

- (void)onLoginSwitchChanged:(NSSwitch *)sw {
    bool on = (sw.state == NSControlStateValueOn);
    bool ok = set_launch_at_login(on);
    if (!ok) {
        sw.state = on ? NSControlStateValueOff : NSControlStateValueOn;
        [self appendEventLine:@"--:--:--  Failed to update LaunchAgent plist"];
    } else {
        [self appendEventLine:on ? @"--:--:--  Launch at Login enabled" : @"--:--:--  Launch at Login disabled"];
    }
}

- (void)onSelfCheck:(id)sender {
    (void)sender;
    agrypnia_check_result_t r = agrypnia_run_self_check();
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    struct tm tm_now;
    localtime_r(&ts.tv_sec, &tm_now);
    char tbuf[16];
    strftime(tbuf, sizeof(tbuf), "%H:%M:%S", &tm_now);

    if (r.powerd_ok) {
        [self appendEventLine:[NSString stringWithFormat:@"%s  Check OK: powerd #%u · SkyLight %s",
                               tbuf, r.test_assertion_id, r.skylight_ok ? "OK" : "fallback"]];
    } else {
        [self appendEventLine:[NSString stringWithFormat:@"%s  Check FAIL: 0x%x (entitlement/AMFI)",
                               tbuf, r.powerd_ret]];
    }
    agrypnia_engine_refresh();
}

- (void)onQuit:(id)sender {
    (void)sender;
    agrypnia_engine_stop();
    [NSApp terminate:nil];
}

- (void)appendEventLine:(NSString *)line {
    [self.logRing addObject:line];
    while (self.logRing.count > 3) {
        [self.logRing removeObjectAtIndex:0];
    }
    self.eventConsole.stringValue = [self.logRing componentsJoinedByString:@"\n"];
}

- (void)applySnapshot:(agrypnia_snapshot_t)s {
    NSColor *emerald = [NSColor colorWithSRGBRed:0.20 green:0.88 blue:0.68 alpha:1.0];
    NSColor *cyan    = [NSColor colorWithSRGBRed:0.24 green:0.80 blue:0.98 alpha:1.0];
    NSColor *amber   = [NSColor colorWithSRGBRed:0.98 green:0.72 blue:0.24 alpha:1.0];
    NSColor *coral   = [NSColor colorWithSRGBRed:0.98 green:0.38 blue:0.40 alpha:1.0];
    NSColor *slate   = [NSColor colorWithSRGBRed:0.52 green:0.60 blue:0.72 alpha:1.0];

    /* Status bar */
    NSStatusBarButton *btn = self.statusItem.button;
    btn.image = make_menubar_icon(s.phase);
    if (s.phase == AGRYPNIA_PHASE_PD_DEBOUNCE && s.grace_remaining_sec > 0) {
        btn.title = [NSString stringWithFormat:@" %ds", s.grace_remaining_sec];
        btn.font = [NSFont monospacedDigitSystemFontOfSize:11.0 weight:NSFontWeightMedium];
    } else {
        btn.title = @"";
    }

    /* Header & Hero */
    self.emblemView.phase = s.phase;
    [self.emblemView setNeedsDisplay:YES];

    bool swOn = (s.phase != AGRYPNIA_PHASE_PAUSED);
    self.masterSwitch.state = swOn ? NSControlStateValueOn : NSControlStateValueOff;

    self.heroCard.snap = s;
    self.heroCard.acGraceTotal = self.acGraceSec;
    [self.heroCard setNeedsDisplay:YES];

    /* Tile 1: Power */
    self.tilePower.value = s.ac_attached ? @"AC Attached" : @"On Battery";
    self.tilePower.caption = s.ac_attached ? @"ExternalConnected=Yes" : @"ExternalConnected=No";
    self.tilePower.dotColor = s.ac_attached ? emerald : amber;
    [self.tilePower setNeedsDisplay:YES];

    /* Tile 2: Clamshell */
    self.tileLid.value = s.lid_closed ? @"Lid Closed" : @"Lid Open";
    self.tileLid.caption = s.lid_closed ? @"AppleClamshellState=1" : @"AppleClamshellState=0";
    self.tileLid.dotColor = s.lid_closed ? cyan : slate;
    [self.tileLid setNeedsDisplay:YES];

    /* Tile 3: Global Sleep Gate */
    self.tileSleep.value = s.sleep_disabled ? @"Blocked (1)" : @"Native (0)";
    self.tileSleep.caption = s.sleep_disabled ? @"pmset disablesleep 1!" : @"SleepDisabled=No";
    self.tileSleep.dotColor = s.sleep_disabled ? coral : emerald;
    [self.tileSleep setNeedsDisplay:YES];

    /* Tile 4: Display Topology */
    if (s.external_displays > 0) {
        self.tileDisplay.value = [NSString stringWithFormat:@"External +%u", s.external_displays];
        self.tileDisplay.caption = s.desktop_mode ? @"DesktopMode=Yes" : @"CGExternalActive";
        self.tileDisplay.dotColor = cyan;
    } else {
        self.tileDisplay.value = @"Internal Only";
        self.tileDisplay.caption = [NSString stringWithFormat:@"DesktopMode=No · %u CG", s.total_displays];
        self.tileDisplay.dotColor = slate;
    }
    [self.tileDisplay setNeedsDisplay:YES];
}

- (void)renderPreviewToPath:(NSString *)outPath {
    /* Composite the actual live AppKit panel view at 2x Retina over a dark studio card backdrop */
    CGFloat margin = 28.0;
    CGFloat cw = kPanelW + margin * 2.0;
    CGFloat ch = kPanelH + margin * 2.0;
    int pxW = (int)(cw * 2.0);
    int pxH = (int)(ch * 2.0);

    NSBitmapImageRep *panelRep = [self.panelRoot bitmapImageRepForCachingDisplayInRect:self.panelRoot.bounds];
    panelRep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL
                      pixelsWide:(NSInteger)(kPanelW * 2.0)
                      pixelsHigh:(NSInteger)(kPanelH * 2.0)
                   bitsPerSample:8
                 samplesPerPixel:4
                        hasAlpha:YES
                        isPlanar:NO
                  colorSpaceName:NSCalibratedRGBColorSpace
                     bytesPerRow:0
                    bitsPerPixel:0];
    panelRep.size = self.panelRoot.bounds.size;
    [self.panelRoot cacheDisplayInRect:self.panelRoot.bounds toBitmapImageRep:panelRep];

    NSBitmapImageRep *canvas = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL
                      pixelsWide:pxW
                      pixelsHigh:pxH
                   bitsPerSample:8
                 samplesPerPixel:4
                        hasAlpha:YES
                        isPlanar:NO
                  colorSpaceName:NSCalibratedRGBColorSpace
                     bytesPerRow:0
                    bitsPerPixel:0];
    canvas.size = NSMakeSize(cw, ch);

    NSGraphicsContext *gctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:canvas];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:gctx];
    CGContextRef ctx = gctx.CGContext;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();

    /* Subtle obsidian-indigo studio wallpaper gradient behind frosted HUD */
    CGFloat bgCols[] = {
        0.055, 0.082, 0.145, 1.0,
        0.028, 0.036, 0.068, 1.0
    };
    CGGradientRef bgGrad = CGGradientCreateWithColorComponents(cs, bgCols, (CGFloat[]){0.0, 1.0}, 2);
    CGContextDrawLinearGradient(ctx, bgGrad, CGPointMake(0, ch), CGPointMake(cw, 0), 0);
    CGGradientRelease(bgGrad);

    /* Soft atmospheric aurora glow behind frosted panel */
    CGFloat glowCols[] = {
        0.12, 0.72, 0.64, 0.22,
        0.10, 0.42, 0.80, 0.08,
        0.00, 0.00, 0.00, 0.00
    };
    CGGradientRef glowGrad = CGGradientCreateWithColorComponents(cs, glowCols, (CGFloat[]){0.0, 0.48, 1.0}, 3);
    CGContextDrawRadialGradient(ctx, glowGrad,
                                CGPointMake(cw * 0.34, ch * 0.72), 10.0,
                                CGPointMake(cw * 0.34, ch * 0.72), cw * 0.65, 0);
    CGGradientRelease(glowGrad);

    /* Panel drop shadow + dark frosted backing */
    CGRect pRect = CGRectMake(margin, margin, kPanelW, kPanelH);
    CGContextSaveGState(ctx);
    CGColorRef shCol = CGColorCreate(cs, (CGFloat[]){0.0, 0.0, 0.0, 0.55});
    CGContextSetShadowWithColor(ctx, CGSizeMake(0, -10.0), 26.0, shCol);
    NSBezierPath *panelClip = [NSBezierPath bezierPathWithRoundedRect:pRect xRadius:18.0 yRadius:18.0];
    [[NSColor colorWithSRGBRed:0.06 green:0.08 blue:0.13 alpha:0.94] setFill];
    [panelClip fill];
    CGColorRelease(shCol);
    CGContextRestoreGState(ctx);

    /* Draw live rendered AppKit panel inside rounded clip */
    CGContextSaveGState(ctx);
    [panelClip addClip];
    [panelRep drawInRect:pRect];
    CGContextRestoreGState(ctx);

    [[NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.14] setStroke];
    panelClip.lineWidth = 1.0;
    [panelClip stroke];

    CGColorSpaceRelease(cs);
    [NSGraphicsContext restoreGraphicsState];

    NSData *png = [canvas representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    [png writeToFile:outPath atomically:YES];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    [self loadPreferences];
    [self buildPanelUI];
    [self setupStatusItem];

    agrypnia_config_t cfg = agrypnia_default_config();
    cfg.enabled = [[NSUserDefaults standardUserDefaults] boolForKey:kPrefEnabled];
    cfg.ac_grace_sec = self.acGraceSec;
    cfg.sleep_internal_display = self.sleepInternalDisplay;
    cfg.display_settle_sec = self.displaySettleSec;

    agrypnia_engine_start(&cfg, on_core_state_trampoline, on_core_log_trampoline, (__bridge void *)self);

    agrypnia_snapshot_t initSnap;
    agrypnia_query_snapshot(&initSnap);
    [self applySnapshot:initSnap];

    if (self.previewOutputPath.length > 0) {
        /* Let initial dispatch_async log lines flush, render preview, then quit cleanly */
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(250 * NSEC_PER_MSEC)),
                       dispatch_get_main_queue(), ^{
            agrypnia_snapshot_t snap;
            agrypnia_query_snapshot(&snap);
            [self applySnapshot:snap];
            [self.panelRoot layoutSubtreeIfNeeded];
            [self renderPreviewToPath:self.previewOutputPath];
            agrypnia_engine_stop();
            [NSApp terminate:nil];
        });
        return;
    }

    if (self.showPanelOnLaunch) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(120 * NSEC_PER_MSEC)),
                       dispatch_get_main_queue(), ^{
            [self showPanel];
        });
    }
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    agrypnia_engine_stop();
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    (void)sender;
    (void)flag;
    [self showPanel];
    return YES;
}

@end

/* -------------------------------------------------------------------------- */
/* Unified CLI + GUI Entrypoint                                               */
/* -------------------------------------------------------------------------- */

static void print_usage(const char *prog) {
    fprintf(stderr,
            "Agrypnia %s — Sovereign Closed-Lid Vigil for macOS\n"
            "\n"
            "Usage:\n"
            "  %s [gui options]          Launch AppKit menu-bar control surface\n"
            "  %s --daemon [options]     Run headless pure-C daemon (LaunchDaemon)\n"
            "  %s --status               Print live power, lid, display & assertion telemetry\n"
            "  %s --check                Run powerd entitlement & SkyLight self-check\n"
            "\n"
            "Options:\n"
            "  --daemon                  Headless daemon mode (no AppKit initialization)\n"
            "  --show                    Open HUD panel immediately on GUI launch\n"
            "  --ac-grace <sec>          USB-C PD debounce on battery drop while closed (default: 10)\n"
            "  --display-settle <sec>    Delay before sleeping internal panel on close (default: 3)\n"
            "  --no-display-sleep        Disable internal display idle request on lid close\n"
            "  --log <path>              Append headless daemon logs to file\n"
            "  --verbose                 Verbose event logging\n"
            "  --render-preview <png>    Render 2x Retina preview of live AppKit HUD and exit\n"
            "  --version                 Print version\n"
            "  -h, --help                Show this help\n",
            AGRYPNIA_VERSION, prog, prog, prog, prog);
}

int main(int argc, char **argv) {
    bool daemon_mode = false;
    bool do_status = false;
    bool do_check = false;
    bool show_panel = false;
    const char *preview_path = NULL;
    agrypnia_config_t cfg = agrypnia_default_config();

    /* Strip macOS LaunchServices -psn_* argument before getopt_long */
    int clean_argc = 0;
    char **clean_argv = calloc((size_t)argc + 1, sizeof(char *));
    for (int i = 0; i < argc; i++) {
        if (i > 0 && strncmp(argv[i], "-psn_", 5) == 0) {
            show_panel = true; /* Launched from Finder/Spotlight */
            continue;
        }
        clean_argv[clean_argc++] = argv[i];
    }

    static const struct option long_opts[] = {
        {"daemon",           no_argument,       NULL, 'D'},
        {"show",             no_argument,       NULL, 'S'},
        {"ac-grace",         required_argument, NULL, 'g'},
        {"display-settle",   required_argument, NULL, 'd'},
        {"no-display-sleep", no_argument,       NULL, 'N'},
        {"log",              required_argument, NULL, 'l'},
        {"verbose",          no_argument,       NULL, 'v'},
        {"status",           no_argument,       NULL, 's'},
        {"check",            no_argument,       NULL, 'c'},
        {"render-preview",   required_argument, NULL, 'P'},
        {"version",          no_argument,       NULL, 'V'},
        {"help",             no_argument,       NULL, 'h'},
        {NULL, 0, NULL, 0},
    };

    int opt;
    while ((opt = getopt_long(clean_argc, clean_argv, "h", long_opts, NULL)) != -1) {
        switch (opt) {
            case 'D': daemon_mode = true; break;
            case 'S': show_panel = true; break;
            case 'g':
                cfg.ac_grace_sec = atoi(optarg);
                if (cfg.ac_grace_sec < 0) cfg.ac_grace_sec = 0;
                break;
            case 'd':
                cfg.display_settle_sec = atoi(optarg);
                if (cfg.display_settle_sec < 0) cfg.display_settle_sec = 0;
                break;
            case 'N': cfg.sleep_internal_display = false; break;
            case 'l': cfg.log_path = optarg; break;
            case 'v': cfg.verbose = true; break;
            case 's': do_status = true; break;
            case 'c': do_check = true; break;
            case 'P': preview_path = optarg; break;
            case 'V':
                printf("Agrypnia %s\n", AGRYPNIA_VERSION);
                free(clean_argv);
                return 0;
            case 'h':
            default:
                print_usage(argv[0]);
                free(clean_argv);
                return opt == 'h' ? 0 : 2;
        }
    }
    free(clean_argv);

    /* Pure headless C11 paths — NSApplication never initialized */
    if (do_status) return agrypnia_cli_status();
    if (do_check)  return agrypnia_cli_check();
    if (daemon_mode) return agrypnia_cli_daemon(&cfg);

    /* AppKit GUI path */
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];

        AgrypniaAppDelegate *delegate = [[AgrypniaAppDelegate alloc] init];
        delegate.showPanelOnLaunch = show_panel;
        if (preview_path) {
            delegate.previewOutputPath = [NSString stringWithUTF8String:preview_path];
        }
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
