<p align="center">
  <img src="assets/icon.png" width="128" height="128" alt="Agrypnia Icon" />
</p>

<h1 align="center">Agrypnia</h1>

<p align="center">
  <strong>Sovereign Closed-Lid &amp; Remote-Safe Vigil App for macOS</strong><br />
  100% app-managed &middot; Pure-C11 kernel-event core &middot; Adaptive Light/Dark AppKit HUD &middot; On-demand closed-lid virtual display &middot; Zero detached daemons &middot; Zero <code>pmset disablesleep</code> hacks
</p>

<p align="center">
  <a href="https://github.com/AotianNeo/Agrypnia/releases/latest"><img src="https://img.shields.io/github/v/release/AotianNeo/Agrypnia?style=flat-square&color=2dd4bf" alt="Release" /></a>
  <img src="https://img.shields.io/badge/platform-macOS%2013%2B%20(arm64%20%7C%20x86__64)-0f172a?style=flat-square" alt="Platform" />
  <img src="https://img.shields.io/badge/core-Pure%20C11%20%2B%20AppKit-38bdf8?style=flat-square" alt="Core" />
  <img src="https://img.shields.io/badge/idle%20CPU-0.0%25-22c55e?style=flat-square" alt="Idle CPU" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-64748b?style=flat-square" alt="License" /></a>
</p>

---

> ***Agrypnia*** (*Greek ἀγρυπνία* — intentional, lucid wakefulness through darkness): one self-contained macOS menu-bar app that keeps your MacBook awake beneath a closed lid on AC power, isolates Remote Desktop onto an on-demand HiDPI virtual display while keeping the physical panel off, sleeps cleanly on battery with zero power drain, and wakes straight back into FullWake when AC returns.

<p align="center">
  <img src="assets/preview-light.png" width="340" alt="Agrypnia Light Appearance" />
  &nbsp;&nbsp;
  <img src="assets/preview-dark.png" width="340" alt="Agrypnia Dark Appearance" />
</p>

---

## Single-Mode Behavior

No cryptic toggles, no detached root daemons, no `sudo` required. Toggle `Agrypnia` off or quit the app and every power assertion and virtual display is released immediately.

| State Transition | What Agrypnia Does |
| :--- | :--- |
| **Lid Closed + AC Attached** | Spins up an on-demand HiDPI `CGVirtualDisplay` matching your built-in display geometry (`WindowServer` sets `DesktopMode = 1` and `IOMFB` powers the built-in panel off to `power_state = 0`). Remote Desktop (UU Remote, VNC, Screen Sharing, RustDesk) renders smoothly on the virtual display without ever lighting up the closed screen. |
| **Lid Closed + Unplug AC** | Immediately releases all power assertions so XNU enters native battery sleep with zero drain (`WindowServer` sets `DesktopModeAppliesOnBatteryPower = 0`, so sleep proceeds cleanly with zero stall). |
| **Sleeping Closed + Plug AC** | Immediately arms `AppliesOnLidClose` + `NetworkClientActive` and invokes `IOPMAssertionDeclareUserActivity` to promote `DarkWake -> FullWake` in milliseconds with the virtual display ready and the built-in panel dark. |
| **Lid Opened / Physical Monitor Attached** | `IOMFB` natively restores the built-in panel (~74ms), windows glide back smoothly, and `Agrypnia` destroys the virtual display ~350ms later — zero phantom displays during open-lid use. |

---

## First-Principles Internals (`powerd` + XNU + CoreGraphics)

### 1. Native Clamshell Gate (`IOPMrootDomain` + `powerd`)

- Global `SleepDisabled` stays `0` at all times — Apple Menu Sleep, power-button sleep, and open-lid idle display sleep remain 100% native.
- When SIP/AMFI are disabled, `Agrypnia.app` signs with a single private entitlement (`com.apple.private.iokit.assertonlidclose`) so `powerd`'s `EvaluateClamshell` holds XNU's `clamshellSleepDisableMask` and sets `canSustainFullWake` (`0x101`) directly.
- On stock **SIP-enabled** Macs, `Agrypnia.app` automatically falls back to standard `PreventSystemSleep` + closed-lid `CGVirtualDisplay` (`WindowServer` native `DesktopMode = 1`) with zero errors.
- If `Agrypnia.app` quits or is `SIGKILL`'d, Mach port death reclaims all assertions in milliseconds.

### 2. Instant FullWake Promotion on AC Plug

When a sleeping closed MacBook is plugged into AC power, SMC triggers a `USB-C_plug` DarkWake (`kIOPMSystemCapabilityCPU = 1`, `kIOPMSystemCapabilityGraphics = 0`):

- Disassembling `powerd`'s `canSustainFullWake` gate shows that `DarkWake -> FullWake` while closed is only permitted once `AppliesOnLidClose` or `DesktopMode` is active.
- `Agrypnia` enforces the exact sequence: acquires `PreventSystemSleep` (`AppliesOnLidClose = true`) + `NetworkClientActive` first, then invokes `IOPMAssertionDeclareUserActivity(..., kIOPMUserActiveLocal, ...)` so `powerd` promotes straight into **FullWake** with the virtual display pre-mounted and the built-in panel off.

### 3. On-Demand Virtual Display &amp; Emergency Recovery (`⌃⌥⌘R`)

- **Native `IOMFB` Panel Off**: Once `CGVirtualDisplay` comes online with the lid closed, `WindowServer` enters native Clamshell `DesktopMode = 1` and `IOMFB` keeps `display_id = 1` at `power_state = 0` even across Remote Desktop wakes, restoring it natively when the lid opens. Session-scoped `CGSConfigureDisplayEnabled(false)` acts only as a fallback if the built-in display remains online while closed.
- **Zero-Permission Global Panic Hotkey (`⌃⌥⌘R`)**: Registered via Carbon `RegisterEventHotKey` (**zero Accessibility permission required**). Pressing **`⌃⌥⌘R`** anywhere (or clicking **`⌃⌥⌘R`** inside the HUD, or running `agrypnia --restore-display` over SSH) scans `CGSGetDisplayList` including offline slots, force-enables every built-in display, invokes `SLSDetectDisplays`, wakes the backlight, and plays an audio beep confirmation.

---

## Installation

### Option 1: Homebrew Cask (Recommended)

```zsh
brew install --cask aotianneo/tap/agrypnia
```

Installs `/Applications/Agrypnia.app`, removes quarantine attributes, and links the `agrypnia` helper CLI onto your `PATH`.

Verify immediately:

```zsh
agrypnia --check
agrypnia --status
```

### Option 2: Build &amp; Install from Source

Requires Xcode Command Line Tools (`clang`, `codesign`, `make`, `iconutil`). No `sudo` required.

```zsh
git clone https://github.com/AotianNeo/Agrypnia.git
cd Agrypnia

# Compile Universal binary (arm64 + x86_64), generate .icns, ad-hoc sign, install & launch
./install.sh
```

---

## CLI Utilities

```text
agrypnia [options]              Launch adaptive AppKit menu-bar app
agrypnia --status               Live power, lid & assertion telemetry
agrypnia --check                Self-check powerd entitlement, NetAcc & virtual display
agrypnia --restore-display      Emergency restore of built-in display & backlight wake

Options:
  --show                        Open frosted HUD panel immediately on launch
  --version                     Print version
  -h, --help                    Show this help
```

Global emergency hotkey while `Agrypnia.app` is running: **`⌃⌥⌘R`** (`Control + Option + Command + R`).

## Uninstall

```zsh
# If installed via Homebrew Cask
brew uninstall --cask --zap agrypnia

# If installed from source
./uninstall.sh
```

---

## License

[MIT](LICENSE) &copy; 2026 AotianNeo
