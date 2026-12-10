/*
 * Agrypnia — Sovereign Closed-Lid & DarkWake Vigil Engine for macOS (Core C11 API)
 *
 * Uses powerd's native private assertion property `AppliesOnLidClose`
 * (sole entitlement: `com.apple.private.iokit.assertonlidclose`) paired with
 * `NetworkClientActive` so:
 *   - On AC (FullWake): powerd manages XNU `clamshellSleepDisableMask` natively
 *     while `SleepDisabled` stays `0` and WindowServer natively powers down the
 *     built-in panel on lid close.
 *   - On AC plug while sleeping closed (DarkWake): SMC `USB-C_plug` wakes into
 *     DarkWake with display hardware OFF; PreventSystemSleep (kCPU) +
 *     NetworkClientActive (NetAcc) keep CPU and networking/SSH online without
 *     promoting to FullWake or lighting the screen.
 *   - On battery: releasing both assertions lets XNU natively sleep the Mac.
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

#define AGRYPNIA_VERSION "1.2.0"

typedef enum {
    AGRYPNIA_PHASE_PAUSED = 0,
    AGRYPNIA_PHASE_STANDBY_BATTERY,
    AGRYPNIA_PHASE_VIGIL_ARMED,
    AGRYPNIA_PHASE_VIGIL_CLOSED,
    AGRYPNIA_PHASE_VIGIL_DARKWAKE,
    AGRYPNIA_PHASE_PD_DEBOUNCE,
    AGRYPNIA_PHASE_EXTERNAL_DAEMON,
    AGRYPNIA_PHASE_ENTITLEMENT_ERROR
} agrypnia_phase_t;

typedef struct {
    int ac_grace_sec;       /* Optional multi-port GaN PD debounce (default: 0 = instant) */
    bool keep_network;      /* Hold NetworkClientActive on AC for DarkWake SSH/services (default: true) */
    bool enabled;           /* Master vigil enable switch */
    bool verbose;
    const char *log_path;
} agrypnia_config_t;

typedef struct {
    agrypnia_phase_t phase;
    bool ac_attached;       /* AppleSmartBattery::ExternalConnected (AlDente-safe) */
    bool ac_iops;           /* IOPSGetProvidingPowerSourceType == AC Power */
    bool lid_closed;        /* IOPMrootDomain::AppleClamshellState */
    bool dark_wake;         /* !(IOPMrootDomain::System Capabilities & Graphics) */
    bool causes_sleep;      /* IOPMrootDomain::AppleClamshellCausesSleep */
    bool sleep_disabled;    /* IOPMrootDomain::SleepDisabled (always false) */
    bool desktop_mode;      /* IOPMrootDomain::DesktopMode */
    uint32_t sys_caps;      /* Raw IOPMrootDomain::System Capabilities bitmask */
    bool holding_assertion; /* True if this process owns PreventSystemSleep(AppliesOnLidClose=1 or fallback) */
    bool using_lid_entitlement; /* True if AppliesOnLidClose=1 was accepted by powerd (SIP/AMFI off) */
    IOPMAssertionID assertion_id;
    bool holding_network;   /* True if this process owns NetworkClientActive */
    IOPMAssertionID network_assertion_id;
    bool external_assertion;/* True if another process (e.g. root LaunchDaemon) holds AppliesOnLidClose */
    int external_pid;
    char external_name[128];
    int grace_remaining_sec;/* >0 while in AGRYPNIA_PHASE_PD_DEBOUNCE */
    IOReturn last_error;
} agrypnia_snapshot_t;

typedef struct {
    bool powerd_ok;
    IOReturn powerd_ret;
    IOPMAssertionID test_assertion_id;
    bool network_ok;
    IOReturn network_ret;
    bool sleep_disabled_warn;
} agrypnia_check_result_t;

typedef void (*agrypnia_state_cb)(const agrypnia_snapshot_t *snap, void *ctx);
typedef void (*agrypnia_log_cb)(const char *timestamp, const char *message, void *ctx);

agrypnia_config_t agrypnia_default_config(void);

bool agrypnia_engine_start(const agrypnia_config_t *cfg,
                           agrypnia_state_cb state_cb,
                           agrypnia_log_cb log_cb,
                           void *ctx);

void agrypnia_engine_stop(void);

void agrypnia_engine_set_enabled(bool enabled);
void agrypnia_engine_set_ac_grace(int seconds);
void agrypnia_engine_set_keep_network(bool keep_network);
void agrypnia_engine_refresh(void);

void agrypnia_query_snapshot(agrypnia_snapshot_t *out_snap);
agrypnia_check_result_t agrypnia_run_self_check(void);

int agrypnia_cli_status(void);
int agrypnia_cli_check(void);
int agrypnia_cli_daemon(const agrypnia_config_t *cfg);

#ifdef __cplusplus
}
#endif

#endif /* AGRYPNIA_CORE_H */
