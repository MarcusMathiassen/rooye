import XCTest
import CoreGraphics
@testable import CalmEyeCore

final class CalmEyeCoreTests: XCTestCase {

    // MARK: - Color Temperature & Blue Light Math

    func testColorMatrixIdentityAtZero() {
        let matrix = ColorTemperature.colorMatrix(blueLightReduction: 0.0, glareSoftening: 0.0)
        XCTAssertTrue(matrix.isIdentity)
        XCTAssertEqual(matrix, .identity)
    }

    func testBlueLightReductionMonotonicallyAttenuatesBlueChannel() {
        let levels = [0.0, 0.2, 0.4, 0.6, 0.8, 1.0]
        var previousBlue: Float = 2.0
        var previousGreen: Float = 2.0

        for level in levels {
            let mult = ColorTemperature.channelMultipliers(blueLightReduction: level, glareSoftening: 0.0)
            XCTAssertLessThanOrEqual(mult.b, previousBlue)
            XCTAssertLessThanOrEqual(mult.g, previousGreen)
            // Blue is cut much more strongly than red and green for warm eye comfort
            if level > 0.1 {
                XCTAssertLessThan(mult.b, mult.g)
                XCTAssertLessThan(mult.g, mult.r)
            }
            previousBlue = mult.b
            previousGreen = mult.g
        }
    }

    func testColorMatrixPreservesBlackLevelAndAlpha() {
        let matrix = ColorTemperature.colorMatrix(blueLightReduction: 0.6, glareSoftening: 0.35)
        // Zero additive offsets keep dark mode blacks deep and rich
        XCTAssertEqual(matrix.m15, 0)
        XCTAssertEqual(matrix.m25, 0)
        XCTAssertEqual(matrix.m35, 0)
        // Alpha remains untouched
        XCTAssertEqual(matrix.m41, 0)
        XCTAssertEqual(matrix.m42, 0)
        XCTAssertEqual(matrix.m43, 0)
        XCTAssertEqual(matrix.m44, 1)
        XCTAssertEqual(matrix.m45, 0)
    }

    func testKelvinMappingRange() {
        XCTAssertEqual(ColorTemperature.approximateKelvin(forBlueLightReduction: 0.0), 6500)
        XCTAssertEqual(ColorTemperature.approximateKelvin(forBlueLightReduction: 1.0), 1900)
        let mid = ColorTemperature.approximateKelvin(forBlueLightReduction: 0.36)
        XCTAssertGreaterThan(mid, 4000)
        XCTAssertLessThan(mid, 5200)
    }

    // MARK: - Edge Blur Mask & Vignette Generation

    func testBlurMaskCenterEqualsBaseAndEdgesRampSmoothly() {
        let baseRatio = 0.25
        let center = EdgeMaskGenerator.blurMaskValue(nx: 0.0, ny: 0.0, baseRatio: baseRatio)
        let midReadingZone = EdgeMaskGenerator.blurMaskValue(nx: 0.4, ny: 0.3, baseRatio: baseRatio)
        let edge = EdgeMaskGenerator.blurMaskValue(nx: 1.0, ny: 0.0, baseRatio: baseRatio)
        let corner = EdgeMaskGenerator.blurMaskValue(nx: 1.0, ny: 1.0, baseRatio: baseRatio)

        XCTAssertEqual(center, baseRatio, accuracy: 0.0001)
        XCTAssertEqual(midReadingZone, baseRatio, accuracy: 0.001)
        XCTAssertGreaterThan(edge, center + 0.3)
        XCTAssertGreaterThan(corner, edge)
        XCTAssertEqual(corner, 1.0, accuracy: 0.0001)
    }

    func testVignetteCenterIsCompletelyClearAndCornersDarken() {
        let maxOpacity = 0.4
        let center = EdgeMaskGenerator.vignetteAlpha(nx: 0.0, ny: 0.0, maxOpacity: maxOpacity)
        let innerZone = EdgeMaskGenerator.vignetteAlpha(nx: 0.35, ny: 0.35, maxOpacity: maxOpacity)
        let edge = EdgeMaskGenerator.vignetteAlpha(nx: 1.0, ny: 0.0, maxOpacity: maxOpacity)
        let corner = EdgeMaskGenerator.vignetteAlpha(nx: 1.0, ny: 1.0, maxOpacity: maxOpacity)

        XCTAssertEqual(center, 0.0, accuracy: 0.0001)
        XCTAssertEqual(innerZone, 0.0, accuracy: 0.0001)
        XCTAssertGreaterThan(edge, 0.1)
        XCTAssertLessThan(edge, corner)
        XCTAssertEqual(corner, maxOpacity, accuracy: 0.01)
    }

    func testGeneratedMaskImagesHaveExpectedDimensionsAndCenterVsCornerPixels() {
        guard let blurImage = EdgeMaskGenerator.makeVariableBlurMask(width: 64, height: 64, baseRatio: 0.2) else {
            XCTFail("Failed to generate variable blur mask")
            return
        }
        XCTAssertEqual(blurImage.width, 64)
        XCTAssertEqual(blurImage.height, 64)

        guard let vignetteImage = EdgeMaskGenerator.makeVignetteImage(width: 64, height: 64, maxOpacity: 1.0) else {
            XCTFail("Failed to generate vignette image")
            return
        }
        XCTAssertEqual(vignetteImage.width, 64)
        XCTAssertEqual(vignetteImage.height, 64)
        XCTAssertEqual(vignetteImage.bitsPerComponent, 16, "Vignette must be 16-bit per component to eliminate banding")

        // Inspect center vs corner 16-bit alpha of the vignette image
        let data = vignetteImage.dataProvider?.data as Data?
        XCTAssertNotNil(data)
        if let data {
            let centerAlpha = data.withUnsafeBytes { raw -> UInt16 in
                raw.bindMemory(to: UInt16.self)[(32 * 64 + 32) * 4 + 3]
            }
            let cornerAlpha = data.withUnsafeBytes { raw -> UInt16 in
                raw.bindMemory(to: UInt16.self)[(0 * 64 + 0) * 4 + 3]
            }
            XCTAssertEqual(centerAlpha, 0, "Center of vignette must be completely transparent")
            XCTAssertGreaterThan(cornerAlpha, 58000, "Corner of 16-bit full-precision vignette should be near opaque")
        }
    }

    // MARK: - QuartzCore Runtime Bridge

    func testQuartzCoreBackdropAndFiltersInstantiate() {
        XCTAssertTrue(CAFilterBridge.isBackdropSupported)
        XCTAssertNotNil(CAFilterBridge.makeBackdropLayer())

        let matrix = ColorTemperature.colorMatrix(blueLightReduction: 0.4, glareSoftening: 0.2)
        XCTAssertNotNil(CAFilterBridge.makeColorMatrixFilter(matrix: matrix))
        XCTAssertNotNil(CAFilterBridge.makeGaussianBlurFilter(radius: 0.5))

        if let mask = EdgeMaskGenerator.makeVariableBlurMask(width: 32, height: 32, baseRatio: 0.25) {
            XCTAssertNotNil(CAFilterBridge.makeVariableBlurFilter(radius: 2.5, maskImage: mask))
        } else {
            XCTFail("Expected mask image")
        }
    }

    // MARK: - Settings & Presets

    @MainActor
    func testSettingsPersistenceAndPresetMatching() {
        let suiteName = "com.calmeye.tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = EyeComfortSettings(defaults: defaults)
        XCTAssertTrue(settings.isEnabled)
        XCTAssertEqual(settings.configuration.matchingPreset, .allDay)

        settings.apply(preset: .nightOwl)
        XCTAssertEqual(settings.configuration.matchingPreset, .nightOwl)

        // Reload from persisted defaults
        let reloaded = EyeComfortSettings(defaults: defaults)
        XCTAssertEqual(reloaded.configuration, ComfortPreset.nightOwl.configuration)

        // Pause state
        reloaded.pause(forMinutes: 15)
        XCTAssertTrue(reloaded.isPaused)
        XCTAssertFalse(reloaded.isEffectivelyActive)
        reloaded.resumeFromPause()
        XCTAssertFalse(reloaded.isPaused)
        XCTAssertTrue(reloaded.isEffectivelyActive)

        // Follow pointer persistence
        XCTAssertTrue(reloaded.followPointer)
        reloaded.followPointer = false
        let reloadedAgain = EyeComfortSettings(defaults: defaults)
        XCTAssertFalse(reloadedAgain.followPointer)
    }

    func testPresetsKeepFocusAreaCrispAndCapFocusSoftness() {
        for preset in ComfortPreset.allCases {
            let config = preset.configuration
            XCTAssertEqual(config.softness, 0.0, "Preset \(preset.rawValue) should keep focus area crisp")
            XCTAssertEqual(config.globalBlurRadiusPoints, 0.0, accuracy: 0.0001)
            XCTAssertGreaterThan(config.edgeBlurRadiusPoints, 0.5)
        }

        let maxSoft = ComfortConfiguration(softness: 1.0)
        XCTAssertEqual(maxSoft.globalBlurRadiusPoints, 0.60, accuracy: 0.0001)
    }

    // MARK: - Soft Pointer Following

    func testOffCenterBlurMaskOrientationMatchesAppKitCoordinates() {
        // Focus shifted toward TOP-RIGHT (+X right, +Y up in AppKit screen space)
        guard let mask = EdgeMaskGenerator.makeVariableBlurMask(
            width: 64,
            height: 64,
            baseRatio: 0.15,
            centerX: 0.5,
            centerY: 0.5
        ), let bytes = mask.dataProvider?.data as Data? else {
            XCTFail("Failed to generate off-center blur mask")
            return
        }

        // Optimized 8-bit alphaOnly format (1 byte/pixel, 4x smaller than RGBA)
        XCTAssertEqual(mask.bitsPerPixel, 8)
        let bpr = mask.bytesPerRow

        // In CGImage memory, row 0 is TOP (+Y) and row 63 is BOTTOM (-Y).
        let topRightValue = bytes[4 * bpr + 59]
        let bottomLeftValue = bytes[59 * bpr + 4]

        // Near pointer (top-right) should be much sharper (lower blur byte) than opposite corner (bottom-left)
        XCTAssertLessThan(topRightValue, 80, "Top-right near focal point should stay close to base softness")
        XCTAssertGreaterThan(bottomLeftValue, 230, "Opposite bottom-left corner should reach strong edge blur")
    }

    func testOversizedVignetteImageCenterClearAndEdgesOpaque() {
        guard let img = EdgeMaskGenerator.makeVignetteImage(
            width: 64,
            height: 64,
            maxOpacity: 1.0,
            extent: 2.0
        ), let data = img.dataProvider?.data as Data? else {
            XCTFail("Failed to generate oversized vignette image")
            return
        }
        XCTAssertEqual(img.bitsPerComponent, 16)

        let (centerAlpha, edgeAlpha, cornerAlpha) = data.withUnsafeBytes { raw -> (UInt16, UInt16, UInt16) in
            let px = raw.bindMemory(to: UInt16.self)
            return (
                px[(32 * 64 + 32) * 4 + 3],
                px[(0 * 64 + 32) * 4 + 3],
                px[(0 * 64 + 0) * 4 + 3]
            )
        }

        XCTAssertEqual(centerAlpha, 0, "Center of oversized vignette must be completely clear")
        XCTAssertEqual(edgeAlpha, 65535, "Outer extent (r = 2.0) should smoothly saturate at full 16-bit opacity")
        XCTAssertEqual(cornerAlpha, 65535)
    }

    func testSoftPointerSmootherGlidesAndSettlesCleanly() {
        var smoother = SoftPointerSmoother(followInfluence: 0.5, timeConstant: 0.25)
        XCTAssertEqual(smoother.currentX, 0.0)
        XCTAssertEqual(smoother.currentY, 0.0)

        // Step toward top-right corner (+1, +1) -> goal is (+0.5, +0.5)
        let firstMoved = smoother.step(towardRawX: 1.0, rawY: 1.0, dt: 1.0 / 60.0)
        XCTAssertTrue(firstMoved)
        XCTAssertGreaterThan(smoother.currentX, 0.0)
        XCTAssertLessThan(smoother.currentX, 0.1) // Gentle glide, not instant jump!

        // Run ~3 seconds of 60Hz frames -> should settle at exact (+0.5, +0.5)
        for _ in 0..<240 {
            smoother.step(towardRawX: 1.0, rawY: 1.0, dt: 1.0 / 60.0)
        }
        XCTAssertEqual(smoother.currentX, 0.5, accuracy: 0.001)
        XCTAssertEqual(smoother.currentY, 0.5, accuracy: 0.001)

        // Once converged, stepping with same target reports no work needed (0 idle updates)
        let idleMoved = smoother.step(towardRawX: 1.0, rawY: 1.0, dt: 1.0 / 60.0)
        XCTAssertFalse(idleMoved)

        // Pointer leaves display (nil) -> softly eases back to (0, 0)
        for _ in 0..<240 {
            smoother.step(towardRawX: nil, rawY: nil, dt: 1.0 / 60.0)
        }
        XCTAssertEqual(smoother.currentX, 0.0, accuracy: 0.001)
        XCTAssertEqual(smoother.currentY, 0.0, accuracy: 0.001)
    }

    func testPointerFocusMapperIsExactOneToOneAndCentersOffScreen() {
        let frame = CGRect(x: 100, y: 50, width: 1000, height: 600)

        let center = PointerFocusMapper.normalizedCenter(for: CGPoint(x: 600, y: 350), in: frame)
        XCTAssertEqual(center.nx, 0.0, accuracy: 0.0001)
        XCTAssertEqual(center.ny, 0.0, accuracy: 0.0001)

        let bottomLeft = PointerFocusMapper.normalizedCenter(for: CGPoint(x: 100, y: 50), in: frame)
        XCTAssertEqual(bottomLeft.nx, -1.0, accuracy: 0.0001)
        XCTAssertEqual(bottomLeft.ny, -1.0, accuracy: 0.0001)

        let topRight = PointerFocusMapper.normalizedCenter(for: CGPoint(x: 1099.9, y: 649.9), in: frame)
        XCTAssertEqual(topRight.nx, 1.0, accuracy: 0.001)
        XCTAssertEqual(topRight.ny, 1.0, accuracy: 0.001)

        // Outside this display (e.g., on second monitor) -> cleanly centered
        let offDisplay = PointerFocusMapper.normalizedCenter(for: CGPoint(x: 2000, y: 300), in: frame)
        XCTAssertEqual(offDisplay.nx, 0.0, accuracy: 0.0001)
        XCTAssertEqual(offDisplay.ny, 0.0, accuracy: 0.0001)
    }

    // MARK: - Feature #5: Matte Paper Highlight Roll-Off

    func testMatteHighlightCurvePreservesDarkAndMidtonesAndRollsOffWhites() {
        let flat = ColorTemperature.matteHighlightBezierControlPoints(strength: 0.0)
        XCTAssertEqual(flat.count, 4)
        for i in 0...10 {
            let t = Double(i) / 10.0
            XCTAssertEqual(ColorTemperature.evaluateCubicBezier(flat, at: t), t, accuracy: 0.0001)
        }

        let matte = ColorTemperature.matteHighlightBezierControlPoints(strength: 1.0)
        XCTAssertEqual(matte.count, 4)
        XCTAssertEqual(ColorTemperature.evaluateCubicBezier(matte, at: 0.0), 0.0, accuracy: 0.0001)
        // Dark tones stay nearly untouched
        XCTAssertEqual(ColorTemperature.evaluateCubicBezier(matte, at: 0.25), 0.25, accuracy: 0.01)
        // Pure white compresses gently to 0.86 matte ivory
        XCTAssertEqual(ColorTemperature.evaluateCubicBezier(matte, at: 1.0), 0.86, accuracy: 0.001)

        // Strictly monotonically increasing everywhere
        var prev = -1.0
        for i in 0...32 {
            let y = ColorTemperature.evaluateCubicBezier(matte, at: Double(i) / 32.0)
            XCTAssertGreaterThan(y, prev, "Highlight Bézier curve must stay strictly monotonic")
            prev = y
        }

        let filter = CAFilterBridge.makeMatteHighlightFilter(strength: 0.5)
        XCTAssertNotNil(filter)
        XCTAssertEqual((filter?.value(forKey: "inputRedValues") as? [Any])?.count, 4)
        XCTAssertNil(CAFilterBridge.makeMatteHighlightFilter(strength: 0.0))
    }

    // MARK: - Feature #1: Circadian Melanopic Schedule

    func testCircadianScheduleTransitionsAcrossDaySunsetPreSleepNight() {
        let schedule = CircadianSchedule(bedtimeHour: 23)

        let noon = schedule.evaluate(hourOfDay: 12.0)
        let sunset = schedule.evaluate(hourOfDay: 19.0)
        let preSleep = schedule.evaluate(hourOfDay: 21.5)
        let lateNight = schedule.evaluate(hourOfDay: 23.5)
        let afterMidnight = schedule.evaluate(hourOfDay: 2.0)

        XCTAssertEqual(noon.phase, .daytime)
        XCTAssertEqual(sunset.phase, .sunset)
        XCTAssertEqual(preSleep.phase, .preSleep)
        XCTAssertEqual(lateNight.phase, .lateNight)
        XCTAssertEqual(afterMidnight.phase, .lateNight)

        // Warmth, glare dimming, and melanopic suppression ramp monotonically toward night
        XCTAssertLessThan(noon.configuration.blueLightReduction, sunset.configuration.blueLightReduction)
        XCTAssertLessThan(sunset.configuration.blueLightReduction, preSleep.configuration.blueLightReduction)
        XCTAssertLessThan(preSleep.configuration.blueLightReduction, lateNight.configuration.blueLightReduction)
        XCTAssertLessThan(noon.configuration.glareSoftening, lateNight.configuration.glareSoftening)
        XCTAssertLessThan(noon.configuration.melanopicWeight, lateNight.configuration.melanopicWeight)

        // Higher melanopicWeight suppresses 480-490nm cyan-green & blue more strongly
        let standard = ColorTemperature.channelMultipliers(blueLightReduction: 0.7, glareSoftening: 0.3, melanopicWeight: 0.0)
        let melanopic = ColorTemperature.channelMultipliers(blueLightReduction: 0.7, glareSoftening: 0.3, melanopicWeight: 0.9)
        XCTAssertLessThan(melanopic.g, standard.g)
        XCTAssertLessThan(melanopic.b, standard.b)
    }

    // MARK: - Feature #3: Peripheral Blink Cue Pulse

    func testPeripheralBlinkPulseWaveformZeroAtRestAndSmoothPeak() {
        let pulse = PeripheralBlinkPulse(periodSeconds: 12.0, pulseDurationSeconds: 1.3)

        XCTAssertEqual(pulse.intensity(at: 0.0), 0.0, accuracy: 0.0001)
        XCTAssertEqual(pulse.intensity(at: 0.65), 1.0, accuracy: 0.0001) // Peak at midpoint
        XCTAssertEqual(pulse.intensity(at: 1.3), 0.0, accuracy: 0.0001)
        XCTAssertEqual(pulse.intensity(at: 6.0), 0.0, accuracy: 0.0001) // Silent rest window
        XCTAssertEqual(pulse.intensity(at: 12.65), 1.0, accuracy: 0.0001) // Next cycle peak

        XCTAssertEqual(pulse.oneShotIntensity(at: 0.65), 1.0, accuracy: 0.0001)
        XCTAssertEqual(pulse.oneShotIntensity(at: 2.0), 0.0, accuracy: 0.0001)
        XCTAssertEqual(pulse.secondsUntilNextPulse(at: 0.5), 0.0, accuracy: 0.0001)
        XCTAssertEqual(pulse.secondsUntilNextPulse(at: 2.0), 10.0, accuracy: 0.0001)

        // Verify 16-bit peripheral rim texture is completely clear in center and visible at top/bottom edges
        guard let rim = EdgeMaskGenerator.makeBlinkCueRimImage(width: 64, height: 64),
              let data = rim.dataProvider?.data as Data? else {
            XCTFail("Failed to generate blink cue rim image")
            return
        }
        XCTAssertEqual(rim.bitsPerComponent, 16)
        let (centerAlpha, topEdgeAlpha) = data.withUnsafeBytes { raw -> (UInt16, UInt16) in
            let px = raw.bindMemory(to: UInt16.self)
            return (px[(32 * 64 + 32) * 4 + 3], px[(0 * 64 + 32) * 4 + 3])
        }
        XCTAssertEqual(centerAlpha, 0, "Blink cue rim must be completely clear in the reading zone")
        XCTAssertGreaterThan(topEdgeAlpha, 50000, "Blink cue rim must be clearly visible at outer screen edge")
    }

    // MARK: - Feature #4: Active-Time 20-20-20 Break Engine

    func testEyeBreakEngineActiveIdleResetSnoozeAndCompletion() {
        var engine = EyeBreakEngine(
            workIntervalSeconds: 60,
            breakDurationSeconds: 10,
            idlePauseThreshold: 30,
            naturalRestThreshold: 90,
            snoozeSeconds: 30
        )

        // 20 active seconds accumulate normally
        for _ in 0..<20 {
            engine.tickOneSecond(enabled: true, systemIdleSeconds: 1.0)
        }
        XCTAssertEqual(engine.state(enabled: true), .counting(remainingWorkSeconds: 40))

        // Idle between 30s and 90s pauses accumulation without resetting
        for _ in 0..<10 {
            engine.tickOneSecond(enabled: true, systemIdleSeconds: 45.0)
        }
        XCTAssertEqual(engine.state(enabled: true), .counting(remainingWorkSeconds: 40))

        // Stepping away >= 90s counts as natural rest and resets full timer
        engine.tickOneSecond(enabled: true, systemIdleSeconds: 95.0)
        XCTAssertEqual(engine.state(enabled: true), .counting(remainingWorkSeconds: 60))

        // Accumulate full work interval -> enters break
        for _ in 0..<60 {
            engine.tickOneSecond(enabled: true, systemIdleSeconds: 0.5)
        }
        XCTAssertEqual(engine.state(enabled: true), .breaking(remainingBreakSeconds: 10))

        // Snooze schedules next break after snoozeSeconds (30s)
        engine.snoozeBreak()
        XCTAssertEqual(engine.state(enabled: true), .counting(remainingWorkSeconds: 30))

        // Trigger break and complete full countdown -> resets to 60s work window
        engine.startBreakNow()
        for _ in 0..<10 {
            engine.tickOneSecond(enabled: true, systemIdleSeconds: 2.0)
        }
        XCTAssertEqual(engine.state(enabled: true), .counting(remainingWorkSeconds: 60))

        // Multi-second 5s cadence accumulates accurately with 5x fewer timer wakeups
        engine.tick(seconds: 5, enabled: true, systemIdleSeconds: 0.5)
        XCTAssertEqual(engine.state(enabled: true), .counting(remainingWorkSeconds: 55))
    }

    func testReusableMaskRendererProducesConsistentAlphaOnlyFrames() {
        let renderer = VariableBlurMaskRenderer(width: 64, height: 40)
        let img1 = renderer.render(baseRatio: 0.0, centerX: -0.4, centerY: 0.3)
        let img2 = renderer.render(baseRatio: 0.2, centerX: 0.4, centerY: -0.3)
        XCTAssertNotNil(img1)
        XCTAssertNotNil(img2)
        XCTAssertEqual(img1?.bitsPerPixel, 8)
        XCTAssertEqual(img2?.bitsPerPixel, 8)
    }

    // MARK: - GPU Offload: Hardware Display LUT & Oversized Edge Blur Mask

    func testHardwareDisplayLUTBuildsMonotonicWarmMatteTables() {
        let neutral = ComfortConfiguration(
            blueLightReduction: 0.0,
            softness: 0.0,
            edgeBlur: 0.0,
            vignette: 0.0,
            glareSoftening: 0.0,
            matteHighlights: 0.0,
            melanopicWeight: 0.0
        )
        let idTables = HardwareDisplayLUT.buildTables(for: neutral, capacity: 1024)
        XCTAssertEqual(idTables.red.count, 1024)
        XCTAssertEqual(idTables.red[0], 0.0, accuracy: 0.0001)
        XCTAssertEqual(idTables.red[1023], 1.0, accuracy: 0.0001)
        XCTAssertEqual(idTables.blue[512], Float(512.0 / 1023.0), accuracy: 0.0001)

        let warm = ComfortPreset.evening.configuration
        let tables = HardwareDisplayLUT.buildTables(for: warm, capacity: 1024)
        // Black stays anchored at 0 (no dark-mode washout)
        XCTAssertEqual(tables.red[0], 0.0, accuracy: 0.0001)
        XCTAssertEqual(tables.green[0], 0.0, accuracy: 0.0001)
        XCTAssertEqual(tables.blue[0], 0.0, accuracy: 0.0001)
        // Blue is attenuated more strongly than green and red
        XCTAssertLessThan(tables.blue[1023], tables.green[1023])
        XCTAssertLessThan(tables.green[1023], tables.red[1023])
        // Matte highlight shoulder compresses peak white below 1.0
        XCTAssertLessThan(tables.red[1023], 0.90)
        // Monotonic non-decreasing across entire 1024-entry 10-bit LUT
        for i in 1..<1024 {
            XCTAssertGreaterThanOrEqual(tables.red[i], tables.red[i - 1])
            XCTAssertGreaterThanOrEqual(tables.green[i], tables.green[i - 1])
            XCTAssertGreaterThanOrEqual(tables.blue[i], tables.blue[i - 1])
        }
    }

    func testOversizedEdgeBlurMaskIs16BitClearCenterOpaqueEdges() {
        guard let mask = EdgeMaskGenerator.makeOversizedEdgeBlurMask(width: 64, height: 64, extent: 2.15),
              let data = mask.dataProvider?.data as Data? else {
            XCTFail("Failed to generate oversized edge blur mask")
            return
        }
        XCTAssertEqual(mask.bitsPerComponent, 16, "Edge blur mask must be 16-bit to eliminate transition banding")
        let (centerAlpha, cornerAlpha) = data.withUnsafeBytes { raw -> (UInt16, UInt16) in
            let px = raw.bindMemory(to: UInt16.self)
            return (px[(32 * 64 + 32) * 4 + 3], px[(0 * 64 + 0) * 4 + 3])
        }
        XCTAssertEqual(centerAlpha, 0, "Center focus zone must be 100% crisp (mask alpha 0)")
        XCTAssertEqual(cornerAlpha, 65535, "Outer corners must reach full 16-bit blur mask alpha 65535")
    }
}
