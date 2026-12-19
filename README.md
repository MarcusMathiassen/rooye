# CalmEye

A lightweight, native macOS menu bar app for comfortable 24/7 screen viewing—grounded in optometry, visual ergonomics, and CIE S 026 circadian photobiology.

**[Visit Website & Free Download](https://marcusmathiassen.github.io/rooye/)** · **[Latest macOS Release](https://github.com/MarcusMathiassen/rooye/releases/latest/download/CalmEye-macOS.zip)**

![CalmEye Before and After](docs/assets/before-after.png)

## Features

- **Zero-GPU 10-Bit Hardware Color Pipeline**: Blue/cyan-light reduction (CIE S 026 melanopic attenuation), glare softening, and **Matte Paper** cubic Bézier highlight roll-off run inside the Apple Silicon display controller's native 1024-entry hardware LUT (`0%` GPU).
- **Crisp Focus, Gentle Edge Blur & Warm Vignette**: Keeps your central reading zone sharp (`0%` default focus blur) while softly blurring and vignetting peripheral edges—gliding smoothly behind your pointer with 16-bit (`65,536`-level) band-free masks.
- **Circadian Auto-Schedule**: Optional bedtime-aware schedule transitioning smoothly through Daytime → Sunset → Pre-Sleep → Deep Night.
- **Active-Time 20-20-20 Eye Breaks**: Counts only active screen time (pausing when idle and resetting after natural rests), then softly blurs the screen for 20 seconds with a non-activating Liquid Glass countdown pill.
- **Native macOS Liquid Glass & Ultra-Lightweight**: Built purely in Swift, AppKit, SwiftUI, and QuartzCore (`~460 KB` binary, `0%` idle CPU, zero Screen Recording or Accessibility permissions).

## Build from Source

```bash
chmod +x scripts/build-app.sh
./scripts/build-app.sh
open build/CalmEye.app
```

Run tests:

```bash
swift test
```
