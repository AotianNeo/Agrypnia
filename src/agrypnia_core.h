/*
 * Agrypnia — Sovereign Closed-Lid Vigil Engine for macOS (Core C11 API)
 *
 * Uses powerd's native private assertion property `AppliesOnLidClose`
 * (entitlement: `com.apple.private.iokit.assertonlidclose`) so powerd
 * manages XNU's `IOPMrootDomain::clamshellSleepDisableMask` cleanly
 * without ever mutating global `pmset disablesleep`.
 *
 * Copyright (c) 2026 AotianNeo. MIT License.
 */

#ifndef AGRYPNIA_CORE_H
#define AGRYPNIA_CORE_H

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define AGRYPNIA_VERSION "1.0.1"

typedef enum {
    AGRYPNIA_PHASE_PAUSED = 0,
    AGRYPNIA_PHASE_STANDBY_BATTERY,
    AGRYPNIA_PHASE_VIGIL_ARMED,
    AGRYPNIA_PHASE_VIGIL_CLOSED,
    AGRYPNIA_PHASE_PD_DEBOUNCE,
    AGRYPNIA_PHASE_EXTERNAL_DAEMON,
    AGRYPNIA_PHASE_ENTITLEMENT_ERROR
} agrypnia_phase_t;

typedef struct {
    int ac_grace_sec;           /* USB-C PD loss debounce when lid closed (default: 10) */
    int display_settle_sec;     /* Delay before sleeping internal panel on close (default: 3) */
    bool sleep_internal_display;/* Request display idle on single-internal-panel close */
    bool enabled;               /* Master vigil enable switch */
    bool verbose;
    const char *log_path;
} agrypnia_config_t;

typedef struct {
    agrypnia_phase_t phase;
    bool ac_attached;           /* AppleSmartBattery::ExternalConnected (AlDente-safe) */
    bool ac_iops;               /* IOPSGetProvidingPowerSourceType == AC Power */
    bool lid_closed;            /* IOPMrootDomain::AppleClamshellState */
    bool causes_sleep;          /* IOPMrootDomain::AppleClamshellCausesSleep */
    bool sleep_disabled;        /* IOPMrootDomain::SleepDisabled (should always be false) */
    bool desktop_mode;          /* IOPMrootDomain::DesktopMode */
    uint32_t total_displays;    /* Online CG display count */
    uint32_t external_displays; /* Non-builtin display count */
    bool holding_assertion;     /* True if this process owns an active AppliesOnLidClose assertion */
    IOPMAssertionID assertion_id;
    bool external_assertion;    /* True if another process (e.g. root LaunchDaemon) holds one */
    int external_pid;
    char external_name[128];
    int grace_remaining_sec;    /* >0 while in AGRYPNIA_PHASE_PD_DEBOUNCE */
    IOReturn last_error;        /* Last assertion IOReturn if failed */
} agrypnia_snapshot_t;

typedef struct {
    bool powerd_ok;
    IOReturn powerd_ret;
    IOPMAssertionID test_assertion_id;
    bool skylight_ok;
    bool sleep_disabled_warn;
} agrypnia_check_result_t;

typedef void (*agrypnia_state_cb)(const agrypnia_snapshot_t *snap, void *ctx);
typedef void (*agrypnia_log_cb)(const char *timestamp, const char *message, void *ctx);

/* Default configuration */
agrypnia_config_t agrypnia_default_config(void);

/* Lifecycle: attaches all IOKit/IOPS/Timer sources to CFRunLoopGetCurrent() */
bool agrypnia_engine_start(const agrypnia_config_t *cfg,
                           agrypnia_state_cb state_cb,
                           agrypnia_log_cb log_cb,
                           void *ctx);

void agrypnia_engine_stop(void);

/* Live runtime reconfiguration (safe to call from main RunLoop / AppKit UI) */
void agrypnia_engine_set_enabled(bool enabled);
void agrypnia_engine_set_ac_grace(int seconds);
void agrypnia_engine_set_display_policy(bool sleep_internal, int settle_seconds);
void agrypnia_engine_refresh(void);

/* Live snapshot & diagnostics (work both standalone and while engine is running) */
void agrypnia_query_snapshot(agrypnia_snapshot_t *out_snap);
agrypnia_check_result_t agrypnia_run_self_check(void);

/* Headless CLI entrypoints */
int agrypnia_cli_status(void);
int agrypnia_cli_check(void);
int agrypnia_cli_daemon(const agrypnia_config_t *cfg);

#ifdef __cplusplus
}
#endif

#endif /* AGRYPNIA_CORE_H */
