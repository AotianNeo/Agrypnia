/*
 * Agrypnia — Native AppKit Menu-Bar & Adaptive System-Theme HUD Control Surface
 *
 * Unified single binary:
 *   - Default launch (.app): Runs pure-C Agrypnia core directly on the main
 *     CFRunLoop + adaptive Light/Dark AppKit popover panel & live status item.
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
/* Adaptive Light / Dark Theme Palette                                        */
/* -------------------------------------------------------------------------- */

static bool appearance_is_dark(NSAppearance *ap) {
    NSAppearance *eff = ap ?: [NSApp effectiveAppearance];
    NSAppearanceName match = [eff bestMatchFromAppearancesWithNames:@[
        NSAppearanceNameAqua,
        NSAppearanceNameDarkAqua
    ]];
    return [match isEqualToString:NSAppearanceNameDarkAqua];
}

static bool view_is_dark(NSView *v) {
    return appearance_is_dark(v ? v.effectiveAppearance : nil);
}

static NSColor *color_phase_accent(agrypnia_phase_t p, bool dark) {
    switch (p) {
        case AGRYPNIA_PHASE_VIGIL_ARMED:
            return dark
                ? [NSColor colorWithSRGBRed:0.20 green:0.86 blue:0.64 alpha:1.0]
                : [NSColor colorWithSRGBRed:0.03 green:0.58 blue:0.41 alpha:1.0];
        case AGRYPNIA_PHASE_VIGIL_CLOSED:
        case AGRYPNIA_PHASE_EXTERNAL_DAEMON:
            return dark
                ? [NSColor colorWithSRGBRed:0.26 green:0.78 blue:0.98 alpha:1.0]
                : [NSColor colorWithSRGBRed:0.01 green:0.48 blue:0.78 alpha:1.0];
        case AGRYPNIA_PHASE_PD_DEBOUNCE:
            return dark
                ? [NSColor colorWithSRGBRed:0.98 green:0.72 blue:0.24 alpha:1.0]
                : [NSColor colorWithSRGBRed:0.82 green:0.47 blue:0.02 alpha:1.0];
        case AGRYPNIA_PHASE_ENTITLEMENT_ERROR:
            return dark
                ? [NSColor colorWithSRGBRed:0.98 green:0.38 blue:0.40 alpha:1.0]
                : [NSColor colorWithSRGBRed:0.84 green:0.16 blue:0.18 alpha:1.0];
        case AGRYPNIA_PHASE_STANDBY_BATTERY:
        case AGRYPNIA_PHASE_PAUSED:
        default:
            return dark
                ? [NSColor colorWithSRGBRed:0.56 green:0.64 blue:0.76 alpha:1.0]
                : [NSColor colorWithSRGBRed:0.38 green:0.46 blue:0.56 alpha:1.0];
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
/* Programmatic Retina Status Bar Glyph (Template Image — Auto Light/Dark)    */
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

        /* Lower canopy rim */
        CGContextSetLineWidth(ctx, 1.15);
        CGContextMoveToPoint(ctx, 3.6, 8.8);
        CGContextAddQuadCurveToPoint(ctx, 9.0, 11.4, 14.4, 8.8);
        CGContextStrokePath(ctx);

        /* Core dot beneath canopy */
        if (active) {
            CGContextFillEllipseInRect(ctx, CGRectMake(6.7, 3.6, 4.6, 4.6));
        } else {
            CGContextSetLineWidth(ctx, 1.3);
            CGContextStrokeEllipseInRect(ctx, CGRectMake(7.0, 3.9, 4.0, 4.0));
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
/* Adaptive Root Visual Effect View                                           */
/* -------------------------------------------------------------------------- */

@interface AgrypniaRootView : NSVisualEffectView
@property (nonatomic, copy) void (^onAppearanceChanged)(bool dark);
@end

@implementation AgrypniaRootView
- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    bool dark = view_is_dark(self);
    self.layer.borderColor = (dark
        ? [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.14]
        : [NSColor colorWithSRGBRed:0.0 green:0.0 blue:0.0 alpha:0.12]).CGColor;
    if (self.onAppearanceChanged) {
        self.onAppearanceChanged(dark);
    }
}
@end

/* -------------------------------------------------------------------------- */
/* Custom View: Header Eclipse Emblem (Adaptive Light/Dark)                   */
/* -------------------------------------------------------------------------- */

@interface AgrypniaEmblemView : NSView
@property (nonatomic) agrypnia_phase_t phase;
@end

@implementation AgrypniaEmblemView
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    bool dark = view_is_dark(self);
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    CGContextSetShouldAntialias(ctx, true);

    CGRect b = self.bounds;
    CGFloat w = b.size.width;
    CGFloat h = b.size.height;
    NSColor *acc = color_phase_accent(self.phase, dark);

    NSBezierPath *plate = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(b, 0.5, 0.5)
                                                          xRadius:6.5 yRadius:6.5];
    NSColor *plateFill = dark
        ? [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.08]
        : [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.78];
    [plateFill setFill];
    [plate fill];
    [[acc colorWithAlphaComponent:dark ? 0.42 : 0.35] setStroke];
    plate.lineWidth = 1.0;
    [plate stroke];

    /* Closed canopy arc */
    CGContextSetLineWidth(ctx, 1.65);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    NSColor *canopyCol = dark
        ? [NSColor colorWithSRGBRed:0.92 green:0.96 blue:1.0 alpha:0.95]
        : [NSColor colorWithSRGBRed:0.12 green:0.16 blue:0.24 alpha:0.90];
    [canopyCol setStroke];
    CGContextMoveToPoint(ctx, w * 0.20, h * 0.55);
    CGContextAddQuadCurveToPoint(ctx, w * 0.50, h * 0.84, w * 0.80, h * 0.55);
    CGContextStrokePath(ctx);

    /* Core dot */
    [acc setFill];
    CGFloat r = w * 0.145;
    CGContextFillEllipseInRect(ctx, CGRectMake(w * 0.5 - r, h * 0.34 - r, r * 2.0, r * 2.0));
}
@end

/* -------------------------------------------------------------------------- */
/* Custom View: Hero Vigil Telemetry Ring & Status Card (Adaptive Light/Dark) */
/* -------------------------------------------------------------------------- */

@interface AgrypniaHeroCard : NSView
@property (nonatomic) agrypnia_snapshot_t snap;
@property (nonatomic) int acGraceTotal;
@end

@implementation AgrypniaHeroCard

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    bool dark = view_is_dark(self);
    CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
    CGContextSetShouldAntialias(ctx, true);

    NSColor *acc = color_phase_accent(self.snap.phase, dark);
    CGFloat ar = 0, ag = 0, ab = 0, aa = 1;
    [[acc colorUsingColorSpace:[NSColorSpace sRGBColorSpace]] getRed:&ar green:&ag blue:&ab alpha:&aa];

    CGRect bounds = self.bounds;

    /* Adaptive frosted card plate */
    NSBezierPath *card = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(bounds, 0.5, 0.5)
                                                         xRadius:13.0 yRadius:13.0];
    NSColor *cardFill = dark
        ? [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.065]
        : [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.70];
    [cardFill setFill];
    [card fill];

    /* Subtle accent ambient wash behind telemetry ring */
    CGContextSaveGState(ctx);
    [card addClip];
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGFloat washAlpha = dark ? 0.18 : 0.12;
    CGFloat washCols[] = { ar, ag, ab, washAlpha, ar, ag, ab, 0.0 };
    CGFloat washLocs[] = { 0.0, 1.0 };
    CGGradientRef wg = CGGradientCreateWithColorComponents(cs, washCols, washLocs, 2);
    CGPoint ringCenter = CGPointMake(44.0, bounds.size.height * 0.5);
    CGContextDrawRadialGradient(ctx, wg, ringCenter, 0.0, ringCenter, 130.0,
                                kCGGradientDrawsBeforeStartLocation);
    CGGradientRelease(wg);
    CGContextRestoreGState(ctx);

    [[acc colorWithAlphaComponent:dark ? 0.34 : 0.30] setStroke];
    card.lineWidth = 1.0;
    [card stroke];

    /* Precision degree ticks */
    CGFloat outerR = 23.0;
    for (int i = 0; i < 24; i++) {
        CGFloat ang = (CGFloat)i * (2.0 * M_PI / 24.0);
        bool major = (i % 6 == 0);
        CGFloat r1 = outerR - (major ? 4.2 : 2.2);
        CGContextSetLineWidth(ctx, major ? 1.1 : 0.7);
        if (dark) {
            CGContextSetRGBStrokeColor(ctx, 0.75, 0.82, 0.94, major ? 0.38 : 0.15);
        } else {
            CGContextSetRGBStrokeColor(ctx, 0.15, 0.22, 0.34, major ? 0.32 : 0.14);
        }
        CGContextMoveToPoint(ctx, ringCenter.x + cos(ang) * r1, ringCenter.y + sin(ang) * r1);
        CGContextAddLineToPoint(ctx, ringCenter.x + cos(ang) * outerR, ringCenter.y + sin(ang) * outerR);
        CGContextStrokePath(ctx);
    }

    /* Track ring */
    CGFloat arcR = 16.5;
    CGContextSetLineWidth(ctx, 2.6);
    if (dark) {
        CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.12);
    } else {
        CGContextSetRGBStrokeColor(ctx, 0.0, 0.0, 0.0, 0.09);
    }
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
        CGFloat shCol[4] = { ar, ag, ab, dark ? 0.62 : 0.32 };
        CGColorRef sh = CGColorCreate(cs, shCol);
        CGContextSetShadowWithColor(ctx, CGSizeZero, dark ? 6.0 : 4.0, sh);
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
    CGContextSetLineWidth(ctx, 1.55);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    if (dark) {
        CGContextSetRGBStrokeColor(ctx, 0.92, 0.96, 1.0, 0.92);
    } else {
        CGContextSetRGBStrokeColor(ctx, 0.14, 0.18, 0.28, 0.88);
    }
    CGContextMoveToPoint(ctx, ringCenter.x - 7.5, ringCenter.y + 1.0);
    CGContextAddQuadCurveToPoint(ctx, ringCenter.x, ringCenter.y + 8.5, ringCenter.x + 7.5, ringCenter.y + 1.0);
    CGContextStrokePath(ctx);

    CGContextSetRGBFillColor(ctx, ar, ag, ab, 1.0);
    CGContextFillEllipseInRect(ctx, CGRectMake(ringCenter.x - 3.2, ringCenter.y - 6.8, 6.4, 6.4));

    CGColorSpaceRelease(cs);

    /* Right side semantic typography */
    CGFloat tx = 82.0;
    CGFloat tw = bounds.size.width - tx - 14.0;

    NSMutableParagraphStyle *truncStyle = [[NSMutableParagraphStyle alloc] init];
    truncStyle.lineBreakMode = NSLineBreakByTruncatingTail;

    NSColor *titleCol = dark
        ? [NSColor colorWithSRGBRed:0.96 green:0.98 blue:1.0 alpha:1.0]
        : [NSColor colorWithSRGBRed:0.08 green:0.11 blue:0.18 alpha:1.0];
    NSString *title = phase_title(self.snap.phase, self.snap.grace_remaining_sec);
    NSDictionary *titleAttr = @{
        NSFontAttributeName: [NSFont systemFontOfSize:14.5 weight:NSFontWeightBold],
        NSForegroundColorAttributeName: titleCol,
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
        NSForegroundColorAttributeName: acc,
        NSParagraphStyleAttributeName: truncStyle
    };
    [midLine drawInRect:NSMakeRect(tx, bounds.size.height - 47.0, tw, 15.0) withAttributes:midAttr];

    NSString *subLine = self.snap.sleep_disabled
        ? @"WARNING: Global SleepDisabled=1"
        : @"SleepDisabled=0 · Manual & idle sleep intact";
    NSColor *subCol = self.snap.sleep_disabled
        ? color_phase_accent(AGRYPNIA_PHASE_ENTITLEMENT_ERROR, dark)
        : (dark
            ? [NSColor colorWithSRGBRed:0.62 green:0.70 blue:0.80 alpha:0.95]
            : [NSColor colorWithSRGBRed:0.32 green:0.39 blue:0.49 alpha:0.95]);
    NSDictionary *subAttr = @{
        NSFontAttributeName: [NSFont systemFontOfSize:10.3 weight:NSFontWeightRegular],
        NSForegroundColorAttributeName: subCol,
        NSParagraphStyleAttributeName: truncStyle
    };
    [subLine drawInRect:NSMakeRect(tx, 13.0, tw, 15.0) withAttributes:subAttr];
}
@end

/* -------------------------------------------------------------------------- */
/* Custom View: Precision Hardware Telemetry Metric Tile (Adaptive)           */
/* -------------------------------------------------------------------------- */

@interface AgrypniaMetricTile : NSView
@property (nonatomic, copy) NSString *label;
@property (nonatomic, copy) NSString *value;
@property (nonatomic, copy) NSString *caption;
@property (nonatomic) agrypnia_phase_t dotPhase;
@property (nonatomic) bool useCustomDot;
@property (nonatomic, strong) NSColor *customDotDark;
@property (nonatomic, strong) NSColor *customDotLight;
@end

@implementation AgrypniaMetricTile

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    bool dark = view_is_dark(self);
    CGRect b = self.bounds;
    NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(b, 0.5, 0.5)
                                                       xRadius:11.0 yRadius:11.0];
    NSColor *fill = dark
        ? [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.055]
        : [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.65];
    NSColor *stroke = dark
        ? [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.10]
        : [NSColor colorWithSRGBRed:0.0 green:0.0 blue:0.0 alpha:0.08];
    [fill setFill];
    [bg fill];
    [stroke setStroke];
    bg.lineWidth = 0.75;
    [bg stroke];

    NSColor *lblCol = dark
        ? [NSColor colorWithSRGBRed:0.54 green:0.62 blue:0.74 alpha:1.0]
        : [NSColor colorWithSRGBRed:0.38 green:0.45 blue:0.55 alpha:1.0];
    NSDictionary *lblAttr = @{
        NSFontAttributeName: [NSFont systemFontOfSize:9.0 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: lblCol,
        NSKernAttributeName: @1.1
    };
    [self.label drawInRect:NSMakeRect(12.0, b.size.height - 19.0, b.size.width - 34.0, 12.0)
            withAttributes:lblAttr];

    NSColor *dot = self.useCustomDot
        ? (dark ? self.customDotDark : self.customDotLight)
        : color_phase_accent(self.dotPhase, dark);
    if (dot) {
        CGContextRef ctx = [NSGraphicsContext currentContext].CGContext;
        CGContextSaveGState(ctx);
        [dot setFill];
        CGContextFillEllipseInRect(ctx, CGRectMake(b.size.width - 18.0, b.size.height - 16.5, 6.0, 6.0));
        CGContextRestoreGState(ctx);
    }

    NSColor *valCol = dark
        ? [NSColor colorWithSRGBRed:0.95 green:0.97 blue:1.0 alpha:1.0]
        : [NSColor colorWithSRGBRed:0.09 green:0.12 blue:0.18 alpha:1.0];
    NSDictionary *valAttr = @{
        NSFontAttributeName: [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: valCol
    };
    [self.value drawInRect:NSMakeRect(12.0, 21.0, b.size.width - 20.0, 18.0)
            withAttributes:valAttr];

    NSColor *capCol = dark
        ? [NSColor colorWithSRGBRed:0.50 green:0.58 blue:0.69 alpha:0.95]
        : [NSColor colorWithSRGBRed:0.36 green:0.43 blue:0.53 alpha:0.95];
    NSDictionary *capAttr = @{
        NSFontAttributeName: [NSFont monospacedSystemFontOfSize:9.2 weight:NSFontWeightRegular],
        NSForegroundColorAttributeName: capCol
    };
    [self.caption drawInRect:NSMakeRect(12.0, 7.0, b.size.width - 20.0, 13.0)
              withAttributes:capAttr];
}
@end

/* -------------------------------------------------------------------------- */
/* Custom View: Adaptive Frosted Section Container                            */
/* -------------------------------------------------------------------------- */

@interface AgrypniaCardBox : NSView
@property (nonatomic) CGFloat radius;
@property (nonatomic) bool recessed;
@end

@implementation AgrypniaCardBox
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    bool dark = view_is_dark(self);
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0.5, 0.5)
                                                      xRadius:self.radius > 0 ? self.radius : 12.0
                                                      yRadius:self.radius > 0 ? self.radius : 12.0];
    NSColor *fill = nil;
    NSColor *stroke = nil;
    if (self.recessed) {
        fill = dark
            ? [NSColor colorWithSRGBRed:0.0 green:0.0 blue:0.0 alpha:0.32]
            : [NSColor colorWithSRGBRed:0.08 green:0.12 blue:0.20 alpha:0.055];
        stroke = dark
            ? [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.08]
            : [NSColor colorWithSRGBRed:0.0 green:0.0 blue:0.0 alpha:0.08];
    } else {
        fill = dark
            ? [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.055]
            : [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.65];
        stroke = dark
            ? [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.10]
            : [NSColor colorWithSRGBRed:0.0 green:0.0 blue:0.0 alpha:0.08];
    }
    [fill setFill];
    [p fill];
    [stroke setStroke];
    p.lineWidth = 0.75;
    [p stroke];
}
@end

/* -------------------------------------------------------------------------- */
/* Custom Panel: Borderless Adaptive Popover Window                           */
/* -------------------------------------------------------------------------- */

@interface AgrypniaPanel : NSPanel
@end

@implementation AgrypniaPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

/* -------------------------------------------------------------------------- */
/* Login Item Helper                                                          */
/* -------------------------------------------------------------------------- */

static NSString *login_agent_plist_path(void) {
    return [NSHomeDirectory() stringByAppendingPathComponent:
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

    [fm createDirectoryAtPath:[path stringByDeletingLastPathComponent]
  withIntermediateDirectories:YES attributes:nil error:nil];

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
@property (nonatomic, strong) AgrypniaRootView *panelRoot;
@property (nonatomic, strong) AgrypniaEmblemView *emblemView;
@property (nonatomic, strong) NSTextField *brandLabel;
@property (nonatomic, strong) NSTextField *verBadge;
@property (nonatomic, strong) NSSwitch *masterSwitch;
@property (nonatomic, strong) AgrypniaHeroCard *heroCard;
@property (nonatomic, strong) AgrypniaMetricTile *tilePower;
@property (nonatomic, strong) AgrypniaMetricTile *tileLid;
@property (nonatomic, strong) AgrypniaMetricTile *tileSleep;
@property (nonatomic, strong) AgrypniaMetricTile *tileDisplay;
@property (nonatomic, strong) NSView *div1;
@property (nonatomic, strong) NSView *div2;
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
@property (nonatomic, copy) NSString *previewAppearance;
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

- (void)refreshDynamicChromeForDark:(bool)dark {
    self.panelRoot.layer.borderColor = (dark
        ? [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.14]
        : [NSColor colorWithSRGBRed:0.0 green:0.0 blue:0.0 alpha:0.12]).CGColor;

    NSColor *divCol = dark
        ? [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.08]
        : [NSColor colorWithSRGBRed:0.0 green:0.0 blue:0.0 alpha:0.08];
    self.div1.layer.backgroundColor = divCol.CGColor;
    self.div2.layer.backgroundColor = divCol.CGColor;

    self.verBadge.textColor = dark
        ? [NSColor colorWithSRGBRed:0.46 green:0.84 blue:0.98 alpha:0.95]
        : [NSColor colorWithSRGBRed:0.01 green:0.46 blue:0.74 alpha:1.0];
    self.verBadge.layer.backgroundColor = (dark
        ? [NSColor colorWithSRGBRed:0.22 green:0.74 blue:0.97 alpha:0.14]
        : [NSColor colorWithSRGBRed:0.01 green:0.52 blue:0.82 alpha:0.11]).CGColor;

    [self.emblemView setNeedsDisplay:YES];
    [self.heroCard setNeedsDisplay:YES];
    [self.tilePower setNeedsDisplay:YES];
    [self.tileLid setNeedsDisplay:YES];
    [self.tileSleep setNeedsDisplay:YES];
    [self.tileDisplay setNeedsDisplay:YES];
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

    /* Native Adaptive macOS Popover Frosted Glass — automatically follows Light/Dark Mode */
    AgrypniaRootView *vev = [[AgrypniaRootView alloc] initWithFrame:frame];
    vev.material = NSVisualEffectMaterialPopover;
    vev.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    vev.state = NSVisualEffectStateActive;
    vev.wantsLayer = YES;
    vev.layer.cornerRadius = 18.0;
    vev.layer.masksToBounds = YES;
    vev.layer.borderWidth = 1.0;

    if ([self.previewAppearance isEqualToString:@"light"]) {
        vev.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    } else if ([self.previewAppearance isEqualToString:@"dark"]) {
        vev.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    }

    __weak typeof(self) weakSelf = self;
    vev.onAppearanceChanged = ^(bool dark) {
        [weakSelf refreshDynamicChromeForDark:dark];
    };

    self.panel.contentView = vev;
    self.panelRoot = vev;

    CGFloat pad = 16.0;
    CGFloat innerW = kPanelW - 2.0 * pad;

    /* 1. Header Bar */
    CGFloat headerY = kPanelH - 46.0;
    self.emblemView = [[AgrypniaEmblemView alloc] initWithFrame:NSMakeRect(pad, headerY + 3.0, 26.0, 26.0)];
    [vev addSubview:self.emblemView];

    self.brandLabel = [self makeLabel:@"AGRYPNIA" size:13.5 weight:NSFontWeightBold color:[NSColor labelColor]];
    NSMutableAttributedString *bStr = [[NSMutableAttributedString alloc]
        initWithString:@"AGRYPNIA"
            attributes:@{
                NSFontAttributeName: [NSFont systemFontOfSize:13.5 weight:NSFontWeightBold],
                NSForegroundColorAttributeName: [NSColor labelColor],
                NSKernAttributeName: @1.8
            }];
    self.brandLabel.attributedStringValue = bStr;
    self.brandLabel.frame = NSMakeRect(pad + 34.0, headerY + 7.0, 108.0, 18.0);
    [vev addSubview:self.brandLabel];

    self.verBadge = [self makeLabel:@"v1.0.1" size:9.2 weight:NSFontWeightMedium color:[NSColor controlAccentColor]];
    self.verBadge.font = [NSFont monospacedSystemFontOfSize:9.2 weight:NSFontWeightMedium];
    self.verBadge.alignment = NSTextAlignmentCenter;
    self.verBadge.wantsLayer = YES;
    self.verBadge.layer.cornerRadius = 5.0;
    self.verBadge.frame = NSMakeRect(pad + 132.0, headerY + 8.5, 44.0, 15.5);
    [vev addSubview:self.verBadge];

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

    /* Row 1: USB-C PD Debounce */
    NSTextField *r1Lbl = [self makeLabel:@"USB-C PD Debounce" size:11.5 weight:NSFontWeightMedium color:[NSColor labelColor]];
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

    self.div1 = [[NSView alloc] initWithFrame:NSMakeRect(12.0, ctrlH - 38.0, innerW - 24.0, 0.75)];
    self.div1.wantsLayer = YES;
    [ctrlBox addSubview:self.div1];

    /* Row 2: Closed-Lid Internal Display Sleep */
    NSTextField *r2Lbl = [self makeLabel:@"Closed-Lid Panel" size:11.5 weight:NSFontWeightMedium color:[NSColor labelColor]];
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

    self.div2 = [[NSView alloc] initWithFrame:NSMakeRect(12.0, ctrlH - 76.0, innerW - 24.0, 0.75)];
    self.div2.wantsLayer = YES;
    [ctrlBox addSubview:self.div2];

    /* Row 3: Launch at Login */
    NSTextField *r3Lbl = [self makeLabel:@"Launch at Login" size:11.5 weight:NSFontWeightMedium color:[NSColor labelColor]];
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
    logBox.recessed = YES;
    [vev addSubview:logBox];

    NSTextField *logHdr = [self makeLabel:@"KERNEL EVENT STREAM"
                                     size:8.5
                                   weight:NSFontWeightSemibold
                                    color:[NSColor secondaryLabelColor]];
    logHdr.frame = NSMakeRect(11.0, logH - 18.0, innerW - 22.0, 11.0);
    [logBox addSubview:logHdr];

    self.eventConsole = [self makeLabel:@"Awaiting IOKit power notifications..."
                                   size:9.2
                                 weight:NSFontWeightRegular
                                  color:[NSColor labelColor]];
    self.eventConsole.font = [NSFont monospacedSystemFontOfSize:9.2 weight:NSFontWeightRegular];
    self.eventConsole.maximumNumberOfLines = 3;
    self.eventConsole.lineBreakMode = NSLineBreakByTruncatingTail;
    self.eventConsole.frame = NSMakeRect(11.0, 7.0, innerW - 22.0, 44.0);
    [logBox addSubview:self.eventConsole];

    /* 6. Footer Bar (Native adaptive rounded AppKit buttons) */
    CGFloat footY = 14.0;
    NSTextField *cpuLbl = [self makeLabel:@"0.0% CPU · CFRunLoop · C11"
                                     size:9.5
                                   weight:NSFontWeightRegular
                                    color:[NSColor secondaryLabelColor]];
    cpuLbl.font = [NSFont monospacedSystemFontOfSize:9.5 weight:NSFontWeightRegular];
    cpuLbl.frame = NSMakeRect(pad + 2.0, footY + 4.0, 186.0, 14.0);
    [vev addSubview:cpuLbl];

    self.checkBtn = [NSButton buttonWithTitle:@"Self-Check" target:self action:@selector(onSelfCheck:)];
    self.checkBtn.bezelStyle = NSBezelStyleRounded;
    self.checkBtn.controlSize = NSControlSizeSmall;
    self.checkBtn.frame = NSMakeRect(kPanelW - pad - 134.0, footY, 78.0, 22.0);
    [vev addSubview:self.checkBtn];

    NSButton *quitBtn = [NSButton buttonWithTitle:@"Quit" target:self action:@selector(onQuit:)];
    quitBtn.bezelStyle = NSBezelStyleRounded;
    quitBtn.controlSize = NSControlSizeSmall;
    quitBtn.frame = NSMakeRect(kPanelW - pad - 50.0, footY, 50.0, 22.0);
    [vev addSubview:quitBtn];

    [self refreshDynamicChromeForDark:view_is_dark(vev)];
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

    if (self.panel.isVisible) [self hidePanel];
    else [self showPanel];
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
    NSStatusBarButton *btn = self.statusItem.button;
    btn.image = make_menubar_icon(s.phase);
    if (s.phase == AGRYPNIA_PHASE_PD_DEBOUNCE && s.grace_remaining_sec > 0) {
        btn.title = [NSString stringWithFormat:@" %ds", s.grace_remaining_sec];
        btn.font = [NSFont monospacedDigitSystemFontOfSize:11.0 weight:NSFontWeightMedium];
    } else {
        btn.title = @"";
    }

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
    self.tilePower.dotPhase = s.ac_attached ? AGRYPNIA_PHASE_VIGIL_ARMED : AGRYPNIA_PHASE_PD_DEBOUNCE;
    [self.tilePower setNeedsDisplay:YES];

    /* Tile 2: Clamshell */
    self.tileLid.value = s.lid_closed ? @"Lid Closed" : @"Lid Open";
    self.tileLid.caption = s.lid_closed ? @"AppleClamshellState=1" : @"AppleClamshellState=0";
    self.tileLid.dotPhase = s.lid_closed ? AGRYPNIA_PHASE_VIGIL_CLOSED : AGRYPNIA_PHASE_STANDBY_BATTERY;
    [self.tileLid setNeedsDisplay:YES];

    /* Tile 3: Global Sleep Gate */
    self.tileSleep.value = s.sleep_disabled ? @"Blocked (1)" : @"Native (0)";
    self.tileSleep.caption = s.sleep_disabled ? @"pmset disablesleep 1!" : @"SleepDisabled=No";
    self.tileSleep.dotPhase = s.sleep_disabled ? AGRYPNIA_PHASE_ENTITLEMENT_ERROR : AGRYPNIA_PHASE_VIGIL_ARMED;
    [self.tileSleep setNeedsDisplay:YES];

    /* Tile 4: Display Topology */
    if (s.external_displays > 0) {
        self.tileDisplay.value = [NSString stringWithFormat:@"External +%u", s.external_displays];
        self.tileDisplay.caption = s.desktop_mode ? @"DesktopMode=Yes" : @"CGExternalActive";
        self.tileDisplay.dotPhase = AGRYPNIA_PHASE_VIGIL_CLOSED;
    } else {
        self.tileDisplay.value = @"Internal Only";
        self.tileDisplay.caption = [NSString stringWithFormat:@"DesktopMode=No · %u CG", s.total_displays];
        self.tileDisplay.dotPhase = AGRYPNIA_PHASE_STANDBY_BATTERY;
    }
    [self.tileDisplay setNeedsDisplay:YES];
}

- (void)renderPreviewToPath:(NSString *)outPath {
    bool dark = view_is_dark(self.panelRoot);
    CGFloat margin = 28.0;
    CGFloat cw = kPanelW + margin * 2.0;
    CGFloat ch = kPanelH + margin * 2.0;
    int pxW = (int)(cw * 2.0);
    int pxH = (int)(ch * 2.0);

    NSBitmapImageRep *panelRep = [[NSBitmapImageRep alloc]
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

    /* Studio backdrop matching Light or Dark macOS desktop ambiance */
    if (dark) {
        CGFloat bgCols[] = { 0.065, 0.095, 0.165, 1.0, 0.032, 0.042, 0.075, 1.0 };
        CGGradientRef bgGrad = CGGradientCreateWithColorComponents(cs, bgCols, (CGFloat[]){0.0, 1.0}, 2);
        CGContextDrawLinearGradient(ctx, bgGrad, CGPointMake(0, ch), CGPointMake(cw, 0), 0);
        CGGradientRelease(bgGrad);
    } else {
        CGFloat bgCols[] = { 0.87, 0.91, 0.96, 1.0, 0.79, 0.85, 0.93, 1.0 };
        CGGradientRef bgGrad = CGGradientCreateWithColorComponents(cs, bgCols, (CGFloat[]){0.0, 1.0}, 2);
        CGContextDrawLinearGradient(ctx, bgGrad, CGPointMake(0, ch), CGPointMake(cw, 0), 0);
        CGGradientRelease(bgGrad);
    }

    CGRect pRect = CGRectMake(margin, margin, kPanelW, kPanelH);
    CGContextSaveGState(ctx);
    CGFloat shAlpha = dark ? 0.55 : 0.20;
    CGColorRef shCol = CGColorCreate(cs, (CGFloat[]){0.0, 0.0, 0.0, shAlpha});
    CGContextSetShadowWithColor(ctx, CGSizeMake(0, -10.0), 26.0, shCol);
    NSBezierPath *panelClip = [NSBezierPath bezierPathWithRoundedRect:pRect xRadius:18.0 yRadius:18.0];
    NSColor *backing = dark
        ? [NSColor colorWithSRGBRed:0.13 green:0.14 blue:0.17 alpha:0.96]
        : [NSColor colorWithSRGBRed:0.95 green:0.96 blue:0.98 alpha:0.95];
    [backing setFill];
    [panelClip fill];
    CGColorRelease(shCol);
    CGContextRestoreGState(ctx);

    CGContextSaveGState(ctx);
    [panelClip addClip];
    [panelRep drawInRect:pRect];
    CGContextRestoreGState(ctx);

    NSColor *rim = dark
        ? [NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:0.14]
        : [NSColor colorWithSRGBRed:0.0 green:0.0 blue:0.0 alpha:0.10];
    [rim setStroke];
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
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(250 * NSEC_PER_MSEC)),
                       dispatch_get_main_queue(), ^{
            agrypnia_snapshot_t snap;
            agrypnia_query_snapshot(&snap);
            [self applySnapshot:snap];
            [self refreshDynamicChromeForDark:view_is_dark(self.panelRoot)];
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
            "  --daemon                      Headless daemon mode (no AppKit initialization)\n"
            "  --show                        Open popover panel immediately on GUI launch\n"
            "  --ac-grace <sec>              USB-C PD debounce on battery drop while closed (default: 10)\n"
            "  --display-settle <sec>        Delay before sleeping internal panel on close (default: 3)\n"
            "  --no-display-sleep            Disable internal display idle request on lid close\n"
            "  --log <path>                  Append headless daemon logs to file\n"
            "  --verbose                     Verbose event logging\n"
            "  --render-preview <png>        Render 2x Retina preview of live AppKit HUD and exit\n"
            "  --preview-appearance <l|d>    Force light or dark appearance for --render-preview\n"
            "  --version                     Print version\n"
            "  -h, --help                    Show this help\n",
            AGRYPNIA_VERSION, prog, prog, prog, prog);
}

int main(int argc, char **argv) {
    bool daemon_mode = false;
    bool do_status = false;
    bool do_check = false;
    bool show_panel = false;
    const char *preview_path = NULL;
    const char *preview_app = NULL;
    agrypnia_config_t cfg = agrypnia_default_config();

    int clean_argc = 0;
    char **clean_argv = calloc((size_t)argc + 1, sizeof(char *));
    for (int i = 0; i < argc; i++) {
        if (i > 0 && strncmp(argv[i], "-psn_", 5) == 0) {
            show_panel = true;
            continue;
        }
        clean_argv[clean_argc++] = argv[i];
    }

    static const struct option long_opts[] = {
        {"daemon",             no_argument,       NULL, 'D'},
        {"show",               no_argument,       NULL, 'S'},
        {"ac-grace",           required_argument, NULL, 'g'},
        {"display-settle",     required_argument, NULL, 'd'},
        {"no-display-sleep",   no_argument,       NULL, 'N'},
        {"log",                required_argument, NULL, 'l'},
        {"verbose",            no_argument,       NULL, 'v'},
        {"status",             no_argument,       NULL, 's'},
        {"check",              no_argument,       NULL, 'c'},
        {"render-preview",     required_argument, NULL, 'P'},
        {"preview-appearance", required_argument, NULL, 'A'},
        {"version",            no_argument,       NULL, 'V'},
        {"help",               no_argument,       NULL, 'h'},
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
            case 'A': preview_app = optarg; break;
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

    if (do_status) return agrypnia_cli_status();
    if (do_check)  return agrypnia_cli_check();
    if (daemon_mode) return agrypnia_cli_daemon(&cfg);

    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];

        AgrypniaAppDelegate *delegate = [[AgrypniaAppDelegate alloc] init];
        delegate.showPanelOnLaunch = show_panel;
        if (preview_path) {
            delegate.previewOutputPath = [NSString stringWithUTF8String:preview_path];
        }
        if (preview_app) {
            delegate.previewAppearance = [NSString stringWithUTF8String:preview_app];
        }
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
