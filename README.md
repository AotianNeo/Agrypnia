<p align="center">
  <img src="assets/icon.png" width="128" height="128" alt="Agrypnia Icon" />
</p>

<h1 align="center">Agrypnia</h1>

<p align="center">
  <strong>Closed-Lid Awake &amp; Remote-Ready Menu Bar App for macOS</strong><br />
  Native AppKit &middot; Adaptive Light &amp; Dark &middot; Zero background daemons &middot; Zero <code>pmset disablesleep</code> hacks
</p>

<p align="center">
  <a href="https://github.com/AotianNeo/Agrypnia/releases/latest"><img src="https://img.shields.io/github/v/release/AotianNeo/Agrypnia?style=flat-square&color=2dd4bf" alt="Release" /></a>
  <img src="https://img.shields.io/badge/platform-macOS%2013%2B%20(arm64%20%7C%20x86__64)-0f172a?style=flat-square" alt="Platform" />
  <img src="https://img.shields.io/badge/idle%20CPU-0.0%25-22c55e?style=flat-square" alt="Idle CPU" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-64748b?style=flat-square" alt="License" /></a>
</p>

---

> ***Agrypnia*** (*Greek ἀγρυπνία* — intentional, lucid wakefulness through darkness): keep your MacBook awake and remote-ready with the lid closed on power, keep the built-in screen completely off, and sleep normally on battery.

<p align="center">
  <img src="assets/preview-light.png" width="340" alt="Agrypnia Light Appearance" />
  &nbsp;&nbsp;
  <img src="assets/preview-dark.png" width="340" alt="Agrypnia Dark Appearance" />
</p>

---

## How It Works

Everything is managed directly inside a single lightweight menu-bar app. No `sudo`, no detached background daemons, no global sleep locks. Pause or quit `Agrypnia` and macOS immediately returns to stock behavior.

| State | Behavior |
| :--- | :--- |
| **Lid Closed + Plugged In** | Keeps your Mac awake with the built-in display completely off, and mounts a high-refresh (144Hz default, 120Hz / 60Hz selectable) HiDPI virtual display on demand so Remote Desktop apps connect cleanly without waking the closed screen. |
| **Lid Closed + Unplugged** | Immediately releases sleep prevention so your Mac enters normal battery sleep with zero extra power drain. |
| **Asleep Closed + Plugged In** | Automatically wakes the Mac with the virtual display ready for remote access while keeping the built-in screen dark. |
| **Lid Open / External Monitor** | Smoothly restores the built-in screen and removes the virtual display — zero phantom displays during normal use. |

---

## Installation

### Homebrew Cask (Recommended)

```zsh
brew install --cask aotianneo/tap/agrypnia
```

### Build from Source

Requires Xcode Command Line Tools (`clang`, `make`).

```zsh
git clone https://github.com/AotianNeo/Agrypnia.git
cd Agrypnia
./install.sh
```

---

## Emergency Display Recovery

If your built-in display ever fails to wake after closing and reopening the lid:

- Press **`⌃⌥⌘R`** (`Control + Option + Command + R`) anywhere — no Accessibility permission required
- Or click **`⌃⌥⌘R`** inside the `Agrypnia` panel
- Or run over SSH / Terminal:

```zsh
agrypnia --restore-display
```

---

## CLI Utilities

```text
agrypnia --show                 Open the menu-bar HUD immediately
agrypnia --status               Show current power and lid status
agrypnia --check                Run a quick self-check
agrypnia --restore-display      Force-restore the built-in display
```

## Uninstall

```zsh
# Homebrew Cask
brew uninstall --cask --zap agrypnia

# Source install
./uninstall.sh
```

---

## License

[MIT](LICENSE) &copy; 2026 AotianNeo
