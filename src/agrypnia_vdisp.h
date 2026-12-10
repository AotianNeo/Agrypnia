/*
 * Agrypnia — On-Demand Closed-Lid Virtual Display & Panel Disconnect Controller
 *
 * Dynamically creates a native HiDPI CGVirtualDisplay ONLY when:
 *   - Vigil is active on AC power (full wake, never during DarkWake)
 *   - The lid is closed
 *   - No physical external display (or user-managed virtual display) is online
 *
 * On Apple Silicon, pairs the virtual display with session-scoped
 * CGSConfigureDisplayEnabled(config, builtinID, false) so Remote Desktop clients
 * (UU Remote, VNC, Screen Sharing, RustDesk) render smoothly on the virtual
 * HiDPI framebuffer without ever waking or lighting up the closed built-in panel.
 *
 * Immediately restores the built-in panel and tears down the virtual display on
 * lid open, system sleep, AC unplug, physical monitor hot-plug, toggle-off, or
 * process termination.
 *
 * Copyright (c) 2026 AotianNeo. MIT License.
 */

#ifndef AGRYPNIA_VDISP_H
#define AGRYPNIA_VDISP_H

#import <Foundation/Foundation.h>
#include "agrypnia_core.h"
#include <stdbool.h>
#include <stdint.h>

typedef struct {
    bool supported;
    bool can_disconnect_builtin;
    bool active;
    bool builtin_disconnected;
    bool has_physical_external;
    uint32_t virtual_display_id;
    uint32_t builtin_display_id;
    uint32_t width;
    uint32_t height;
    uint32_t refresh_hz;
} agrypnia_vdisp_status_t;

typedef void (^AgrypniaVDispLogBlock)(NSString *message);
typedef void (^AgrypniaVDispChangeBlock)(agrypnia_vdisp_status_t status);

@interface AgrypniaVirtualDisplayController : NSObject

@property (nonatomic) bool enabled;

- (instancetype)initWithLogHandler:(AgrypniaVDispLogBlock)logHandler
                     changeHandler:(AgrypniaVDispChangeBlock)changeHandler;

- (agrypnia_vdisp_status_t)currentStatus;
- (void)updateForSnapshot:(agrypnia_snapshot_t)snap;
- (void)teardownImmediate:(NSString *)reason;
- (int)emergencyRestoreDisplay;
- (void)shutdown;

@end

void agrypnia_vdisp_check_support(bool *out_has_vdisp, bool *out_has_disconnect);
int agrypnia_vdisp_force_restore_builtin(uint32_t *out_last_display_id);
void agrypnia_vdisp_print_active_displays(void);

#endif /* AGRYPNIA_VDISP_H */
