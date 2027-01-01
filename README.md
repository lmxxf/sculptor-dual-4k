<div align="center">
  <img src="Resources/AppIcon.svg" width="116" alt="SculptorSplit Icon" />
  <h1>SculptorSplit (<code>sculptor-dual-4k</code>)</h1>
  <p><strong>Split a single-cable <code>3840 × 4320</code> vertically stitched folding portable monitor into TWO true, independent <code>4K</code> Retina displays on macOS.</strong></p>
  <p>
    <img src="https://img.shields.io/badge/Platform-macOS_14%E2%80%9326_(Apple_Silicon)-0284c7?style=flat-square" alt="macOS 14-26" />
    <img src="https://img.shields.io/badge/Binary_Size-173_KB-10b981?style=flat-square" alt="173 KB" />
    <img src="https://img.shields.io/badge/Language-100%25_Native_Swift-f97316?style=flat-square" alt="Swift" />
    <img src="https://img.shields.io/badge/Dependencies-Zero-6366f1?style=flat-square" alt="Zero Dependencies" />
    <img src="https://img.shields.io/badge/License-MIT-slate?style=flat-square" alt="MIT License" />
  </p>
  <p>
    <strong>English</strong> &nbsp;|&nbsp; <a href="./README_CN.md">简体中文</a>
  </p>
</div>

---

## Why Does This Exist?

Stacked dual-4K folding portable monitors (such as **Sculptor**, **JSAUX FlipGo Pro**, **EHOMEWEI**, **UPERFECT**, etc.) advertise multiple display modes, yet run into a frustrating hardware-OS wall when plugged into a Mac with a single USB-C cable:

1. **macOS blocks standard USB-C `DisplayPort MST` (Multi-Stream Transport)**: While Windows splits a single USB-C cable into two independent monitors (`A` and `B`), macOS refuses DP-MST over standard USB-C and mirrors both panels unless expensive Thunderbolt controllers or CPU-heavy DisplayLink chips are used.
2. **The `3840 × 4320` Vertical Stitching Workaround**: To light up both 4K panels over a single cable on Mac, monitor makers embed an internal splicing scaler that reports **one giant `3840 × 4320` vertical monitor (`1920 × 2160 @ 2x HiDPI`)** to macOS. As a result:
   - You only get **one** macOS Menu Bar at the very top and **one** Dock at the very bottom;
   - Clicking **Maximize** or the green **Fullscreen** button stretches windows straight across the thick physical folding hinge in the middle.
3. **No Paywalls, No OS Version Locks**: Commercial utilities either lock virtual-screen splitting behind paid Pro licenses or hardcode aggressive `LSMinimumSystemVersion` checks (e.g., refusing to launch on `macOS 26.0.1`). **`SculptorSplit.app`** solves this in **~450 lines of pure native Swift (`173 KB` binary)** with zero third-party libraries.

<table>
  <tr>
    <th width="50%">Before — Default Single <code>3840 × 4320</code> Canvas</th>
    <th width="50%">After — <code>SculptorSplit</code> Dual Independent <code>4K</code></th>
  </tr>
  <tr>
    <td align="center"><img src="docs/assets/before-split-hinge.jpg" width="96%" alt="Before: Maximized window sliced across physical folding hinge" /></td>
    <td align="center"><img src="docs/assets/dual-4k-live.jpg" width="96%" alt="After: Two independent 4K macOS displays with separate Menu Bars" /></td>
  </tr>
  <tr>
    <td align="center"><sub>Only 1 Menu Bar; maximizing slices windows across the physical hinge</sub></td>
    <td align="center"><sub>2 independent <code>3840×2160</code> Retina displays, each with its own Menu Bar</sub></td>
  </tr>
</table>

---

## How It Works

<p align="center">
  <img src="docs/assets/architecture.svg" width="100%" alt="SculptorSplit Zero-Copy Virtual Display Architecture" />
</p>

1. **Two Native User-Space Virtual 4K Displays (`CGVirtualDisplay`)**  
   Uses the same CoreGraphics virtual display classes powering Apple's own iPad Sidecar—requiring **no kernel extensions (`kext`), no DriverKit, and no paid Apple Developer entitlements**. Creates **Top 4K** at `(0, 0)` (Primary) and **Bottom 4K** at `(0, 1080)`, both running native `3840 × 2160` (`1920 × 1080 @ 2x HiDPI @ 60Hz`) with independent Menu Bars and independent fullscreen Spaces.
2. **Diagonal Single-Corner Parking `(1920, -2160)`**  
   The physical `3840 × 4320` stitched panel cannot be disabled in macOS (disabling it turns off the hardware signal). Instead, `SculptorSplit` parks it diagonally at `(1920, -2160)`, touching the active `1920 × 2160` dual-screen workspace at **only a single corner pixel `(1920, 0)`** with zero shared edges, reinforced by a lightweight `60Hz` cursor clamp so your pointer never wanders onto the backing canvas.
3. **Zero-Copy Unified Memory `IOSurface` Scanout (`ScreenCaptureKit` → `CALayer`)**  
   Captures both virtual 4K displays at `60 FPS` (with crisp `2x` hardware cursor composited via `showsCursor = true`) and assigns each frame's GPU `IOSurface` directly to two click-through borderless `CALayer` halves (`magnificationFilter = .nearest` for 1:1 pixel-accurate Retina clarity and **0 CPU pixel copying** on Apple Silicon).

<p align="center">
  <img src="docs/assets/macos-displays.jpg" width="68%" alt="macOS System Settings showing two virtual 4K Retina displays overlaying the physical Sculptor backing panel" />
</p>

---

## Triple Fail-Safe Anti-Black-Screen Guards

Modifying low-level display arrangements can lock users out if an opaque overlay covers a system permission dialog. `SculptorSplit` enforces three strict invariants:

- **Pre-Flight Screen Recording Check**: Verifies `ScreenCaptureKit` authorization *before* creating virtual displays or opening any overlay window.
- **4.5-Second Dual-Stream First-Frame Watchdog**: The borderless projection window stays hidden until *both* upper and lower `3840 × 2160` streams deliver their first valid `IOSurface` frame; otherwise it automatically destroys the virtual displays and rolls back to single-screen mode.
- **Zero-TCC Global Escape Hotkey (`⌃⌥⌘Q`)**: Press **`Control + Option + Command + Q`** at any moment (or unplug the monitor, or click the Menu Bar icon) to tear down both virtual displays and restore the single screen in under 1 second.

---

## Quick Start

### Requirements
- Apple Silicon Mac (`M1` / `M2` / `M3` / `M4`) running **macOS 14.0 Sonoma or newer** (tested on **macOS 26 Tahoe**)
- Xcode Command Line Tools (`xcode-select --install`)

### One-Command Build & Install

```bash
git clone https://github.com/lmxxf/sculptor-dual-4k.git
cd sculptor-dual-4k
./build.sh --install
open /Applications/SculptorSplit.app
```

*(Note: `build.sh` automatically rasterizes `Resources/AppIcon.svg` into a full multi-resolution transparent `AppIcon.icns` via AppKit + `iconutil`, compiles the native `arm64` Swift binary, and ad-hoc signs `/Applications/SculptorSplit.app`.)*

### Usage
1. Click the dual-screen icon in the top-right **macOS Menu Bar** and select **Enable Dual 4K Displays (`⌃⌥⌘Q`)**.
2. On first launch, grant **Screen & System Audio Recording** permission to `SculptorSplit` in **System Settings → Privacy & Security**, then reopen the app and click **Enable Dual 4K Displays** again.
3. *(Optional)* Click **Gather Existing Windows to Dual Screens** (uses Accessibility permission) to automatically translate previously open windows from the backing panel onto the corresponding upper/lower 4K displays.
4. Press **`⌃⌥⌘Q`** anytime to toggle back to the native `3840 × 4320` single screen.

---

## Project Structure

```text
sculptor-dual-4k/
├── Sources/
│   ├── CGVirtualDisplayBridge.h   # CoreGraphics virtual display Objective-C runtime bridge
│   └── SculptorSplit.swift        # Topology, zero-copy IOSurface projection, localized Menu Bar UI & watchdogs
├── Resources/
│   ├── AppIcon.svg                # 1024×1024 macOS squircle vector icon source
│   └── Info.plist                 # LSUIElement menu bar app manifest
├── build.sh                       # Zero-dependency build, transparent .icns packager & installer
├── DevHistory.md                  # Engineering log & runtime verification notes
└── LICENSE                        # MIT License
```

## License

Released under the [MIT License](./LICENSE).
