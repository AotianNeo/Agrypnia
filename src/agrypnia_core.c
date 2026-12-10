/*
 * Agrypnia — Sovereign Closed-Lid & DarkWake Vigil Engine (Pure C11 Core)
 *
 * Copyright (c) 2026 AotianNeo. MIT License.
 */

#include "agrypnia_core.h"

#include <IOKit/IOKitLib.h>
#include <IOKit/IOMessage.h>
#include <IOKit/ps/IOPSKeys.h>
#include <IOKit/ps/IOPowerSources.h>
#include <IOKit/pwr_mgt/IOPM.h>

#include <errno.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define KEY_APPLIES_ON_LID_CLOSE      CFSTR("AppliesOnLidClose")
#define KEY_APPLE_CLAMSHELL_STATE     CFSTR("AppleClamshellState")
#define KEY_APPLE_CLAMSHELL_CAUSES    CFSTR("AppleClamshellCausesSleep")
#define KEY_SLEEP_DISABLED            CFSTR("SleepDisabled")
#define KEY_DESKTOP_MODE              CFSTR("DesktopMode")
#define KEY_SYSTEM_CAPABILITIES       CFSTR("System Capabilities")
#define KEY_EXTERNAL_CONNECTED        CFSTR("ExternalConnected")
#define KEY_ASSERT_PID                CFSTR("AssertPID")

#define TYPE_NETWORK_CLIENT_ACTIVE    CFSTR("NetworkClientActive")
#define ASSERTION_NAME_LID            CFSTR("Agrypnia: AC closed-lid vigil")
#define ASSERTION_NAME_NET            CFSTR("Agrypnia: AC wake network keep-alive")
#define ASSERTION_NAME_WAKE           CFSTR("Agrypnia: promote AC wake to FullWake")

#ifdef kIOMainPortDefault
#define AGRYPNIA_IO_PORT kIOMainPortDefault
#else
#define AGRYPNIA_IO_PORT MACH_PORT_NULL
#endif

/* Engine state (confined to main CFRunLoop thread) */
static agrypnia_config_t g_cfg;
static agrypnia_state_cb g_state_cb = NULL;
static agrypnia_log_cb g_log_cb = NULL;
static void *g_cb_ctx = NULL;

static bool g_running = false;
static bool g_initialized = false;

static io_service_t g_root_domain = IO_OBJECT_NULL;
static io_service_t g_battery_svc = IO_OBJECT_NULL;
static IONotificationPortRef g_notify_port = NULL;
static io_object_t g_root_notif = IO_OBJECT_NULL;
static io_object_t g_batt_notif = IO_OBJECT_NULL;
static CFRunLoopSourceRef g_ps_source = NULL;

static IOPMAssertionID g_assertion_id = kIOPMNullAssertionID;
static bool g_using_lid_entitlement = false;
static IOPMAssertionID g_network_assertion_id = kIOPMNullAssertionID;
static IOPMAssertionID g_wake_activity_id = kIOPMNullAssertionID;
static CFAbsoluteTime g_last_promote_ts = 0;
static CFRunLoopTimerRef g_promote_poll_timer = NULL;
static int g_promote_poll_ticks = 0;
static IOReturn g_last_error = kIOReturnSuccess;

static bool g_last_ac = false;
static bool g_last_lid_closed = false;
static bool g_last_dark_wake = false;

/* -------------------------------------------------------------------------- */
/* Logging                                                                    */
/* -------------------------------------------------------------------------- */

static void core_log(bool debug_only, const char *fmt, ...) {
    if (debug_only && !g_cfg.verbose) {
        return;
    }

    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    struct tm tm_now;
    localtime_r(&ts.tv_sec, &tm_now);

    char tbuf[32];
    strftime(tbuf, sizeof(tbuf), "%H:%M:%S", &tm_now);

    char full_tbuf[40];
    strftime(full_tbuf, sizeof(full_tbuf), "%Y-%m-%d %H:%M:%S", &tm_now);

    char msg[512];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(msg, sizeof(msg), fmt, ap);
    va_end(ap);

    if (!g_log_cb) {
        fprintf(stderr, "%s.%03ld [agrypnia] %s\n", full_tbuf, ts.tv_nsec / 1000000L, msg);
        fflush(stderr);
    }

    if (g_log_cb) {
        g_log_cb(tbuf, msg, g_cb_ctx);
    }
}

/* -------------------------------------------------------------------------- */
/* IOKit Hardware State Readers                                               */
/* -------------------------------------------------------------------------- */

static bool read_io_bool_prop(io_service_t svc, CFStringRef key, bool *out_val) {
    if (svc == IO_OBJECT_NULL) {
        return false;
    }
    CFTypeRef val = IORegistryEntryCreateCFProperty(svc, key, kCFAllocatorDefault, 0);
    if (!val) {
        return false;
    }
    bool ok = false;
    if (CFGetTypeID(val) == CFBooleanGetTypeID()) {
        *out_val = CFBooleanGetValue((CFBooleanRef)val);
        ok = true;
    }
    CFRelease(val);
    return ok;
}

static bool read_io_u32_prop(io_service_t svc, CFStringRef key, uint32_t *out_val) {
    if (svc == IO_OBJECT_NULL) {
        return false;
    }
    CFTypeRef val = IORegistryEntryCreateCFProperty(svc, key, kCFAllocatorDefault, 0);
    if (!val) {
        return false;
    }
    bool ok = false;
    if (CFGetTypeID(val) == CFNumberGetTypeID()) {
        int64_t tmp = 0;
        if (CFNumberGetValue((CFNumberRef)val, kCFNumberSInt64Type, &tmp)) {
            *out_val = (uint32_t)tmp;
            ok = true;
        }
    }
    CFRelease(val);
    return ok;
}

static bool open_iokit_services(void) {
    if (g_root_domain == IO_OBJECT_NULL) {
        g_root_domain = IOServiceGetMatchingService(
            AGRYPNIA_IO_PORT, IOServiceMatching("IOPMrootDomain"));
    }
    if (g_battery_svc == IO_OBJECT_NULL) {
        g_battery_svc = IOServiceGetMatchingService(
            AGRYPNIA_IO_PORT, IOServiceMatching("AppleSmartBattery"));
    }
    return g_root_domain != IO_OBJECT_NULL;
}

static bool is_lid_closed(void) {
    bool closed = false;
    if (read_io_bool_prop(g_root_domain, KEY_APPLE_CLAMSHELL_STATE, &closed)) {
        return closed;
    }
    return false;
}

static uint32_t read_system_capabilities(void) {
    uint32_t caps = kIOPMSystemCapabilityCPU | kIOPMSystemCapabilityGraphics;
    read_io_u32_prop(g_root_domain, KEY_SYSTEM_CAPABILITIES, &caps);
    return caps;
}

static bool is_dark_wake(uint32_t caps) {
    return (caps & kIOPMSystemCapabilityCPU) != 0 &&
           (caps & kIOPMSystemCapabilityGraphics) == 0;
}

static bool is_ac_attached_iops(void) {
    CFTypeRef info = IOPSCopyPowerSourcesInfo();
    if (!info) {
        return false;
    }
    CFStringRef type = IOPSGetProvidingPowerSourceType(info);
    bool on_ac = (type != NULL && CFEqual(type, CFSTR(kIOPMACPowerKey)));
    CFRelease(info);
    return on_ac;
}

static bool is_ac_attached(void) {
    bool ext = false;
    if (read_io_bool_prop(g_battery_svc, KEY_EXTERNAL_CONNECTED, &ext)) {
        return ext;
    }
    return is_ac_attached_iops();
}

static bool is_desktop_mode(void) {
    bool dm = false;
    if (read_io_bool_prop(g_root_domain, KEY_DESKTOP_MODE, &dm)) {
        return dm;
    }
    return false;
}

static bool find_external_lid_assertion(int *out_pid, char *out_name, size_t name_sz) {
    int self_pid = (int)getpid();
    bool found = false;

    CFDictionaryRef by_proc = NULL;
    if (IOPMCopyAssertionsByProcess(&by_proc) != kIOReturnSuccess || by_proc == NULL) {
        return false;
    }

    CFIndex n = CFDictionaryGetCount(by_proc);
    if (n > 0) {
        const void **vals = calloc((size_t)n, sizeof(void *));
        if (vals) {
            CFDictionaryGetKeysAndValues(by_proc, NULL, vals);
            for (CFIndex i = 0; i < n && !found; i++) {
                CFArrayRef arr = (CFArrayRef)vals[i];
                if (!arr || CFGetTypeID(arr) != CFArrayGetTypeID()) continue;
                CFIndex m = CFArrayGetCount(arr);
                for (CFIndex j = 0; j < m && !found; j++) {
                    CFDictionaryRef d = (CFDictionaryRef)CFArrayGetValueAtIndex(arr, j);
                    if (!d || CFGetTypeID(d) != CFDictionaryGetTypeID()) continue;
                    CFTypeRef aolc = CFDictionaryGetValue(d, KEY_APPLIES_ON_LID_CLOSE);
                    if (!aolc || CFGetTypeID(aolc) != CFBooleanGetTypeID() ||
                        !CFBooleanGetValue((CFBooleanRef)aolc)) {
                        continue;
                    }
                    int pid_v = -1;
                    CFNumberRef pid = CFDictionaryGetValue(d, KEY_ASSERT_PID);
                    if (pid && CFGetTypeID(pid) == CFNumberGetTypeID()) {
                        CFNumberGetValue(pid, kCFNumberIntType, &pid_v);
                    }
                    if (pid_v == self_pid) {
                        continue;
                    }
                    found = true;
                    if (out_pid) *out_pid = pid_v;
                    if (out_name && name_sz > 0) {
                        out_name[0] = '\0';
                        CFStringRef name = CFDictionaryGetValue(d, kIOPMAssertionNameKey);
                        if (name && CFGetTypeID(name) == CFStringGetTypeID()) {
                            CFStringGetCString(name, out_name, (CFIndex)name_sz, kCFStringEncodingUTF8);
                        }
                        if (out_name[0] == '\0') {
                            snprintf(out_name, name_sz, "external process");
                        }
                    }
                }
            }
            free(vals);
        }
    }
    CFRelease(by_proc);
    return found;
}

/* -------------------------------------------------------------------------- */
/* powerd Assertion Management (AppliesOnLidClose + DarkWake Network)         */
/* -------------------------------------------------------------------------- */

static IOReturn create_lid_assertion(IOPMAssertionID *out_id, bool *out_used_lid_prop) {
    CFMutableDictionaryRef props = CFDictionaryCreateMutable(
        kCFAllocatorDefault, 0,
        &kCFTypeDictionaryKeyCallBacks,
        &kCFTypeDictionaryValueCallBacks);
    if (!props) {
        return kIOReturnNoMemory;
    }

    CFDictionarySetValue(props, kIOPMAssertionTypeKey, kIOPMAssertionTypePreventSystemSleep);
    CFDictionarySetValue(props, kIOPMAssertionNameKey, ASSERTION_NAME_LID);
    CFDictionarySetValue(props, KEY_APPLIES_ON_LID_CLOSE, kCFBooleanTrue);

    IOPMAssertionID aid = kIOPMNullAssertionID;
    IOReturn ret = IOPMAssertionCreateWithProperties(props, &aid);
    CFRelease(props);

    if (ret == kIOReturnSuccess) {
        *out_id = aid;
        if (out_used_lid_prop) *out_used_lid_prop = true;
        return ret;
    }

    /* Graceful SIP-enabled fallback: hold standard PreventSystemSleep while
     * closed-lid CGVirtualDisplay drives native DesktopMode = 1 in GUI mode. */
    if (ret == kIOReturnNotPrivileged) {
        IOReturn fb = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventSystemSleep,
            kIOPMAssertionLevelOn,
            ASSERTION_NAME_LID,
            &aid);
        if (fb == kIOReturnSuccess) {
            *out_id = aid;
            if (out_used_lid_prop) *out_used_lid_prop = false;
            return fb;
        }
    }
    return ret;
}

static IOReturn create_network_assertion(IOPMAssertionID *out_id) {
    IOPMAssertionID aid = kIOPMNullAssertionID;
    IOReturn ret = IOPMAssertionCreateWithName(
        TYPE_NETWORK_CLIENT_ACTIVE, kIOPMAssertionLevelOn, ASSERTION_NAME_NET, &aid);
    if (ret == kIOReturnSuccess) {
        *out_id = aid;
    }
    return ret;
}

static bool verify_assertion_alive(IOPMAssertionID aid) {
    if (aid == kIOPMNullAssertionID) {
        return false;
    }
    int level = kIOPMAssertionLevelOn;
    CFNumberRef num = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &level);
    if (!num) {
        return true;
    }
    IOReturn ret = IOPMAssertionSetProperty(aid, kIOPMAssertionLevelKey, num);
    CFRelease(num);
    return ret == kIOReturnSuccess;
}

static void release_network_assertion(const char *reason) {
    if (g_network_assertion_id == kIOPMNullAssertionID) {
        return;
    }
    IOPMAssertionID old_id = g_network_assertion_id;
    IOReturn ret = IOPMAssertionRelease(old_id);
    g_network_assertion_id = kIOPMNullAssertionID;
    core_log(true, "Released NetworkClientActive #%u (ret=0x%x) [%s]", old_id, ret, reason);
}

static void ensure_network_assertion_held(const char *reason) {
    if (g_network_assertion_id != kIOPMNullAssertionID) {
        if (verify_assertion_alive(g_network_assertion_id)) {
            return;
        }
        g_network_assertion_id = kIOPMNullAssertionID;
    }

    IOPMAssertionID aid = kIOPMNullAssertionID;
    IOReturn ret = create_network_assertion(&aid);
    if (ret == kIOReturnSuccess) {
        g_network_assertion_id = aid;
        core_log(true, "NetworkClientActive #%u armed [%s]", aid, reason);
    } else {
        core_log(false, "NetworkClientActive failed: 0x%x", ret);
    }
}

static void ensure_assertions_held(const char *reason) {
    if (g_assertion_id != kIOPMNullAssertionID) {
        if (!verify_assertion_alive(g_assertion_id)) {
            core_log(false, "Assertion #%u invalidated (powerd restart?), re-acquiring", g_assertion_id);
            g_assertion_id = kIOPMNullAssertionID;
        }
    }

    if (g_assertion_id == kIOPMNullAssertionID) {
        IOPMAssertionID aid = kIOPMNullAssertionID;
        bool used_lid = false;
        IOReturn ret = create_lid_assertion(&aid, &used_lid);
        g_last_error = ret;
        if (ret == kIOReturnSuccess) {
            g_assertion_id = aid;
            g_using_lid_entitlement = used_lid;
            if (used_lid) {
                core_log(false, "Vigil armed · lid #%u [%s]", aid, reason);
            } else {
                core_log(false, "Vigil armed (SIP-safe) · #%u [%s]", aid, reason);
            }
        } else {
            core_log(false, "IOPMAssertionCreateWithProperties failed: 0x%x", ret);
            return;
        }
    }

    ensure_network_assertion_held(reason);
}

static void cancel_timer(CFRunLoopTimerRef *timer_ptr);
static void evaluate_policy(const char *trigger);

static void cancel_promote_poll_timer(void) {
    cancel_timer(&g_promote_poll_timer);
    g_promote_poll_ticks = 0;
}

static void on_promote_poll_tick(CFRunLoopTimerRef timer, void *info) {
    (void)timer;
    (void)info;
    g_promote_poll_ticks++;
    uint32_t caps = read_system_capabilities();
    bool dw = is_dark_wake(caps);
    bool ac = is_ac_attached();
    bool closed = is_lid_closed();

    if (!dw || !ac || !closed || g_promote_poll_ticks >= 16) {
        cancel_promote_poll_timer();
        evaluate_policy(dw ? "promote-timeout" : "fullwake-ready");
        return;
    }

    /* Re-issue UserActivity once DesktopMode=1 settles (~250ms after lid close
     * or USB-C_plug DarkWake) so powerd's canSustainFullWake() always passes. */
    if (g_promote_poll_ticks == 2 || g_promote_poll_ticks == 6) {
        IOReturn ret = IOPMAssertionDeclareUserActivity(
            ASSERTION_NAME_WAKE, kIOPMUserActiveLocal, &g_wake_activity_id);
        core_log(true, "Retry FullWake promotion tick=%d (id=%u ret=0x%x dm=%d)",
                 g_promote_poll_ticks, g_wake_activity_id, ret, is_desktop_mode());
    }
}

static void promote_darkwake_to_fullwake(const char *reason) {
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - g_last_promote_ts >= 1.5) {
        g_last_promote_ts = now;
        /* Runs AFTER AppliesOnLidClose / DesktopMode is armed so powerd's
         * canSustainFullWake() permits immediate DarkWake -> FullWake. */
        IOReturn ret = IOPMAssertionDeclareUserActivity(
            ASSERTION_NAME_WAKE, kIOPMUserActiveLocal, &g_wake_activity_id);
        core_log(false, "DarkWake on AC -> promoting FullWake (id=%u ret=0x%x) [%s]",
                 g_wake_activity_id, ret, reason);
    }

    if (g_promote_poll_timer == NULL) {
        g_promote_poll_ticks = 0;
        g_promote_poll_timer = CFRunLoopTimerCreate(
            kCFAllocatorDefault, now + 0.25, 0.25, 0, 0, on_promote_poll_tick, NULL);
        if (g_promote_poll_timer) {
            CFRunLoopAddTimer(CFRunLoopGetCurrent(), g_promote_poll_timer, kCFRunLoopDefaultMode);
        }
    }
}

static void release_all_assertions(const char *reason) {
    cancel_promote_poll_timer();
    if (g_wake_activity_id != kIOPMNullAssertionID) {
        IOPMAssertionRelease(g_wake_activity_id);
        g_wake_activity_id = kIOPMNullAssertionID;
    }
    release_network_assertion(reason);
    if (g_assertion_id == kIOPMNullAssertionID) {
        g_using_lid_entitlement = false;
        return;
    }
    IOPMAssertionID old_id = g_assertion_id;
    IOReturn ret = IOPMAssertionRelease(old_id);
    g_assertion_id = kIOPMNullAssertionID;
    g_using_lid_entitlement = false;
    core_log(false, "Vigil released — assertion #%u (ret=0x%x) [%s]", old_id, ret, reason);
}

/* -------------------------------------------------------------------------- */
/* Snapshot & Observer Notification                                           */
/* -------------------------------------------------------------------------- */

void agrypnia_query_snapshot(agrypnia_snapshot_t *out_snap) {
    if (!out_snap) return;
    memset(out_snap, 0, sizeof(*out_snap));

    open_iokit_services();

    out_snap->ac_attached = is_ac_attached();
    out_snap->ac_iops = is_ac_attached_iops();
    out_snap->lid_closed = is_lid_closed();
    out_snap->sys_caps = read_system_capabilities();
    out_snap->dark_wake = is_dark_wake(out_snap->sys_caps);
    out_snap->desktop_mode = is_desktop_mode();
    out_snap->causes_sleep = true;
    out_snap->sleep_disabled = false;

    read_io_bool_prop(g_root_domain, KEY_APPLE_CLAMSHELL_CAUSES, &out_snap->causes_sleep);
    read_io_bool_prop(g_root_domain, KEY_SLEEP_DISABLED, &out_snap->sleep_disabled);

    out_snap->holding_assertion = (g_assertion_id != kIOPMNullAssertionID);
    out_snap->using_lid_entitlement = g_using_lid_entitlement;
    out_snap->assertion_id = g_assertion_id;
    out_snap->holding_network = (g_network_assertion_id != kIOPMNullAssertionID);
    out_snap->network_assertion_id = g_network_assertion_id;
    out_snap->last_error = g_last_error;

    out_snap->external_assertion = find_external_lid_assertion(
        &out_snap->external_pid, out_snap->external_name, sizeof(out_snap->external_name));

    if (g_last_error == kIOReturnNotPrivileged) {
        out_snap->phase = AGRYPNIA_PHASE_ENTITLEMENT_ERROR;
    } else if (!g_cfg.enabled && g_running) {
        out_snap->phase = AGRYPNIA_PHASE_PAUSED;
    } else if (out_snap->holding_assertion) {
        if (out_snap->dark_wake) {
            out_snap->phase = AGRYPNIA_PHASE_VIGIL_DARKWAKE;
        } else if (out_snap->lid_closed) {
            out_snap->phase = AGRYPNIA_PHASE_VIGIL_CLOSED;
        } else {
            out_snap->phase = AGRYPNIA_PHASE_VIGIL_ARMED;
        }
    } else {
        out_snap->phase = AGRYPNIA_PHASE_STANDBY_BATTERY;
    }
}

static void notify_state_observer(void) {
    if (!g_state_cb) return;
    agrypnia_snapshot_t snap;
    agrypnia_query_snapshot(&snap);
    g_state_cb(&snap, g_cb_ctx);
}

static void cancel_timer(CFRunLoopTimerRef *timer_ptr) {
    if (*timer_ptr != NULL) {
        CFRunLoopTimerInvalidate(*timer_ptr);
        CFRelease(*timer_ptr);
        *timer_ptr = NULL;
    }
}

/* -------------------------------------------------------------------------- */
/* Event-Driven Policy Engine                                                 */
/* -------------------------------------------------------------------------- */

static void evaluate_policy(const char *trigger) {
    bool ac = is_ac_attached();
    bool closed = is_lid_closed();
    uint32_t caps = read_system_capabilities();
    bool dw = is_dark_wake(caps);

    bool state_changed = (!g_initialized ||
                          ac != g_last_ac ||
                          closed != g_last_lid_closed ||
                          dw != g_last_dark_wake);

    core_log(!state_changed, "Event[%s]: ac=%d lid=%s mode=%s",
             trigger, ac, closed ? "closed" : "open", dw ? "DarkWake" : "FullWake");

    if (!g_cfg.enabled) {
        release_all_assertions("paused");
        g_last_ac = ac;
        g_last_lid_closed = closed;
        g_last_dark_wake = dw;
        g_initialized = true;
        notify_state_observer();
        return;
    }

    if (ac) {
        ensure_assertions_held(trigger);
        if (closed && dw && g_assertion_id != kIOPMNullAssertionID) {
            promote_darkwake_to_fullwake(trigger);
        } else {
            cancel_promote_poll_timer();
        }
    } else {
        cancel_promote_poll_timer();
        release_all_assertions(closed ? "battery-lid-closed" : "battery-lid-open");
    }

    g_last_ac = ac;
    g_last_lid_closed = closed;
    g_last_dark_wake = dw;
    g_initialized = true;
    notify_state_observer();
}

/* -------------------------------------------------------------------------- */
/* IOKit & Signal Callbacks                                                   */
/* -------------------------------------------------------------------------- */

static void on_power_source_change(void *ctx) {
    (void)ctx;
    evaluate_policy("power-source");
}

static void on_root_domain_interest(void *refcon, io_service_t service,
                                    uint32_t msg_type, void *msg_arg) {
    (void)refcon;
    (void)service;
    (void)msg_arg;

    if (msg_type == kIOPMMessageClamshellStateChange) {
        evaluate_policy("clamshell");
    } else if (msg_type == kIOMessageSystemWillPowerOn) {
        /* Catch SMC USB-C_plug DarkWake at the earliest millisecond */
        evaluate_policy("will-wake");
    } else if (msg_type == kIOMessageSystemHasPoweredOn) {
        evaluate_policy("has-woken");
#ifdef kIOMessageSystemCapabilityChange
    } else if (msg_type == kIOMessageSystemCapabilityChange) {
        /* Catch DarkWake <-> FullWake transitions (e.g. remote desktop connect) */
        evaluate_policy("cap-change");
#endif
    }
}

static void on_battery_interest(void *refcon, io_service_t service,
                                uint32_t msg_type, void *msg_arg) {
    (void)refcon;
    (void)service;
    (void)msg_type;
    (void)msg_arg;

    bool ac = is_ac_attached();
    if (!g_initialized || ac != g_last_ac) {
        evaluate_policy("battery-interest");
    }
}

/* -------------------------------------------------------------------------- */
/* Public Engine API                                                          */
/* -------------------------------------------------------------------------- */

agrypnia_config_t agrypnia_default_config(void) {
    agrypnia_config_t c;
    c.enabled = true;
    c.verbose = false;
    return c;
}

bool agrypnia_engine_start(const agrypnia_config_t *cfg,
                           agrypnia_state_cb state_cb,
                           agrypnia_log_cb log_cb,
                           void *ctx) {
    if (g_running) {
        return true;
    }

    g_cfg = cfg ? *cfg : agrypnia_default_config();
    g_state_cb = state_cb;
    g_log_cb = log_cb;
    g_cb_ctx = ctx;
    g_last_error = kIOReturnSuccess;
    g_initialized = false;

    if (!open_iokit_services()) {
        core_log(false, "FATAL: cannot open IOPMrootDomain");
        return false;
    }

    bool legacy_disabled = false;
    if (read_io_bool_prop(g_root_domain, KEY_SLEEP_DISABLED, &legacy_disabled) && legacy_disabled) {
        core_log(false, "WARNING: Global SleepDisabled=Yes is active; run 'sudo pmset -a disablesleep 0'");
    }

    g_ps_source = IOPSNotificationCreateRunLoopSource(on_power_source_change, NULL);
    if (g_ps_source) {
        CFRunLoopAddSource(CFRunLoopGetCurrent(), g_ps_source, kCFRunLoopDefaultMode);
    }

    g_notify_port = IONotificationPortCreate(AGRYPNIA_IO_PORT);
    if (g_notify_port) {
        CFRunLoopSourceRef io_src = IONotificationPortGetRunLoopSource(g_notify_port);
        CFRunLoopAddSource(CFRunLoopGetCurrent(), io_src, kCFRunLoopDefaultMode);

        IOServiceAddInterestNotification(
            g_notify_port, g_root_domain, kIOGeneralInterest,
            on_root_domain_interest, NULL, &g_root_notif);

        if (g_battery_svc != IO_OBJECT_NULL) {
            IOServiceAddInterestNotification(
                g_notify_port, g_battery_svc, kIOGeneralInterest,
                on_battery_interest, NULL, &g_batt_notif);
        }
    }

    g_running = true;
    core_log(false, "Engine v%s online · app-managed vigil", AGRYPNIA_VERSION);

    evaluate_policy("startup");
    return true;
}

void agrypnia_engine_stop(void) {
    if (!g_running) {
        return;
    }
    g_running = false;

    release_all_assertions("shutdown");

    if (g_ps_source) {
        CFRunLoopRemoveSource(CFRunLoopGetCurrent(), g_ps_source, kCFRunLoopDefaultMode);
        CFRelease(g_ps_source);
        g_ps_source = NULL;
    }
    if (g_root_notif != IO_OBJECT_NULL) {
        IOObjectRelease(g_root_notif);
        g_root_notif = IO_OBJECT_NULL;
    }
    if (g_batt_notif != IO_OBJECT_NULL) {
        IOObjectRelease(g_batt_notif);
        g_batt_notif = IO_OBJECT_NULL;
    }
    if (g_notify_port) {
        IONotificationPortDestroy(g_notify_port);
        g_notify_port = NULL;
    }
}

void agrypnia_engine_set_enabled(bool enabled) {
    if (g_cfg.enabled == enabled) return;
    g_cfg.enabled = enabled;
    g_last_error = kIOReturnSuccess;
    evaluate_policy(enabled ? "ui-resume" : "ui-pause");
}

void agrypnia_engine_refresh(void) {
    if (g_running) {
        evaluate_policy("refresh");
    } else {
        notify_state_observer();
    }
}

agrypnia_check_result_t agrypnia_run_self_check(void) {
    agrypnia_check_result_t res;
    memset(&res, 0, sizeof(res));

    IOPMAssertionID aid = kIOPMNullAssertionID;
    bool used_lid = false;
    res.powerd_ret = create_lid_assertion(&aid, &used_lid);
    res.powerd_ok = (res.powerd_ret == kIOReturnSuccess && used_lid);
    res.test_assertion_id = aid;
    if (res.powerd_ret == kIOReturnSuccess) {
        IOPMAssertionRelease(aid);
    }

    IOPMAssertionID nid = kIOPMNullAssertionID;
    res.network_ret = create_network_assertion(&nid);
    res.network_ok = (res.network_ret == kIOReturnSuccess);
    if (res.network_ok) {
        IOPMAssertionRelease(nid);
    }

    if (open_iokit_services()) {
        bool sd = false;
        if (read_io_bool_prop(g_root_domain, KEY_SLEEP_DISABLED, &sd) && sd) {
            res.sleep_disabled_warn = true;
        }
    }
    return res;
}

/* -------------------------------------------------------------------------- */
/* Headless CLI Commands                                                      */
/* -------------------------------------------------------------------------- */

int agrypnia_cli_status(void) {
    agrypnia_snapshot_t s;
    agrypnia_query_snapshot(&s);

    printf("Agrypnia %s — live power, clamshell & DarkWake telemetry\n", AGRYPNIA_VERSION);
    printf("  AC Attached (ExternalConnected): %s\n", s.ac_attached ? "Yes" : "No");
    printf("  AC Power Source (IOPS)         : %s\n", s.ac_iops ? "AC Power" : "Battery Power");
    printf("  Lid State (AppleClamshellState): %s\n", s.lid_closed ? "Closed" : "Open");
    printf("  Wake Mode (System Capabilities): %s (0x%x)\n",
           s.dark_wake ? "DarkWake (display off)" : "FullWake", s.sys_caps);
    printf("  AppleClamshellCausesSleep      : %s\n", s.causes_sleep ? "Yes" : "No");
    printf("  Global SleepDisabled           : %s%s\n",
           s.sleep_disabled ? "Yes" : "No",
           s.sleep_disabled ? "  <-- WARNING: legacy pmset disablesleep 1 is active!" : " (clean)");
    printf("  Kernel DesktopMode             : %s\n", s.desktop_mode ? "Yes" : "No");
    if (s.external_assertion) {
        printf("  Active AppliesOnLidClose       : pid=%d \"%s\"\n",
               s.external_pid, s.external_name);
    } else if (s.holding_assertion) {
        printf("  Active AppliesOnLidClose       : pid=%d id=%u (self)\n",
               (int)getpid(), s.assertion_id);
    } else {
        printf("  Active AppliesOnLidClose       : none\n");
    }
    return 0;
}

int agrypnia_cli_check(void) {
    printf("Agrypnia %s — self-check\n", AGRYPNIA_VERSION);
    agrypnia_check_result_t r = agrypnia_run_self_check();
    if (r.powerd_ok) {
        printf("  [OK]   powerd accepted PreventSystemSleep + AppliesOnLidClose=1 (id=%u)\n",
               r.test_assertion_id);
    } else if (r.powerd_ret == kIOReturnSuccess) {
        printf("  [OK]   SIP-enabled mode: standard PreventSystemSleep active (id=%u)\n",
               r.test_assertion_id);
        printf("  [INFO] Closed-lid DesktopMode works in GUI app; disable SIP only for pre-login --daemon\n");
    } else {
        fprintf(stderr, "  [FAIL] IOPMAssertionCreateWithProperties failed: 0x%x\n", r.powerd_ret);
        return 1;
    }

    printf("  [%s]   AC wake NetworkClientActive assertion (ret=0x%x)\n",
           r.network_ok ? "OK" : "WARN", r.network_ret);
    if (r.sleep_disabled_warn) {
        printf("  [WARN] Global SleepDisabled is Yes; run 'sudo pmset -a disablesleep 0'\n");
    } else {
        printf("  [OK]   Global SleepDisabled is No (native sleep intact)\n");
    }
    return 0;
}
