# rooye

A small macOS menu bar app for comfortable all-day screen viewing.

[Website & Download](https://marcusmathiassen.github.io/rooye/) · [Download rooye-macOS.zip](https://github.com/MarcusMathiassen/rooye/releases/latest/download/rooye-macOS.zip)

![rooye before and after](docs/assets/before-after.png)

## What it does

- **10-bit hardware color pipeline**: Cuts blue-cyan light (CIE S 026 melanopic curve), softens glare, and rolls off harsh whites with a Matte Paper cubic Bézier curve directly in the display controller's native 1024-entry LUT (`0%` GPU).
- **Sharp center, soft edges**: Keeps text crisp where you read while gently blurring and vignetting peripheral edges with 16-bit (65,536-level) band-free masks that glide smoothly behind your pointer.
- **Circadian Auto**: Optional bedtime-aware schedule transitioning smoothly across daytime, sunset, pre-sleep, and night.
- **Active-time 20-20-20 breaks**: Tracks active screen time only (pausing when idle) and shows a calm, skippable 20-second break overlay.
- **Native & lightweight**: Pure Swift, AppKit, SwiftUI Liquid Glass, and QuartzCore (~460 KB binary, 0% idle CPU, zero permissions).

## Build from source

```bash
./scripts/build-app.sh
open build/rooye.app
```

Run tests:

```bash
swift test
```
