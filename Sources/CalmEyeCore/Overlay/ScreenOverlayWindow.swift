import AppKit
import QuartzCore

/// Full-screen, non-activating, click-through overlay window applying ultra-low-GPU eye-comfort effects to a single display.
@MainActor
public final class ScreenOverlayWindow: NSWindow {
    /// Oversized peripheral texture span [-2.15, +2.15] so focal gliding never exposes edges.
    private static let peripheralExtent: CGFloat = 2.15

    private let rootView: NSView
    private let backdropLayer: CALayer?
    private let edgeBlurMaskLayer: CALayer
    private let fallbackTintLayer: CALayer
    private let vignetteLayer: CALayer
    private let blinkCueLayer: CALayer

    private var blurMaskRenderer: VariableBlurMaskRenderer?
    private var cachedBlurMaskKey: BlurMaskCacheKey?
    private var cachedBlurMask: CGImage?
    private var cachedAspectBucket: Int = -1
    private var lastFilterSignature: FilterSignature?
    private var lastHideFromScreenshots: Bool?
    private var isVisibleTarget: Bool = false
    private var isUsingMaskedEdgeBlur: Bool = false
    private var hasActiveVariableBlur: Bool = false

    private var focalCenterX: Double = 0.0
    private var focalCenterY: Double = 0.0
    private var baseVignetteOpacity: Double = 0.0
    private var blinkCueIntensity: Double = 0.0

    private struct BlurMaskCacheKey: Equatable {
        let baseRatioStep: Int
        let aspectBucket: Int
        let centerXStep: Int
        let centerYStep: Int
    }

    private struct FilterSignature: Equatable {
        let blueLight: Int
        let softness: Int
        let edgeBlur: Int
        let glare: Int
        let matte: Int
        let melanopic: Int
        let breakVeil: Bool
        let hardwareLUT: Bool
        let aspectBucket: Int

        init(config: ComfortConfiguration, breakVeil: Bool, hardwareLUT: Bool, aspectBucket: Int) {
            // When hardware LUT handles color/matte/glare, color changes don't dirty GPU backdrop filters!
            self.blueLight = hardwareLUT ? 0 : Int((config.blueLightReduction * 1000).rounded())
            self.glare = hardwareLUT ? 0 : Int((config.glareSoftening * 1000).rounded())
            self.matte = hardwareLUT ? 0 : Int((config.matteHighlights * 1000).rounded())
            self.melanopic = hardwareLUT ? 0 : Int((config.melanopicWeight * 1000).rounded())
            self.softness = Int((config.softness * 1000).rounded())
            self.edgeBlur = Int((config.edgeBlur * 1000).rounded())
            self.breakVeil = breakVeil
            self.hardwareLUT = hardwareLUT
            self.aspectBucket = aspectBucket
        }
    }

    public init(screen: NSScreen) {
        let frame = screen.frame
        self.rootView = NSView(frame: NSRect(origin: .zero, size: frame.size))
        self.backdropLayer = CAFilterBridge.makeBackdropLayer()
        self.edgeBlurMaskLayer = CALayer()
        self.fallbackTintLayer = CALayer()
        self.vignetteLayer = CALayer()
        self.blinkCueLayer = CALayer()

        super.init(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        configureWindow(for: screen)
        configureLayers(for: screen)
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    private func configureWindow(for screen: NSScreen) {
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isMovable = false
        isExcludedFromWindowsMenu = true
        animationBehavior = .none

        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))

        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle,
            .transient
        ]

        setFrame(screen.frame, display: false)
    }

    private func configureLayers(for screen: NSScreen) {
        rootView.wantsLayer = true
        rootView.layerContentsRedrawPolicy = .never
        rootView.autoresizingMask = [.width, .height]

        guard let container = rootView.layer else {
            contentView = rootView
            return
        }

        container.backgroundColor = NSColor.clear.cgColor
        container.masksToBounds = true
        container.contentsScale = screen.backingScaleFactor

        let bounds = NSRect(origin: .zero, size: screen.frame.size)

        edgeBlurMaskLayer.name = "CalmEyeEdgeBlurMask"
        edgeBlurMaskLayer.contentsGravity = .resize
        edgeBlurMaskLayer.magnificationFilter = .linear
        edgeBlurMaskLayer.minificationFilter = .linear
        edgeBlurMaskLayer.contentsScale = 1.0

        if let backdropLayer {
            backdropLayer.frame = bounds
            backdropLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            backdropLayer.contentsScale = screen.backingScaleFactor
            container.addSublayer(backdropLayer)
        } else {
            fallbackTintLayer.frame = bounds
            fallbackTintLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            fallbackTintLayer.contentsScale = screen.backingScaleFactor
            fallbackTintLayer.opacity = 0
            fallbackTintLayer.isHidden = true
            container.addSublayer(fallbackTintLayer)
        }

        vignetteLayer.name = "CalmEyeVignette"
        vignetteLayer.contentsScale = screen.backingScaleFactor
        vignetteLayer.contentsGravity = .resize
        vignetteLayer.magnificationFilter = .linear
        vignetteLayer.minificationFilter = .linear
        vignetteLayer.masksToBounds = true
        vignetteLayer.opacity = 0
        vignetteLayer.isHidden = true
        container.addSublayer(vignetteLayer)

        blinkCueLayer.name = "CalmEyeBlinkCue"
        blinkCueLayer.frame = bounds
        blinkCueLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        blinkCueLayer.contentsScale = screen.backingScaleFactor
        blinkCueLayer.contentsGravity = .resize
        blinkCueLayer.magnificationFilter = .linear
        blinkCueLayer.minificationFilter = .linear
        blinkCueLayer.masksToBounds = true
        blinkCueLayer.opacity = 0
        blinkCueLayer.isHidden = true
        container.addSublayer(blinkCueLayer)

        contentView = rootView
        layoutPeripheralLayers(in: bounds)
        ensureVignetteTexture(for: screen.frame.size)
    }

    /// Updates window geometry when display resolution, scale, or arrangement changes.
    public func updateGeometry(for screen: NSScreen) {
        let frame = screen.frame
        let bounds = NSRect(origin: .zero, size: frame.size)
        let scale = screen.backingScaleFactor

        setFrame(frame, display: false)
        rootView.frame = bounds

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rootView.layer?.contentsScale = scale
        backdropLayer?.frame = bounds
        backdropLayer?.contentsScale = scale
        fallbackTintLayer.frame = bounds
        fallbackTintLayer.contentsScale = scale
        vignetteLayer.contentsScale = scale
        blinkCueLayer.frame = bounds
        blinkCueLayer.contentsScale = scale
        layoutPeripheralLayers(in: bounds)
        CATransaction.commit()

        let newBucket = Self.aspectBucket(for: frame.size)
        if newBucket != cachedAspectBucket {
            blurMaskRenderer = nil
            cachedBlurMaskKey = nil
            cachedBlurMask = nil
            lastFilterSignature = nil
            edgeBlurMaskLayer.contents = nil
        }
        ensureVignetteTexture(for: frame.size)
        if blinkCueLayer.contents != nil {
            ensureBlinkRimTexture(for: frame.size)
        }
    }

    /// Applies the current optical configuration with hardware-LUT GPU offloading and dirty-diff skipping.
    public func apply(
        configuration: ComfortConfiguration,
        active: Bool,
        hideFromScreenshots: Bool,
        colorHandledByHardwareLUT: Bool = false,
        breakVeilActive: Bool = false,
        blinkCueReady: Bool = false,
        animated: Bool = true
    ) {
        if lastHideFromScreenshots != hideFromScreenshots {
            lastHideFromScreenshots = hideFromScreenshots
            sharingType = hideFromScreenshots ? .none : .readOnly
        }

        if !active {
            setOverlayVisible(false, animated: animated)
            return
        }

        let size = frame.size
        let aspectBucket = Self.aspectBucket(for: size)
        ensureVignetteTexture(for: size)

        if blinkCueReady {
            ensureBlinkRimTexture(for: size)
        } else if blinkCueIntensity <= 0.0005 && blinkCueLayer.contents != nil {
            blinkCueLayer.contents = nil
            blinkCueLayer.isHidden = true
        }

        let signature = FilterSignature(
            config: configuration,
            breakVeil: breakVeilActive,
            hardwareLUT: colorHandledByHardwareLUT,
            aspectBucket: aspectBucket
        )
        let filtersDirty = (signature != lastFilterSignature)

        let newBaseVignette = breakVeilActive
            ? min(0.68, configuration.maxVignetteOpacity + 0.24)
            : configuration.maxVignetteOpacity
        let effectiveBlink = breakVeilActive ? 0.0 : blinkCueIntensity
        let targetVignetteOpacity = Float(min(0.85, newBaseVignette + effectiveBlink * 0.08))
        let targetBlinkOpacity = Float(effectiveBlink * 0.24)

        let vignetteDirty = abs(newBaseVignette - baseVignetteOpacity) > 0.0005
            || abs(vignetteLayer.opacity - targetVignetteOpacity) > 0.0005
            || abs(blinkCueLayer.opacity - targetBlinkOpacity) > 0.0005

        if filtersDirty || vignetteDirty {
            CATransaction.begin()
            CATransaction.setDisableActions(true)

            if filtersDirty {
                lastFilterSignature = signature
                rebuildBackdropFilters(
                    configuration: configuration,
                    colorHandledByHardwareLUT: colorHandledByHardwareLUT,
                    breakVeilActive: breakVeilActive,
                    aspectBucket: aspectBucket,
                    size: size
                )
            }

            if vignetteDirty {
                baseVignetteOpacity = newBaseVignette
                vignetteLayer.opacity = targetVignetteOpacity
                vignetteLayer.isHidden = targetVignetteOpacity < 0.001
                blinkCueLayer.opacity = targetBlinkOpacity
                blinkCueLayer.isHidden = targetBlinkOpacity < 0.001
            }

            CATransaction.commit()
        }

        setOverlayVisible(true, animated: animated)
    }

    private func rebuildBackdropFilters(
        configuration: ComfortConfiguration,
        colorHandledByHardwareLUT: Bool,
        breakVeilActive: Bool,
        aspectBucket: Int,
        size: NSSize
    ) {
        if let backdropLayer {
            var filters: [NSObject] = []
            filters.reserveCapacity(3)

            // Only run GPU color/matte shaders if hardware display LUT isn't active on this display
            if !colorHandledByHardwareLUT {
                if configuration.matteHighlights > 0.005,
                   let matteFilter = CAFilterBridge.makeMatteHighlightFilter(strength: configuration.matteHighlights) {
                    filters.append(matteFilter)
                }

                let matrix = ColorTemperature.colorMatrix(
                    blueLightReduction: configuration.blueLightReduction,
                    glareSoftening: configuration.glareSoftening,
                    melanopicWeight: configuration.melanopicWeight
                )
                if !matrix.isIdentity, let colorFilter = CAFilterBridge.makeColorMatrixFilter(matrix: matrix) {
                    filters.append(colorFilter)
                }
            }

            let globalRadius = configuration.globalBlurRadiusPoints
            let edgeRadius = configuration.edgeBlurRadiusPoints

            if breakVeilActive {
                // Tier 2b: Break veil — downsampled 0.375x with full 10/16-bit depth + dithering (zero banding)
                isUsingMaskedEdgeBlur = false
                hasActiveVariableBlur = false
                backdropLayer.mask = nil
                backdropLayer.setValue(colorHandledByHardwareLUT ? 0.375 : 0.5, forKey: "scale")
                backdropLayer.setValue(false, forKey: "reducesCaptureBitDepth")
                backdropLayer.setValue(true, forKey: "disablesOccludedBackdropBlurs")
                if let breakBlur = CAFilterBridge.makeGaussianBlurFilter(radius: 3.6, quality: "default") {
                    filters.append(breakBlur)
                }
            } else if colorHandledByHardwareLUT && globalRadius <= 0.01 && edgeRadius > 0.01 {
                // Tier 2 (DEFAULT 24/7 MODE): Masked 0.5x separable Gaussian blur at full 10/16-bit depth!
                // - Center focus zone has alpha=0 in 16-bit mask -> 100% untouched native 2x Retina sharpness
                // - Blurred edges run at 0.5x scale (4x fewer pixels) with full bit depth + dithering (zero banding!)
                // - Pointer gliding translates maskLayer.position purely on GPU (0 CGImage uploads!)
                isUsingMaskedEdgeBlur = true
                hasActiveVariableBlur = false
                ensureEdgeBlurMaskTexture(for: size)
                layoutPeripheralLayers(in: NSRect(origin: .zero, size: size))
                backdropLayer.mask = edgeBlurMaskLayer
                backdropLayer.setValue(0.5, forKey: "scale")
                backdropLayer.setValue(false, forKey: "reducesCaptureBitDepth")
                backdropLayer.setValue(true, forKey: "disablesOccludedBackdropBlurs")
                if let edgeGauss = CAFilterBridge.makeGaussianBlurFilter(radius: edgeRadius, quality: "default") {
                    filters.append(edgeGauss)
                }
            } else if edgeRadius > 0.01 || globalRadius > 0.01 {
                // Tier 3 (Precision full-res path when Focus Softness > 0% or GPU color fallback)
                isUsingMaskedEdgeBlur = false
                backdropLayer.mask = nil
                backdropLayer.setValue(1.0, forKey: "scale")
                backdropLayer.setValue(false, forKey: "reducesCaptureBitDepth")
                backdropLayer.setValue(true, forKey: "disablesOccludedBackdropBlurs")

                if edgeRadius > 0.01 {
                    let totalRadius = globalRadius + edgeRadius
                    let baseRatio = totalRadius > 0.0001 ? (globalRadius / totalRadius) : 0.0
                    if let maskImage = blurMaskImage(
                        baseRatio: baseRatio,
                        aspectBucket: aspectBucket,
                        size: size,
                        centerX: focalCenterX,
                        centerY: focalCenterY
                    ),
                       let varBlur = CAFilterBridge.makeVariableBlurFilter(radius: totalRadius, maskImage: maskImage) {
                        filters.append(varBlur)
                        hasActiveVariableBlur = true
                    } else {
                        hasActiveVariableBlur = false
                    }
                } else {
                    hasActiveVariableBlur = false
                    if let gaussBlur = CAFilterBridge.makeGaussianBlurFilter(radius: globalRadius, quality: "default") {
                        filters.append(gaussBlur)
                    }
                }
            } else {
                // Tier 1: No blur (and if hardwareLUT == true, filters is empty -> 0.00% GPU backdrop!)
                isUsingMaskedEdgeBlur = false
                hasActiveVariableBlur = false
                backdropLayer.mask = nil
                backdropLayer.setValue(1.0, forKey: "scale")
                backdropLayer.setValue(false, forKey: "reducesCaptureBitDepth")
            }

            let shouldEnable = !filters.isEmpty
            backdropLayer.filters = shouldEnable ? filters : nil
            backdropLayer.setValue(shouldEnable, forKey: "enabled")
            backdropLayer.isHidden = !shouldEnable
        } else {
            isUsingMaskedEdgeBlur = false
            hasActiveVariableBlur = false
            let warmAlpha = colorHandledByHardwareLUT ? Float(0.0) : Float(configuration.blueLightReduction * 0.24)
            fallbackTintLayer.backgroundColor = NSColor(
                calibratedRed: 1.0,
                green: 0.62,
                blue: 0.18,
                alpha: 1.0
            ).cgColor
            fallbackTintLayer.opacity = warmAlpha
            fallbackTintLayer.isHidden = warmAlpha < 0.001
        }
    }

    /// Updates only the optional peripheral blink-cue rim halo + gentle vignette breath directly on the GPU.
    public func updateBlinkCueIntensity(_ intensity: Double) {
        let clamped = ComfortConfiguration.clamp(intensity)
        if abs(clamped - blinkCueIntensity) < 0.0005 { return }
        blinkCueIntensity = clamped
        guard isVisibleTarget else { return }

        if clamped > 0.001 && blinkCueLayer.contents == nil {
            ensureBlinkRimTexture(for: frame.size)
        }

        let vigOpacity = Float(min(0.85, baseVignetteOpacity + clamped * 0.08))
        let rimOpacity = Float(clamped * 0.24)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        vignetteLayer.opacity = vigOpacity
        vignetteLayer.isHidden = vigOpacity < 0.001
        blinkCueLayer.opacity = rimOpacity
        blinkCueLayer.isHidden = rimOpacity < 0.001
        CATransaction.commit()
    }

    /// Updates the clear focal zone. In default crisp-focus mode, this performs ZERO CPU rendering and
    /// ZERO texture uploads—just pure GPU `CALayer.position` translation on `vignetteLayer` and `edgeBlurMaskLayer`.
    public func updateFocalCenter(nx: Double, ny: Double, configuration: ComfortConfiguration) {
        let clampedX = min(max(nx, -1.0), 1.0)
        let clampedY = min(max(ny, -1.0), 1.0)
        if abs(clampedX - focalCenterX) < 0.0003 && abs(clampedY - focalCenterY) < 0.0003 {
            return
        }
        focalCenterX = clampedX
        focalCenterY = clampedY

        guard isVisibleTarget else { return }

        let size = frame.size
        let bounds = NSRect(origin: .zero, size: size)
        let pos = peripheralPosition(in: bounds)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if !vignetteLayer.isHidden {
            vignetteLayer.position = pos
        }

        if isUsingMaskedEdgeBlur {
            // Pure GPU translation—zero CGImage creation, zero IPC texture upload!
            edgeBlurMaskLayer.position = pos
        } else if hasActiveVariableBlur, let backdropLayer {
            let globalRadius = configuration.globalBlurRadiusPoints
            let edgeRadius = configuration.edgeBlurRadiusPoints
            let totalRadius = globalRadius + edgeRadius
            if edgeRadius > 0.01, totalRadius > 0.0001 {
                let baseRatio = globalRadius / totalRadius
                let aspectBucket = Self.aspectBucket(for: size)
                if let maskImage = blurMaskImage(
                    baseRatio: baseRatio,
                    aspectBucket: aspectBucket,
                    size: size,
                    centerX: clampedX,
                    centerY: clampedY
                ) {
                    CAFilterBridge.updateVariableBlurMask(maskImage, on: backdropLayer)
                }
            }
        }

        CATransaction.commit()
    }

    private func layoutPeripheralLayers(in bounds: NSRect) {
        let oversized = NSRect(
            origin: .zero,
            size: NSSize(
                width: bounds.width * Self.peripheralExtent,
                height: bounds.height * Self.peripheralExtent
            )
        )
        let pos = peripheralPosition(in: bounds)
        vignetteLayer.bounds = oversized
        vignetteLayer.position = pos
        edgeBlurMaskLayer.bounds = oversized
        edgeBlurMaskLayer.position = pos
    }

    private func peripheralPosition(in bounds: NSRect) -> CGPoint {
        CGPoint(
            x: bounds.midX + CGFloat(focalCenterX) * bounds.width * 0.5,
            y: bounds.midY + CGFloat(focalCenterY) * bounds.height * 0.5
        )
    }

    private func setOverlayVisible(_ visible: Bool, animated: Bool) {
        if visible {
            let wasHidden = !isVisible || !isVisibleTarget
            isVisibleTarget = true
            if wasHidden {
                if let backdropLayer, backdropLayer.filters != nil {
                    backdropLayer.setValue(true, forKey: "enabled")
                    backdropLayer.isHidden = false
                }
                alphaValue = animated ? 0.0 : 1.0
                orderFrontRegardless()
                if animated {
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.22
                        ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        self.animator().alphaValue = 1.0
                    }
                }
            } else {
                if alphaValue < 0.99 {
                    alphaValue = 1.0
                }
            }
        } else {
            guard isVisibleTarget || isVisible else { return }
            isVisibleTarget = false
            if animated {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.18
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                    self.animator().alphaValue = 0.0
                }, completionHandler: { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self, !self.isVisibleTarget else { return }
                        self.orderOut(nil)
                        self.backdropLayer?.setValue(false, forKey: "enabled")
                    }
                })
            } else {
                alphaValue = 0.0
                orderOut(nil)
                backdropLayer?.setValue(false, forKey: "enabled")
            }
        }
    }

    private func ensureVignetteTexture(for size: NSSize) {
        let bucket = Self.aspectBucket(for: size)
        guard bucket != cachedAspectBucket || vignetteLayer.contents == nil else { return }
        cachedAspectBucket = bucket
        let dims = Self.maskDimensions(for: size, maxLongEdge: 384)
        vignetteLayer.contents = PeripheralTextureCache.shared.vignetteImage(
            aspectBucket: bucket,
            width: dims.width,
            height: dims.height,
            extent: Double(Self.peripheralExtent)
        )
    }

    private func ensureEdgeBlurMaskTexture(for size: NSSize) {
        let bucket = Self.aspectBucket(for: size)
        guard edgeBlurMaskLayer.contents == nil || bucket != cachedAspectBucket else { return }
        let dims = Self.maskDimensions(for: size, maxLongEdge: 256)
        edgeBlurMaskLayer.contents = PeripheralTextureCache.shared.edgeBlurMaskImage(
            aspectBucket: bucket,
            width: dims.width,
            height: dims.height,
            extent: Double(Self.peripheralExtent)
        )
    }

    private func ensureBlinkRimTexture(for size: NSSize) {
        let bucket = Self.aspectBucket(for: size)
        guard blinkCueLayer.contents == nil || bucket != cachedAspectBucket else { return }
        let dims = Self.maskDimensions(for: size, maxLongEdge: 256)
        blinkCueLayer.contents = PeripheralTextureCache.shared.blinkRimImage(
            aspectBucket: bucket,
            width: dims.width,
            height: dims.height
        )
    }

    private func blurMaskImage(
        baseRatio: Double,
        aspectBucket: Int,
        size: NSSize,
        centerX: Double,
        centerY: Double
    ) -> CGImage? {
        let key = BlurMaskCacheKey(
            baseRatioStep: Int((ComfortConfiguration.clamp(baseRatio) * 200.0).rounded()),
            aspectBucket: aspectBucket,
            centerXStep: Int((centerX * 250.0).rounded()),
            centerYStep: Int((centerY * 250.0).rounded())
        )
        if key == cachedBlurMaskKey, let cachedBlurMask {
            return cachedBlurMask
        }

        let dims = Self.maskDimensions(for: size, maxLongEdge: 64)
        let renderer: VariableBlurMaskRenderer
        if let existing = blurMaskRenderer, existing.width == dims.width, existing.height == dims.height {
            renderer = existing
        } else {
            renderer = VariableBlurMaskRenderer(width: dims.width, height: dims.height)
            blurMaskRenderer = renderer
        }

        let image = renderer.render(
            baseRatio: Double(key.baseRatioStep) / 200.0,
            centerX: centerX,
            centerY: centerY
        )
        cachedBlurMaskKey = key
        cachedBlurMask = image
        return image
    }

    private static func aspectBucket(for size: NSSize) -> Int {
        guard size.height > 1 else { return 160 }
        return Int(((size.width / size.height) * 100.0).rounded())
    }

    private static func maskDimensions(for size: NSSize, maxLongEdge: Int) -> (width: Int, height: Int) {
        guard size.width > 1, size.height > 1 else {
            return (maxLongEdge, Int(Double(maxLongEdge) * 0.625))
        }
        if size.width >= size.height {
            let h = max(20, Int((Double(maxLongEdge) * (size.height / size.width)).rounded()))
            return (maxLongEdge, h)
        } else {
            let w = max(20, Int((Double(maxLongEdge) * (size.width / size.height)).rounded()))
            return (w, maxLongEdge)
        }
    }
}
