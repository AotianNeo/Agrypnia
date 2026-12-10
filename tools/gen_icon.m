/*
 * Agrypnia Vector App Icon Generator (CoreGraphics -> .iconset PNGs)
 * Draws a precision obsidian squircle emblem: closed clamshell horizon arc
 * sheltering a luminous emerald-cyan awake core & degree reticle.
 */

#import <Cocoa/Cocoa.h>
#include <math.h>
#include <stdio.h>

static void draw_agrypnia_icon(CGContextRef ctx, CGFloat s) {
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();

    /* macOS standard squircle padding (~9.7% inset on 1024px canvas) */
    CGFloat pad = s * 0.09765625;
    CGRect box = CGRectMake(pad, pad, s - 2.0 * pad, s - 2.0 * pad);
    CGFloat r = box.size.width * 0.2237;

    /* Drop shadow */
    CGContextSaveGState(ctx);
    CGFloat shadowCol[4] = {0.0, 0.0, 0.0, 0.45};
    CGColorRef shc = CGColorCreate(cs, shadowCol);
    CGContextSetShadowWithColor(ctx, CGSizeMake(0, -s * 0.018), s * 0.036, shc);
    CGPathRef bgPath = CGPathCreateWithRoundedRect(box, r, r, NULL);
    CGContextAddPath(ctx, bgPath);
    CGContextSetRGBFillColor(ctx, 0.04, 0.055, 0.095, 1.0);
    CGContextFillPath(ctx);
    CGColorRelease(shc);
    CGContextRestoreGState(ctx);

    /* Clip to squircle */
    CGContextSaveGState(ctx);
    CGContextAddPath(ctx, bgPath);
    CGContextClip(ctx);

    /* Deep obsidian-midnight radial metallic gradient */
    CGFloat bgColors[] = {
        0.095, 0.125, 0.205, 1.0,
        0.052, 0.068, 0.118, 1.0,
        0.025, 0.032, 0.060, 1.0
    };
    CGFloat bgLocs[] = {0.0, 0.55, 1.0};
    CGGradientRef bgGrad = CGGradientCreateWithColorComponents(cs, bgColors, bgLocs, 3);
    CGPoint center = CGPointMake(s * 0.5, s * 0.48);
    CGPoint topCenter = CGPointMake(s * 0.5, s * 0.62);
    CGContextDrawRadialGradient(ctx, bgGrad, topCenter, 0.0, center, s * 0.56,
                                kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGGradientRelease(bgGrad);

    /* Subtle cyan-emerald core ambient bloom */
    CGFloat bloomColors[] = {
        0.18, 0.94, 0.78, 0.34,
        0.06, 0.64, 0.88, 0.14,
        0.04, 0.20, 0.36, 0.00
    };
    CGFloat bloomLocs[] = {0.0, 0.42, 1.0};
    CGGradientRef bloomGrad = CGGradientCreateWithColorComponents(cs, bloomColors, bloomLocs, 3);
    CGPoint corePt = CGPointMake(s * 0.5, s * 0.435);
    CGContextDrawRadialGradient(ctx, bloomGrad, corePt, 0.0, corePt, s * 0.34, 0);
    CGGradientRelease(bloomGrad);

    /* Precision degree reticle ticks */
    CGFloat reticleR = s * 0.285;
    for (int i = 0; i < 48; i++) {
        CGFloat ang = (CGFloat)i * (2.0 * M_PI / 48.0);
        bool major = (i % 6 == 0);
        CGFloat innerR = reticleR - (major ? s * 0.024 : s * 0.012);
        CGPoint p1 = CGPointMake(center.x + cos(ang) * innerR, center.y + sin(ang) * innerR);
        CGPoint p2 = CGPointMake(center.x + cos(ang) * reticleR, center.y + sin(ang) * reticleR);
        CGContextSetLineWidth(ctx, major ? s * 0.0055 : s * 0.003);
        CGContextSetRGBStrokeColor(ctx, 0.62, 0.76, 0.92, major ? 0.36 : 0.14);
        CGContextMoveToPoint(ctx, p1.x, p1.y);
        CGContextAddLineToPoint(ctx, p2.x, p2.y);
        CGContextStrokePath(ctx);
    }

    /* Outer fine orbital ring */
    CGContextSetLineWidth(ctx, s * 0.006);
    CGContextSetRGBStrokeColor(ctx, 0.30, 0.85, 0.80, 0.28);
    CGContextAddArc(ctx, center.x, center.y, s * 0.245, 0, 2.0 * M_PI, 0);
    CGContextStrokePath(ctx);

    /* Lower vigil luminous arc (awake core beneath the closed shell) */
    CGContextSaveGState(ctx);
    CGFloat arcGlow[4] = {0.20, 0.95, 0.78, 0.65};
    CGColorRef agc = CGColorCreate(cs, arcGlow);
    CGContextSetShadowWithColor(ctx, CGSizeZero, s * 0.025, agc);
    CGContextSetLineWidth(ctx, s * 0.018);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetRGBStrokeColor(ctx, 0.24, 0.94, 0.76, 0.95);
    CGContextAddArc(ctx, center.x, center.y, s * 0.245, -M_PI * 0.85, -M_PI * 0.15, 0);
    CGContextStrokePath(ctx);
    CGColorRelease(agc);
    CGContextRestoreGState(ctx);

    /* Closed Clamshell Dome / Horizon Canopy (sculpted obsidian upper shell) */
    CGContextSaveGState(ctx);
    CGMutablePathRef lidPath = CGPathCreateMutable();
    CGFloat lidLeft = s * 0.265;
    CGFloat lidRight = s * 0.735;
    CGFloat lidY = s * 0.515;
    CGPathMoveToPoint(lidPath, NULL, lidLeft, lidY);
    CGPathAddCurveToPoint(lidPath, NULL,
                          s * 0.34, s * 0.685,
                          s * 0.66, s * 0.685,
                          lidRight, lidY);
    CGPathAddCurveToPoint(lidPath, NULL,
                          s * 0.60, s * 0.545,
                          s * 0.40, s * 0.545,
                          lidLeft, lidY);
    CGPathCloseSubpath(lidPath);

    CGContextAddPath(ctx, lidPath);
    CGContextClip(ctx);
    CGFloat lidColors[] = {
        0.90, 0.94, 1.00, 0.95,
        0.48, 0.56, 0.68, 0.92,
        0.16, 0.20, 0.30, 0.96
    };
    CGFloat lidLocs[] = {0.0, 0.42, 1.0};
    CGGradientRef lidGrad = CGGradientCreateWithColorComponents(cs, lidColors, lidLocs, 3);
    CGContextDrawLinearGradient(ctx, lidGrad,
                                CGPointMake(s * 0.5, s * 0.68),
                                CGPointMake(s * 0.5, s * 0.50), 0);
    CGGradientRelease(lidGrad);
    CGContextRestoreGState(ctx);

    /* Razor platinum rim highlight on clamshell lip */
    CGContextSetLineWidth(ctx, s * 0.008);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetRGBStrokeColor(ctx, 0.88, 0.95, 1.0, 0.85);
    CGContextMoveToPoint(ctx, lidLeft + s * 0.015, lidY + s * 0.004);
    CGContextAddCurveToPoint(ctx, s * 0.40, s * 0.550, s * 0.60, s * 0.550, lidRight - s * 0.015, lidY + s * 0.004);
    CGContextStrokePath(ctx);
    CGPathRelease(lidPath);

    /* Central Lucid Core Orb beneath closed canopy */
    CGContextSaveGState(ctx);
    CGFloat orbGlow[4] = {0.20, 0.96, 0.80, 0.90};
    CGColorRef ogc = CGColorCreate(cs, orbGlow);
    CGContextSetShadowWithColor(ctx, CGSizeZero, s * 0.045, ogc);

    CGFloat orbR = s * 0.068;
    CGRect orbRect = CGRectMake(corePt.x - orbR, corePt.y - orbR, orbR * 2.0, orbR * 2.0);
    CGContextAddEllipseInRect(ctx, orbRect);
    CGContextClip(ctx);
    CGFloat orbColors[] = {
        0.94, 1.00, 0.98, 1.0,
        0.26, 0.96, 0.78, 1.0,
        0.05, 0.62, 0.82, 1.0
    };
    CGFloat orbLocs[] = {0.0, 0.48, 1.0};
    CGGradientRef orbGrad = CGGradientCreateWithColorComponents(cs, orbColors, orbLocs, 3);
    CGContextDrawRadialGradient(ctx, orbGrad,
                                CGPointMake(corePt.x - orbR * 0.2, corePt.y + orbR * 0.25), 0.0,
                                corePt, orbR,
                                kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGGradientRelease(orbGrad);
    CGColorRelease(ogc);
    CGContextRestoreGState(ctx);

    /* Inner glass rim bevel on squircle */
    CGContextSetLineWidth(ctx, s * 0.007);
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.16);
    CGPathRef insetPath = CGPathCreateWithRoundedRect(CGRectInset(box, s * 0.0035, s * 0.0035), r - s * 0.0035, r - s * 0.0035, NULL);
    CGContextAddPath(ctx, insetPath);
    CGContextStrokePath(ctx);
    CGPathRelease(insetPath);

    CGContextRestoreGState(ctx);
    CGPathRelease(bgPath);
    CGColorSpaceRelease(cs);
}

static bool write_png(const char *path, int px) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL
                      pixelsWide:px
                      pixelsHigh:px
                   bitsPerSample:8
                 samplesPerPixel:4
                        hasAlpha:YES
                        isPlanar:NO
                  colorSpaceName:NSCalibratedRGBColorSpace
                     bytesPerRow:0
                    bitsPerPixel:0];
    if (!rep) return false;

    NSGraphicsContext *gctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:gctx];
    CGContextRef ctx = gctx.CGContext;
    CGContextClearRect(ctx, CGRectMake(0, 0, px, px));
    CGContextSetShouldAntialias(ctx, true);
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    draw_agrypnia_icon(ctx, (CGFloat)px);
    [NSGraphicsContext restoreGraphicsState];

    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return [png writeToFile:[NSString stringWithUTF8String:path] atomically:YES];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 2) {
            fprintf(stderr, "Usage: %s <output.iconset>\n", argv[0]);
            return 2;
        }
        NSString *dir = [NSString stringWithUTF8String:argv[1]];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];

        const struct { const char *name; int px; } specs[] = {
            {"icon_16x16.png",      16},
            {"icon_16x16@2x.png",   32},
            {"icon_32x32.png",      32},
            {"icon_32x32@2x.png",   64},
            {"icon_128x128.png",    128},
            {"icon_128x128@2x.png", 256},
            {"icon_256x256.png",    256},
            {"icon_256x256@2x.png", 512},
            {"icon_512x512.png",    512},
            {"icon_512x512@2x.png", 1024},
        };

        for (size_t i = 0; i < sizeof(specs) / sizeof(specs[0]); i++) {
            NSString *p = [dir stringByAppendingPathComponent:[NSString stringWithUTF8String:specs[i].name]];
            if (!write_png(p.UTF8String, specs[i].px)) {
                fprintf(stderr, "Failed to write %s\n", p.UTF8String);
                return 1;
            }
        }
        return 0;
    }
}
