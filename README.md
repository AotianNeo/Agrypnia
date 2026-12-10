<p align="center">
  <img src="assets/icon.png" width="128" height="128" alt="Agrypnia Icon" />
</p>

<h1 align="center">Agrypnia</h1>

<p align="center">
  <strong>Sovereign Closed-Lid, DarkWake &amp; Remote-Safe Vigil Engine for macOS</strong><br />
  Pure-C11 kernel-event core &middot; Native adaptive Light/Dark AppKit HUD &middot; On-demand closed-lid virtual display &middot; Zero <code>pmset disablesleep</code> hacks
</p>

<p align="center">
  <a href="https://github.com/AotianNeo/Agrypnia/releases/latest"><img src="https://img.shields.io/github/v/release/AotianNeo/Agrypnia?style=flat-square&color=2dd4bf" alt="Release" /></a>
  <img src="https://img.shields.io/badge/platform-macOS%2013%2B%20(arm64%20%7C%20x86__64)-0f172a?style=flat-square" alt="Platform" />
  <img src="https://img.shields.io/badge/core-Pure%20C11%20%2B%20AppKit-38bdf8?style=flat-square" alt="Core" />
  <img src="https://img.shields.io/badge/idle%20CPU-0.0%25-22c55e?style=flat-square" alt="Idle CPU" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-64748b?style=flat-square" alt="License" /></a>
</p>

---

> ***Agrypnia*** (*Greek ἀγρυπνία* — intentional, lucid wakefulness through darkness): keep your MacBook's silicon awake beneath a closed lid on AC power, wake cleanly into DarkWake on AC plug with the panel off, isolate Remote Desktop onto an on-demand HiDPI virtual display so the closed screen never lights up, and sleep natively on battery.

<p align="center">
  <img src="assets/preview-light.png" width="340" alt="Agrypnia Light Appearance" />
  &nbsp;&nbsp;
  <img src="assets/preview-dark.png" width="340" alt="Agrypnia Dark Appearance" />
</p>

---

## Why Agrypnia Exists

Every conventional workaround for keeping a MacBook awake with the lid closed on AC power breaks macOS power management or display isolation in a different way:

| Mechanism | Global `SleepDisabled` | DarkWake AC-Plug Wake | Remote Desktop Keeps Closed Panel OFF | Crash / `SIGKILL` Safety | Closed-Lid Unplug Sleep |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **`Agrypnia` (`AppliesOnLidClose` + On-Demand Virtual Display)** | **Always `0`** | **Yes (`NetAcc`, panel OFF)** | **Yes (on-demand HiDPI virtual display)** | **Auto-reclaimed in ms** | **Native XNU kernel replay** |
| `pmset -a disablesleep 1/0` scripts | Locked to `1` (kills manual sleep) | No | No (HID lights closed panel) | Permanently stuck disabled | Requires manual `pmset sleepnow` |
| Always-on dummy display utilities | `0` | N/A | Leaves phantom display when lid is open | Session config persists | Native |
| Direct `RootDomainUserClient` selector `12` | `0` | Overwritten by `powerd` | No | Mask leaked on crash | Native XNU replay |

---

## First-Principles Internals (`powerd` + XNU + CoreGraphics)

### 1. Native Clamshell Gate (`IOPMrootDomain` + `powerd`)

Disassembling macOS `/System/Library/CoreServices/powerd.bundle/powerd` alongside Apple's XNU (`iokit/Kernel/IOPMrootDomain.cpp`) exposes the exact native gate Apple's own services use:

```cpp
bool IOPMrootDomain::shouldSleepOnClamshellClosed(void) {
    if (!clamshellExists) return false;
    return !clamshellDisabled && !(desktopMode && acAdaptorConnected) && !clamshellSleepDisableMask;
}
```

- `powerd`'s `EvaluateClamshell` toggles XNU's `clamshellSleepDisableMask` whenever any active `PreventSystemSleep`, `UserIsActive`, or `DisplayWake` assertion carries `AppliesOnLidClose = kCFBooleanTrue` (gated by a single private entitlement: `com.apple.private.iokit.assertonlidclose`).
- Global `SleepDisabled` stays `0` at all times — Apple Menu Sleep, power-button sleep, and idle sleep remain 100% native.
- When AC is removed while closed, releasing the assertion drops `clamshellSleepDisableMask` back to `0`, causing XNU `setClamShellSleepDisable()` to replay `kLocalEvalClamshellCommand` and sleep natively in-kernel.
- If `Agrypnia` exits or is `SIGKILL`'d, Mach port death immediately reclaims the assertion.

### 2. Headless DarkWake on AC Plug (Screen Hardware OFF)

When a sleeping, closed MacBook is plugged into AC power, SMC triggers a `USB-C_plug` **DarkWake** (`kIOPMSystemCapabilityCPU = 1`, `kIOPMSystemCapabilityGraphics = 0`):

- `Agrypnia` intercepts `kIOMessageSystemWillPowerOn`, `kIOMessageSystemHasPoweredOn`, and `kIOMessageSystemCapabilityChange` immediately (with `NSAppSleepDisabled = YES` and `NSActivityLatencyCritical`).
- Holding `PreventSystemSleep` (`kIOPMDriverAssertionCPUBit`) + `NetworkClientActive` (`NetAcc`) keeps CPU, Wi-Fi/Ethernet, SSH, and background daemons online **without promoting DarkWake to FullWake** — the built-in display hardware stays completely OFF.
- On-demand virtual displays are **never** touched during DarkWake.

### 3. On-Demand Closed-Lid Virtual Display (Remote Desktop Safe)

With `AppliesOnLidClose` alone, macOS natively powers down the built-in panel on lid close — **until** a Remote Desktop client (UU Remote, VNC, macOS Screen Sharing, RustDesk, Parsec) connects and injects HID input, which wakes the closed internal panel when no other display exists.

`Agrypnia.app` solves this with zero phantom screens during normal open-lid use:

- **Created strictly on demand**: spins up a native `CGVirtualDisplay` (HiDPI 2x matching your built-in display's logical geometry + standard 16:10 / 16:9 modes) **only** when the lid is closed on AC in FullWake and no physical external monitor is connected.
- **Apple Silicon panel disconnect**: pairs the virtual display with session-scoped (`kCGConfigureForSession`) `CGSConfigureDisplayEnabled(config, builtinID, false)` so the built-in panel is hardware-slept and removed from the display layout — Remote Desktop renders smoothly on the virtual display while the closed screen stays physically dark.
- **Zero-flicker restoration**: on lid open, re-enables the built-in panel first, waits ~350ms for windows to glide back smoothly, then destroys the virtual display. Also tears down synchronously on `NSWorkspaceWillSleepNotification`, AC unplug, physical monitor hot-plug, toggle-off, Quit, or `SIGTERM`/`SIGINT`.
- **Emergency Built-in Display Recovery (`⌃⌥⌘R`)**: registered globally via Carbon `RegisterEventHotKey` (**zero Accessibility permission required**). Pressing **`⌃⌥⌘R`** anywhere (or clicking the `⌃⌥⌘R` keycap pill, or running `agrypnia --restore-display` over SSH) scans `CGSGetDisplayList` including offline slots, force-enables every built-in display, runs `SLSDetectDisplays`, declares user activity to wake the backlight, and plays an audio beep confirmation.

---

## Architecture &amp; Features

- **Unified Universal Binary (`arm64` + `x86_64`)**: One compact binary inside `Agrypnia.app` powers both the adaptive Light/Dark AppKit menu-bar HUD and the pure headless C11 daemon/CLI (`NSApplication` is never initialized in `--daemon` / `--status` / `--check` / `--restore-display` modes).
- **Single Private Entitlement**: Requires only `com.apple.private.iokit.assertonlidclose`.
- **0.0% Idle CPU**: Pure `CFRunLoop` event dispatch via `IOPSNotificationCreateRunLoopSource`, `IOServiceAddInterestNotification` (`IOPMrootDomain` &amp; `AppleSmartBattery`), and async-signal-safe shutdown.
- **AlDente &amp; Charge-Limiter Safe**: Reads `AppleSmartBattery::ExternalConnected` directly so paused charging at a charge cap never false-triggers battery sleep.
- **Optional GaN PD Debounce**: Default `Off` (`0s`) for instant native sleep on unplug; optional `5s` / `10s` toggle for multi-port GaN chargers that drop VBUS during port renegotiation.
- **Seamless GUI + LaunchDaemon Coexistence**: Run `Agrypnia.app` standalone without `sudo`, or pair it with the optional pre-login root `LaunchDaemon` — `Agrypnia.app` defers the `powerd` assertion to the daemon while continuing to manage the on-demand virtual display in your logged-in session.

---

## Prerequisites

Because macOS restricts `com.apple.private.iokit.assertonlidclose` to Apple-signed binaries by default, `Agrypnia` requires:

1. **SIP disabled** (`csrutil status` &rarr; `System Integrity Protection status: disabled.`)
2. **Custom entitlement acceptance** (e.g., `amfi_get_out_of_my_way=1` in NVRAM `boot-args`)

---

## Installation

### Option 1: Homebrew Cask (Recommended)

```zsh
brew install --cask aotianneo/tap/agrypnia
```

This installs `/Applications/Agrypnia.app`, removes quarantine attributes, and links the `agrypnia` CLI onto your `PATH`.

Verify all subsystems immediately:

```zsh
agrypnia --check
agrypnia --status
```

### Option 2: Build &amp; Install from Source

Requires Xcode Command Line Tools (`clang`, `codesign`, `make`, `iconutil`).

```zsh
git clone https://github.com/AotianNeo/Agrypnia.git
cd Agrypnia

# Compile Universal binary (arm64 + x86_64), generate .icns, ad-hoc sign with entitlement
make app

# Verify powerd entitlement, DarkWake NetworkClientActive & CGVirtualDisplay readiness
make check

# Install standalone AppKit app to /Applications/Agrypnia.app (no sudo required)
./install.sh --app
```

### Option 3: Pre-Login Headless System LaunchDaemon (Optional)

If you want closed-lid vigil &amp; DarkWake AC-plug wake active even before macOS login (e.g. headless SSH recovery after reboot):

```zsh
sudo ./install.sh --daemon
```

This installs `/Applications/Agrypnia.app`, registers `/Library/LaunchDaemons/com.aotianneo.agrypnia.plist`, retires legacy `pmset disablesleep` daemons if present, and resets `pmset -a disablesleep 0`.

---

## CLI &amp; Emergency Recovery Reference

```text
agrypnia [gui options]          Launch adaptive AppKit menu-bar control surface
agrypnia --daemon [options]     Run headless pure-C daemon (LaunchDaemon)
agrypnia --status               Live power, lid, DarkWake & assertion telemetry
agrypnia --check                Self-check powerd entitlement, NetAcc & virtual display
agrypnia --restore-display      Emergency restore of built-in display & backlight wake

Options:
  --show                        Open frosted HUD panel immediately on launch
  --ac-grace <sec>              Optional GaN PD debounce on AC drop while closed (default: 0)
  --no-network                  Do not hold NetworkClientActive during DarkWake
  --log <path>                  Append headless daemon logs to file
  --verbose                     Log all IOKit/IOPS notifications
```

Global emergency hotkey while `Agrypnia.app` is running: **`⌃⌥⌘R`** (`Control + Option + Command + R`).

## Uninstall

```zsh
# If installed via Homebrew Cask
brew uninstall --cask --zap agrypnia

# If installed via install.sh
./uninstall.sh         # or: sudo ./uninstall.sh (if LaunchDaemon was installed)
```

---

## License

[MIT](LICENSE) &copy; 2026 AotianNeo
