import AppKit
import Combine
import QuartzCore

/// Coordinates one `ScreenOverlayWindow` per connected display, circadian scheduling,
/// adaptive low-CPU pointer following, low-wakeup peripheral blink cues, and active-time 20-20-20 breaks.
@MainActor
public final class OverlayManager: ObservableObject {
    public let settings: EyeComfortSettings
    @Published public private(set) var connectedDisplayCount: Int = 0
    @Published public private(set) var remainingPauseSeconds: Int = 0
    @Published public private(set) var circadianPhase: CircadianPhase = .daytime
    @Published public private(set) var breakState: EyeBreakState = .inactive

    private var windows: [CGDirectDisplayID: ScreenOverlayWindow] = [:]
    private var smoothers: [CGDirectDisplayID: SoftPointerSmoother] = [:]
    private var breakHUD: BreakHUDWindow?
    private let hardwareLUT = HardwareDisplayLUT()

    private var cachedConfiguration: ComfortConfiguration
    private var breakEngine = EyeBreakEngine()
    private let blinkPulse = PeripheralBlinkPulse()
    private var blinkClockStart: CFTimeInterval = 0
    private var blinkPreviewStart: CFTimeInterval? = nil
    private var lastAppliedBlinkIntensity: Double = 0.0
    private var lastObservedMouseLocation: CGPoint = .zero

    private var cancellables: Set<AnyCancellable> = []
    private var observers: [NSObjectProtocol] = []

    private var pauseTimer: Timer?
    private var animationTimer: Timer?
    private var pointerWatchTimer: Timer?
    private var blinkWakeTimer: Timer?
    private var breakTimer: Timer?
    private var breakTimerInterval: TimeInterval = 0
    private var circadianTimer: Timer?
    private var lastAnimationTickTime: CFTimeInterval = 0
    private var pointerNeedsSettle: Bool = false
    private var blinkPulseActive: Bool = false
    private var hasStarted: Bool = false

    public init(settings: EyeComfortSettings) {
        self.settings = settings
        self.circadianPhase = settings.currentCircadianPhase()
        self.cachedConfiguration = settings.effectiveConfiguration(at: Date())
        bindSettings()
    }

    public func start() {
        guard !hasStarted else { return }
        hasStarted = true
        blinkClockStart = CACurrentMediaTime()
        lastObservedMouseLocation = NSEvent.mouseLocation

        installSystemObservers()
        rebuildScreens(animated: true)
        wakePointerGlide()
        syncTimers()
    }

    public func stop() {
        invalidateAllTimers()
        hardwareLUT.restoreAll()

        breakHUD?.hide()
        breakHUD?.close()
        breakHUD = nil

        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observers.removeAll()

        for window in windows.values {
            window.orderOut(nil)
            window.close()
        }
        windows.removeAll()
        smoothers.removeAll()
        hasStarted = false
    }

    private func invalidateAllTimers() {
        pauseTimer?.invalidate(); pauseTimer = nil
        animationTimer?.invalidate(); animationTimer = nil
        pointerWatchTimer?.invalidate(); pointerWatchTimer = nil
        blinkWakeTimer?.invalidate(); blinkWakeTimer = nil
        breakTimer?.invalidate(); breakTimer = nil; breakTimerInterval = 0
        circadianTimer?.invalidate(); circadianTimer = nil
    }

    // MARK: - 20-20-20 Break & Blink Actions

    public func triggerBreakNow() {
        guard settings.isEffectivelyActive else { return }
        breakEngine.startBreakNow()
        syncBreakPresentation()
    }

    public func skipBreak() {
        breakEngine.skipBreak()
        syncBreakPresentation()
    }

    public func snoozeBreak() {
        breakEngine.snoozeBreak()
        syncBreakPresentation()
    }

    /// Triggers an immediate single gentle peripheral blink ripple so the user can preview it on demand.
    public func previewBlinkCue() {
        guard settings.isEffectivelyActive else { return }
        blinkPreviewStart = CACurrentMediaTime()
        blinkPulseActive = true
        syncAnimationTimer()
    }

    // MARK: - Settings & System Observers

    private func bindSettings() {
        settings.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.refreshCachedConfiguration()
                    if !self.settings.blinkCueEnabled && self.blinkPreviewStart == nil {
                        PeripheralTextureCache.shared.clearBlinkRimCache()
                    }
                    if !self.settings.breakReminderEnabled || !self.settings.isEffectivelyActive {
                        if self.breakEngine.isBreaking {
                            self.breakEngine.skipBreak()
                        }
                        self.breakHUD?.hide()
                    }
                    self.breakState = self.breakEngine.state(
                        enabled: self.settings.breakReminderEnabled && self.settings.isEffectivelyActive
                    )
                    self.syncPauseTimer()
                    self.applyCurrentSettings(animated: true)
                    self.wakePointerGlide()
                    self.syncTimers()
                }
            }
            .store(in: &cancellables)
    }

    private func refreshCachedConfiguration() {
        let now = Date()
        if settings.circadianAutoSchedule {
            let evaluated = CircadianSchedule(bedtimeHour: settings.bedtimeHour).evaluate(at: now)
            circadianPhase = evaluated.phase
            cachedConfiguration = ComfortConfiguration(
                blueLightReduction: evaluated.configuration.blueLightReduction,
                softness: settings.softness,
                edgeBlur: evaluated.configuration.edgeBlur,
                vignette: evaluated.configuration.vignette,
                glareSoftening: evaluated.configuration.glareSoftening,
                matteHighlights: evaluated.configuration.matteHighlights,
                melanopicWeight: evaluated.configuration.melanopicWeight
            )
        } else {
            cachedConfiguration = settings.manualConfiguration
        }
    }

    private func installSystemObservers() {
        let screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.rebuildScreens(animated: false)
            }
        }
        observers.append(screenObserver)

        let wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.breakEngine.reset()
                self.breakHUD?.hide()
                self.refreshCachedConfiguration()
                self.rebuildScreens(animated: false)
            }
        }
        observers.append(wakeObserver)

        let spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reassertWindowOrder()
            }
        }
        observers.append(spaceObserver)
    }

    private func rebuildScreens(animated: Bool) {
        let screens = NSScreen.screens
        var activeIDs = Set<CGDirectDisplayID>()

        for screen in screens {
            guard let displayID = Self.displayID(for: screen) else { continue }
            activeIDs.insert(displayID)

            if let existing = windows[displayID] {
                existing.updateGeometry(for: screen)
            } else {
                windows[displayID] = ScreenOverlayWindow(screen: screen)
                smoothers[displayID] = SoftPointerSmoother()
            }
        }

        for (id, window) in windows where !activeIDs.contains(id) {
            window.orderOut(nil)
            window.close()
            windows.removeValue(forKey: id)
            smoothers.removeValue(forKey: id)
            hardwareLUT.forgetDisplay(id)
        }

        connectedDisplayCount = windows.count
        refreshCachedConfiguration()
        applyCurrentSettings(animated: animated, forceHardwareLUT: true)
        wakePointerGlide()
        syncTimers()
    }

    private func applyCurrentSettings(animated: Bool, forceHardwareLUT: Bool = false) {
        let active = settings.isEffectivelyActive
        let hideFromScreenshots = settings.hideFromScreenshots
        let isBreaking = breakEngine.isBreaking && active
        let blinkReady = settings.blinkCueEnabled || blinkPreviewStart != nil

        if !active {
            hardwareLUT.restoreAll()
        }

        for (displayID, window) in windows {
            let colorByHardware = active
                ? hardwareLUT.apply(configuration: cachedConfiguration, to: displayID, force: forceHardwareLUT)
                : false

            window.apply(
                configuration: cachedConfiguration,
                active: active,
                hideFromScreenshots: hideFromScreenshots,
                colorHandledByHardwareLUT: colorByHardware,
                breakVeilActive: isBreaking,
                blinkCueReady: blinkReady,
                animated: animated
            )
        }
    }

    private func reassertWindowOrder() {
        guard settings.isEffectivelyActive else { return }
        for window in windows.values {
            window.orderFrontRegardless()
        }
        if breakEngine.isBreaking {
            breakHUD?.orderFrontRegardless()
        }
    }

    // MARK: - Adaptive Pointer Watcher (Avoids 1000Hz Global SkyLight IPC Overhead)

    /// Uses a lightweight ~12Hz `NSEvent.mouseLocation` check ONLY while settled (avoiding 1000Hz
    /// SkyLight Mach IPC mouse datagram decoding), then promotes to 60Hz gliding while moving.
    private func syncPointerWatcher() {
        let shouldWatch = hasStarted
            && settings.isEffectivelyActive
            && settings.followPointer
            && !breakEngine.isBreaking
            && !pointerNeedsSettle

        if shouldWatch {
            if pointerWatchTimer == nil {
                lastObservedMouseLocation = NSEvent.mouseLocation
                let timer = Timer(timeInterval: 1.0 / 12.0, repeats: true) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.checkPointerMoved()
                    }
                }
                timer.tolerance = 0.025
                RunLoop.main.add(timer, forMode: .common)
                pointerWatchTimer = timer
            }
        } else {
            pointerWatchTimer?.invalidate()
            pointerWatchTimer = nil
        }
    }

    private func checkPointerMoved() {
        let loc = NSEvent.mouseLocation
        let dx = loc.x - lastObservedMouseLocation.x
        let dy = loc.y - lastObservedMouseLocation.y
        if (dx * dx + dy * dy) > 1.0 {
            lastObservedMouseLocation = loc
            wakePointerGlide()
        }
    }

    private func wakePointerGlide() {
        guard hasStarted && settings.isEffectivelyActive else { return }
        pointerNeedsSettle = true
        pointerWatchTimer?.invalidate()
        pointerWatchTimer = nil
        syncAnimationTimer()
    }

    // MARK: - Low-Wakeup Timers Coordination

    private func syncTimers() {
        syncBlinkScheduler()
        syncAnimationTimer()
        syncPointerWatcher()
        syncBreakTimer()
        syncCircadianTimer()
    }

    /// Schedules a single coalesced wake timer for the next blink pulse so the 60Hz animation timer
    /// sleeps completely during the ~10.7s silent window between ripples (~90% fewer CPU wakeups).
    private func syncBlinkScheduler() {
        blinkWakeTimer?.invalidate()
        blinkWakeTimer = nil

        guard hasStarted && settings.isEffectivelyActive && settings.blinkCueEnabled && !breakEngine.isBreaking else {
            if blinkPreviewStart == nil {
                blinkPulseActive = false
            }
            return
        }

        let elapsed = CACurrentMediaTime() - blinkClockStart
        let wait = blinkPulse.secondsUntilNextPulse(at: elapsed)
        if wait <= 0.02 {
            blinkPulseActive = true
        } else {
            if blinkPreviewStart == nil {
                blinkPulseActive = false
            }
            let timer = Timer(timeInterval: wait, repeats: false) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.blinkWakeTimer = nil
                    guard self.settings.isEffectivelyActive && self.settings.blinkCueEnabled && !self.breakEngine.isBreaking else {
                        return
                    }
                    if SystemIdleTime.secondsSinceLastInput() < 45.0 {
                        self.blinkPulseActive = true
                        self.syncAnimationTimer()
                    } else {
                        self.syncBlinkScheduler()
                    }
                }
            }
            timer.tolerance = 0.2
            RunLoop.main.add(timer, forMode: .common)
            blinkWakeTimer = timer
        }
    }

    private func syncAnimationTimer() {
        let needsBlinkFrame = blinkPulseActive || blinkPreviewStart != nil || lastAppliedBlinkIntensity > 0.0005
        let needsTimer = hasStarted && settings.isEffectivelyActive && (pointerNeedsSettle || needsBlinkFrame)

        if needsTimer {
            if animationTimer == nil {
                lastAnimationTickTime = CACurrentMediaTime()
                let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.tickAnimationFrame()
                    }
                }
                RunLoop.main.add(timer, forMode: .common)
                animationTimer = timer
            }
        } else {
            animationTimer?.invalidate()
            animationTimer = nil
            if lastAppliedBlinkIntensity > 0 {
                lastAppliedBlinkIntensity = 0
                for window in windows.values {
                    window.updateBlinkCueIntensity(0)
                }
            }
        }
    }

    /// Adaptive break timer: 5s cadence (tolerance 1s) during work counting, 1s cadence only during 20s break.
    private func syncBreakTimer() {
        let activeBreakFeature = hasStarted && settings.isEffectivelyActive && settings.breakReminderEnabled
        let desiredInterval: TimeInterval = activeBreakFeature ? (breakEngine.isBreaking ? 1.0 : 5.0) : 0

        if desiredInterval != breakTimerInterval {
            breakTimer?.invalidate()
            breakTimer = nil
            breakTimerInterval = desiredInterval

            if desiredInterval > 0 {
                let stepSeconds = Int(desiredInterval)
                let timer = Timer(timeInterval: desiredInterval, repeats: true) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.tickBreakTimer(stepSeconds: stepSeconds)
                    }
                }
                timer.tolerance = desiredInterval >= 5.0 ? 1.0 : 0.15
                RunLoop.main.add(timer, forMode: .common)
                breakTimer = timer
            }
        }

        breakState = breakEngine.state(enabled: activeBreakFeature)
    }

    private func syncCircadianTimer() {
        let needsCircadian = hasStarted && settings.isEffectivelyActive && settings.circadianAutoSchedule
        if needsCircadian {
            if circadianTimer == nil {
                let timer = Timer(timeInterval: 60.0, repeats: true) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.tickCircadian()
                    }
                }
                timer.tolerance = 5.0
                RunLoop.main.add(timer, forMode: .common)
                circadianTimer = timer
            }
        } else {
            circadianTimer?.invalidate()
            circadianTimer = nil
        }
    }

    // MARK: - Animation Frame (Zero Date/Calendar Allocation)

    private func tickAnimationFrame() {
        guard settings.isEffectivelyActive else {
            pointerNeedsSettle = false
            blinkPulseActive = false
            syncAnimationTimer()
            syncPointerWatcher()
            return
        }

        let now = CACurrentMediaTime()
        let dt = now - lastAnimationTickTime
        lastAnimationTickTime = now

        if pointerNeedsSettle {
            let followEnabled = settings.followPointer && !breakEngine.isBreaking
            let mouseLocation: CGPoint?
            if followEnabled {
                let currentMouse = NSEvent.mouseLocation
                lastObservedMouseLocation = currentMouse
                mouseLocation = currentMouse
            } else {
                mouseLocation = nil
            }

            var anyMoving = false
            for (displayID, window) in windows {
                var smoother = smoothers[displayID] ?? SoftPointerSmoother()

                var rawX: Double? = nil
                var rawY: Double? = nil
                if let mouse = mouseLocation, window.frame.contains(mouse),
                   window.frame.width > 1, window.frame.height > 1 {
                    let normX = ((mouse.x - window.frame.minX) / window.frame.width) * 2.0 - 1.0
                    let normY = ((mouse.y - window.frame.minY) / window.frame.height) * 2.0 - 1.0
                    rawX = Double(normX)
                    rawY = Double(normY)
                }

                let moved = smoother.step(towardRawX: rawX, rawY: rawY, dt: dt)
                smoothers[displayID] = smoother
                if moved {
                    anyMoving = true
                    window.updateFocalCenter(nx: smoother.currentX, ny: smoother.currentY, configuration: cachedConfiguration)
                }
            }

            if !anyMoving {
                pointerNeedsSettle = false
                syncPointerWatcher()
            }
        }

        // Optional peripheral blink cue (only runs during the 1.3s active pulse, sleeps the rest of the cycle)
        var targetIntensity = 0.0
        var periodicFinished = false

        if !breakEngine.isBreaking {
            if let previewStart = blinkPreviewStart {
                let elapsed = now - previewStart
                if elapsed >= blinkPulse.pulseDurationSeconds {
                    blinkPreviewStart = nil
                } else {
                    targetIntensity = max(targetIntensity, blinkPulse.oneShotIntensity(at: elapsed))
                }
            }
            if blinkPulseActive && settings.blinkCueEnabled {
                let intensity = blinkPulse.intensity(at: now - blinkClockStart)
                if intensity > 0.0005 {
                    targetIntensity = max(targetIntensity, intensity)
                } else {
                    blinkPulseActive = false
                    periodicFinished = true
                }
            }
        } else {
            blinkPulseActive = false
        }

        if abs(targetIntensity - lastAppliedBlinkIntensity) > 0.0005 {
            lastAppliedBlinkIntensity = targetIntensity
            for window in windows.values {
                window.updateBlinkCueIntensity(targetIntensity)
            }
        }

        if periodicFinished {
            syncBlinkScheduler()
        }

        if !pointerNeedsSettle && !blinkPulseActive && blinkPreviewStart == nil && lastAppliedBlinkIntensity <= 0.0005 {
            animationTimer?.invalidate()
            animationTimer = nil
        }
    }

    // MARK: - Adaptive Break Timer Tick

    private func tickBreakTimer(stepSeconds: Int) {
        let idle = SystemIdleTime.secondsSinceLastInput()
        let wasBreaking = breakEngine.isBreaking
        let activeBreakFeature = settings.breakReminderEnabled && settings.isEffectivelyActive

        breakEngine.tick(seconds: stepSeconds, enabled: activeBreakFeature, systemIdleSeconds: idle)
        breakState = breakEngine.state(enabled: activeBreakFeature)

        if breakEngine.isBreaking || wasBreaking {
            syncBreakPresentation()
        }
    }

    private func syncBreakPresentation() {
        let activeBreakFeature = settings.isEffectivelyActive && breakEngine.isBreaking
        breakState = breakEngine.state(enabled: settings.breakReminderEnabled && settings.isEffectivelyActive)

        applyCurrentSettings(animated: false)
        syncBreakTimer()
        syncBlinkScheduler()
        wakePointerGlide()
        syncPointerWatcher()

        if activeBreakFeature {
            if breakHUD == nil {
                breakHUD = BreakHUDWindow(
                    onSnooze: { [weak self] in self?.snoozeBreak() },
                    onSkip: { [weak self] in self?.skipBreak() }
                )
            }
            breakHUD?.show(
                remainingSeconds: breakEngine.remainingBreakSeconds,
                totalSeconds: breakEngine.breakDurationSeconds,
                hideFromScreenshots: settings.hideFromScreenshots
            )
        } else {
            breakHUD?.hide()
        }
    }

    // MARK: - Circadian Schedule Tick

    private func tickCircadian() {
        guard settings.circadianAutoSchedule && settings.isEffectivelyActive else { return }
        refreshCachedConfiguration()
        applyCurrentSettings(animated: false)
    }

    // MARK: - Pause Timer

    private func syncPauseTimer() {
        guard let endDate = settings.pauseEndDate else {
            pauseTimer?.invalidate()
            pauseTimer = nil
            remainingPauseSeconds = 0
            return
        }

        let remaining = Int(ceil(endDate.timeIntervalSinceNow))
        if remaining <= 0 {
            settings.pauseEndDate = nil
            pauseTimer?.invalidate()
            pauseTimer = nil
            remainingPauseSeconds = 0
            return
        }

        remainingPauseSeconds = remaining
        if pauseTimer == nil {
            let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.tickPauseTimer()
                }
            }
            timer.tolerance = 0.25
            RunLoop.main.add(timer, forMode: .common)
            pauseTimer = timer
        }
    }

    private func tickPauseTimer() {
        guard let endDate = settings.pauseEndDate else {
            pauseTimer?.invalidate()
            pauseTimer = nil
            remainingPauseSeconds = 0
            return
        }
        let remaining = Int(ceil(endDate.timeIntervalSinceNow))
        if remaining <= 0 {
            settings.pauseEndDate = nil
            pauseTimer?.invalidate()
            pauseTimer = nil
            remainingPauseSeconds = 0
        } else {
            remainingPauseSeconds = remaining
        }
    }

    private static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return CGDirectDisplayID(number.uint32Value)
    }
}
