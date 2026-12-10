<p align="center">
  <img src="assets/icon.png" width="128" height="128" alt="Agrypnia Icon" />
</p>

<h1 align="center">Agrypnia</h1>

<p align="center">
  <strong>Sovereign Closed-Lid Vigil Engine for macOS &amp; Apple Silicon</strong><br />
  Pure-C11 kernel-event core &middot; Native adaptive Light/Dark AppKit HUD &middot; Zero polling &middot; Zero <code>pmset disablesleep</code> hacks
</p>

<p align="center">
  <a href="https://github.com/AotianNeo/Agrypnia/releases/latest"><img src="https://img.shields.io/github/v/release/AotianNeo/Agrypnia?style=flat-square&color=2dd4bf" alt="Release" /></a>
  <img src="https://img.shields.io/badge/platform-macOS%2013%2B%20(arm64%20%7C%20x86__64)-0f172a?style=flat-square" alt="Platform" />
  <img src="https://img.shields.io/badge/core-Pure%20C11%20%2B%20AppKit-38bdf8?style=flat-square" alt="Core" />
  <img src="https://img.shields.io/badge/idle%20CPU-0.0%25-22c55e?style=flat-square" alt="Idle CPU" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-64748b?style=flat-square" alt="License" /></a>
</p>

---

> ***Agrypnia*** (*Greek ἀγρυπνία* — intentional, lucid wakefulness through darkness): keep your MacBook's silicon awake beneath a closed lid on AC power, sleep natively on battery, and preserve manual &amp; idle sleep untouched.

<p align="center">
  <img src="assets/preview-light.png" width="340" alt="Agrypnia Light Appearance" />
  &nbsp;&nbsp;
  <img src="assets/preview-dark.png" width="340" alt="Agrypnia Dark Appearance" />
</p>

---

## Why Agrypnia Exists

Every conventional workaround for keeping a MacBook awake with the lid closed on AC power breaks macOS power management in a different way:

| Mechanism | Global `SleepDisabled` | Idle CPU | Sync with `powerd` | Crash / `SIGKILL` Safety | Closed-Lid Unplug Sleep |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **`Agrypnia` (Native `AppliesOnLidClose`)** | **Always `0`** | **0.0%** | **Managed by `powerd`** | **Auto-reclaimed in ms** | **Native XNU kernel replay** |
| `pmset -a disablesleep 1/0` scripts | Locked to `1` (kills manual sleep) | Polling loop | Bruteforce global override | Permanently stuck disabled | Requires manual `pmset sleepnow` |
| Direct `RootDomainUserClient` selector `12` | `0` | Varies | Overwritten by `powerd` on re-eval | Mask leaked on crash | Native XNU replay |
| Virtual Dummy Display | `0` | Extra GPU compositing | Native | Cleans up on quit | Native (breaks window/cursor layout) |

---

## First-Principles Internals (`powerd` + XNU)

Disassembling macOS `/System/Library/CoreServices/powerd.bundle/powerd` alongside Apple's open-source XNU (`iokit/Kernel/IOPMrootDomain.cpp` &amp; `RootDomainUserClient.cpp`) exposes the exact gate Apple's own daemons use:

### 1. XNU Kernel Clamshell Gate (`IOPMrootDomain.cpp`)

```cpp
bool IOPMrootDomain::shouldSleepOnClamshellClosed(void) {
    if (!clamshellExists) return false;
    return !clamshellDisabled && !(desktopMode && acAdaptorConnected) && !clamshellSleepDisableMask;
}
```

Global `SleepDisabled` is a blunt hammer. XNU maintains a dedicated bitmask (`clamshellSleepDisableMask`, toggled via `RootDomainUserClient` selector `12` / `kPMSetClamshellSleepState`). Better still, `IOPMrootDomain::setClamShellSleepDisable()` automatically replays lid evaluation the moment the mask returns to zero while closed:

```cpp
if (clamshellExists && clamshellClosed &&
    (clamshellSleepDisableMask != oldMask) &&
    (clamshellSleepDisableMask == 0)) {
    handlePowerNotification(kLocalEvalClamshellCommand);
}
```

Releasing the mask while closed on battery puts the Mac to sleep **natively inside the kernel** — no `pmset sleepnow` workaround required.

### 2. `powerd`'s Private Front Door (`AppliesOnLidClose`)

Inside `powerd`'s `EvaluateClamshell` routine:

- `powerd` asserts `kPMSetClamshellSleepState(1)` whenever either `DesktopMode && AC` holds **or** any active assertion in slot `7` (`PreventSystemSleep`), slot `9` (`UserIsActive`), or slot `14` (`DisplayWake`) carries flag bit `3` (`0x08`).
- Bit `0x08` is set by passing `AppliesOnLidClose = kCFBooleanTrue` in `IOPMAssertionCreateWithProperties`.
- `powerd` gates `AppliesOnLidClose` with a single entitlement check via `SecTaskCopyValueForEntitlement`:
  ```text
  com.apple.private.iokit.assertonlidclose
  ```
- Without this entitlement, `powerd` returns `kIOReturnNotPrivileged (0xe00002c1)`. With SIP &amp; AMFI disabled, signing `Agrypnia.app` with `com.apple.private.iokit.assertonlidclose` lets **`powerd` itself own the kernel clamshell mask**:
  - `SleepDisabled` stays `0` at all times — Apple Menu Sleep, power-button sleep, and `displaysleep` remain 100% native.
  - Zero state fights with `powerd` across wakes, wakes-from-darkwake, or display hot-plugs.
  - If `Agrypnia` exits or is `SIGKILL`'d, Mach port death triggers immediate kernel-side assertion reclamation.

### 3. Native Internal Display Sleep (Zero Subprocess / Zero Brightness Hack)

Disassembling `/usr/bin/pmset` reveals that `pmset displaysleepnow` on modern macOS calls a single private `SkyLight.framework` symbol:

```c
int32_t SLSDisplayManagerRequestDisplaysIdle(void);
```

gated by `com.apple.private.SkyLight.displaycontrol`. On lid close over AC, `Agrypnia` waits for display topology to settle (`--display-settle`, default `3s`), checks both `IOPMrootDomain::DesktopMode` and `CGGetOnlineDisplayList` / `CGDisplayIsBuiltin` in microseconds (never touching external monitors), and invokes `SLSDisplayManagerRequestDisplaysIdle()` directly via `dlopen`/`dlsym` (with automatic `IODisplayWrangler` `IORequestIdle` fallback). Brightness is never mutated.

---

## Architecture &amp; Features

- **Unified Universal Binary (`arm64` + `x86_64`)**: One ~150 KB binary inside `Agrypnia.app` powers both the AppKit menu-bar HUD and the pure headless C11 CLI/daemon (`NSApplication` is never initialized in `--daemon` / `--status` / `--check` modes).
- **0.0% Idle CPU**: Pure `CFRunLoop` event dispatch via `IOPSNotificationCreateRunLoopSource`, `IOServiceAddInterestNotification` on `IOPMrootDomain` and `AppleSmartBattery`, one-shot `CFRunLoopTimer`s, and an async-signal-safe self-pipe.
- **AlDente &amp; Charge-Limiter Safe**: Reads `AppleSmartBattery::ExternalConnected` directly so paused charging at a charge ceiling is never misclassified as unplugged battery power.
- **USB-C PD Renegotiation Debounce**: Configurable one-shot grace timer (`0s` / `5s` / `10s` / `20s`) absorbs transient USB-C power-role drops while closed, with live countdown in both the menu bar and HUD ring.
- **Seamless GUI + LaunchDaemon Coexistence**: Run `Agrypnia.app` standalone with zero `sudo`, or pair it with the optional pre-login root `LaunchDaemon` — the GUI automatically detects external daemon ownership without double-holding assertions.

---

## Prerequisites

Because macOS restricts private `com.apple.private.iokit.*` entitlements to Apple-signed binaries by default, `Agrypnia` requires:

1. **SIP disabled** (`csrutil status` &rarr; `System Integrity Protection status: disabled.`)
2. **Custom entitlement acceptance** (e.g., `amfi_get_out_of_my_way=1` in NVRAM `boot-args`)

---

## Installation

### Option 1: Homebrew Cask (Recommended)

```zsh
brew install --cask aotianneo/tap/agrypnia
```

This installs `/Applications/Agrypnia.app`, removes quarantine attributes, and links the `agrypnia` CLI onto your `PATH`.

Verify the `powerd` entitlement handshake immediately:

```zsh
agrypnia --check
agrypnia --status
```

### Option 2: Build &amp; Install from Source

Requires Xcode Command Line Tools (`clang`, `codesign`, `make`, `iconutil`).

```zsh
git clone https://github.com/AotianNeo/Agrypnia.git
cd Agrypnia

# Compile Universal binary (arm64 + x86_64), generate .icns, ad-hoc sign with entitlements
make app

# Verify powerd entitlement & SkyLight symbol
make check

# Install standalone AppKit app to /Applications/Agrypnia.app (no sudo required)
./install.sh --app
```

### Option 3: Pre-Login Headless System LaunchDaemon (Optional)

If you want closed-lid vigil active even before macOS login (e.g. headless SSH reboot recovery):

```zsh
sudo ./install.sh --daemon
```

This installs `/Applications/Agrypnia.app`, registers `/Library/LaunchDaemons/com.aotianneo.agrypnia.plist`, retires legacy `pmset disablesleep` daemons if present, and resets `pmset -a disablesleep 0`.

---

## CLI Reference

```text
agrypnia [gui options]          Launch AppKit menu-bar control surface
agrypnia --daemon [options]     Run headless pure-C daemon (LaunchDaemon)
agrypnia --status               Live power, lid, display & assertion telemetry
agrypnia --check                One-shot powerd entitlement & SkyLight self-check

Options:
  --show                        Open frosted HUD panel immediately on launch
  --ac-grace <sec>              USB-C PD debounce on AC loss while closed (default: 10)
  --display-settle <sec>        Settle delay before sleeping internal panel (default: 3)
  --no-display-sleep            Do not request internal display idle on lid close
  --log <path>                  Append headless daemon logs to file
  --verbose                     Log all IOKit/IOPS notifications
```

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
